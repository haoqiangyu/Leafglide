import CYaml
import Foundation

extension Protection {
    static func frontMatter(_ source: Source, length: Int) -> NSRange? {
        guard source.text.hasPrefix("---"), source.lineBytes.count > 1 else { return nil }
        var raw = source.text
        return raw.withUTF8 { bytes in
            let lines = source.lineBytes
            for row in lines.indices {
                let next = row + 1
                let hasBreak = next < lines.count
                let stop = hasBreak ? source.lineOffsets[next] : length
                // Never treat the limit itself as a line ending.
                guard stop <= 65_536 else { return nil }
                let start = lines[row]
                var end = hasBreak ? lines[next] - 1 : bytes.count
                if hasBreak && end > start && bytes[end - 1] == 13 { end -= 1 }
                let isFence =
                    end - start >= 3
                    && (bytes[start] == 45 || (row > 0 && bytes[start] == 46))
                    && bytes[start + 1] == bytes[start] && bytes[start + 2] == bytes[start]
                    && bytes[(start + 3)..<end].allSatisfy { $0 == 32 || $0 == 9 }
                if row == 0 {
                    if !isFence { return nil }
                } else if isFence {
                    guard start > lines[1],
                        isMapping(UnsafeBufferPointer(rebasing: bytes[lines[1]..<start]))
                    else { return nil }
                    return NSRange(location: 0, length: stop)
                }
            }
            return nil
        }
    }

    // Use libyaml's events from the pinned Yams package. Only check syntax and
    // the root shape. Preserve repeated fields and never construct tagged values,
    // recursively walk aliases or duplicate the entire representation tree.
    private static func isMapping(_ bytes: UnsafeBufferPointer<UInt8>) -> Bool {
        var parser = yaml_parser_t()
        guard yaml_parser_initialize(&parser) != 0 else { return false }
        defer { yaml_parser_delete(&parser) }
        yaml_parser_set_input_string(&parser, bytes.baseAddress, bytes.count)
        var depth = 0
        var fields = 0
        var anchors = Set<String>()
        while true {
            var event = yaml_event_t()
            guard yaml_parser_parse(&parser, &event) != 0 else { return false }
            defer { yaml_event_delete(&event) }
            switch event.type {
            case YAML_STREAM_START_EVENT, YAML_DOCUMENT_START_EVENT, YAML_DOCUMENT_END_EVENT: continue
            case YAML_STREAM_END_EVENT: return depth == 0 && fields > 0 && fields.isMultiple(of: 2)
            case YAML_MAPPING_END_EVENT, YAML_SEQUENCE_END_EVENT:
                depth -= 1
                continue
            default: break
            }
            if depth == 0 {
                guard fields == 0, event.type == YAML_MAPPING_START_EVENT else { return false }
            } else if depth == 1 {
                if fields.isMultiple(of: 2) {
                    guard event.type == YAML_SCALAR_EVENT, event.data.scalar.length > 0 else { return false }
                }
                fields += 1
            }
            let anchor: UnsafeMutablePointer<UInt8>?
            switch event.type {
            case YAML_MAPPING_START_EVENT:
                anchor = event.data.mapping_start.anchor
                depth += 1
            case YAML_SEQUENCE_START_EVENT:
                anchor = event.data.sequence_start.anchor
                depth += 1
            case YAML_SCALAR_EVENT: anchor = event.data.scalar.anchor
            case YAML_ALIAS_EVENT:
                guard anchors.contains(String(cString: event.data.alias.anchor)) else { return false }
                continue
            default: return false
            }
            if let anchor { anchors.insert(String(cString: anchor)) }
        }
    }
}

extension Snapshot {
    /// A source-only view of the original header, with independent selection
    /// coordinates. It must never go back through Markdown or media parsing.
    public func frontMatterSource() -> Snapshot? {
        guard let metadata, let raw = try? Source(Data(metadata.utf8), url: source.url) else { return nil }
        return Snapshot(
            source: raw, body: "", blocks: BlockList([]), headings: [], metadata: nil, targets: [:],
            objects: [], indexAnchors: false)
    }
}
