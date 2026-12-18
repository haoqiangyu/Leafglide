import Foundation
import Markdown

extension Protection {
    // cmark allocates transient inline nodes for each escape and entity.
    // Replace only isolated lines with a strict plain-text grammar. Keep
    // byte columns unchanged and require a matching top-level Text node
    // before using the decoded value. Anything else is reparsed normally.
    mutating func compactLiterals(cancelled: () -> Bool) throws {
        guard uncompressedLength == nil, text.utf8.count >= 32768, text.containsByte(92) || text.containsByte(38)
        else { return }
        var input = text
        var substitute: [UInt8]?
        var entities = [String: String]()
        try input.withUTF8 { bytes in
            func end(_ line: Int) -> Int {
                let n = line + 1 < starts.count ? starts[line + 1] - 1 : bytes.count
                return n > starts[line] && bytes[n - 1] == 13 ? n - 1 : n
            }
            for row in starts.indices {
                let start = starts[row]
                var limit = end(row)
                guard limit - start >= 32768, bytes[start] != 32,
                    row == 0 || end(row - 1) == starts[row - 1],
                    row + 1 == starts.count || end(row + 1) == starts[row + 1]
                else { continue }
                if cancelled() { throw CancellationError() }
                // Avoid copying an otherwise ordinary megabyte line because
                // another paragraph in the same file contains punctuation.
                var markers = 0
                for c in bytes[start..<(start + 32768)] where c == 38 || c == 92 {
                    markers += 1
                    if markers == 128 { break }
                }
                guard markers >= 128 else { continue }
                while limit > start, bytes[limit - 1] == 32 { limit -= 1 }
                guard limit - start >= 32768,
                    let decoded = try Self.decodeLiteral(
                        bytes, start..<limit, entities: &entities, cancelled: cancelled)
                else { continue }
                if substitute == nil { substitute = Array(bytes) }
                substitute!.withUnsafeMutableBufferPointer {
                    $0.baseAddress!.advanced(by: start).update(repeating: 120, count: limit - start)
                }
                decodedLines[start] = (limit - start, decoded)
            }
        }
        if let substitute { text = String(decoding: substitute, as: UTF8.self) }
    }

    private static func decodeLiteral(
        _ bytes: UnsafeBufferPointer<UInt8>, _ range: Range<Int>, entities: inout [String: String],
        cancelled: () -> Bool
    ) throws -> String? {
        var i = range.lowerBound
        var result = [UInt8]()
        var hits = 0
        var nextCheck = i
        while i < range.upperBound {
            if i >= nextCheck {
                if cancelled() { throw CancellationError() }
                nextCheck = i + 16384
            }
            let c = bytes[i]
            switch c {
            case 32, 48...57, 65...90, 97...122, 128...255:
                result.append(c)
                i += 1
            case 92:
                guard i + 1 < range.upperBound else { return nil }
                let symbol = bytes[i + 1]
                switch symbol {
                case 33...47, 58...64, 91...96, 123...126: break
                default: return nil
                }
                result.append(symbol)
                i += 2
                hits += 1
            case 38:
                guard let semi = bytes[i..<min(range.upperBound, i + 34)].firstIndex(of: 59),
                    semi > i + 1,
                    bytes[i + 1..<semi].allSatisfy({
                        $0 == 35 || (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0)
                    })
                else { return nil }
                let key = String(decoding: bytes[i...semi], as: UTF8.self)
                if entities[key] == nil {
                    guard entities.count < 256 else { return nil }
                    // Let the same cmark build decode each distinct reference.
                    let sample = Document(parsing: "a" + key + "b", options: [.disableSmartOpts])
                    guard let p = sample.child(at: 0) as? Paragraph, p.childCount == 1,
                        let node = p.child(at: 0) as? Markdown.Text
                    else { return nil }
                    let decoded = String(node.string.unicodeScalars.dropFirst().dropLast())
                    guard decoded != key else { return nil }
                    entities[key] = decoded
                }
                result.append(contentsOf: entities[key]!.utf8)
                i = semi + 1
                hits += 1
            default: return nil
            }
        }
        guard hits >= range.count / 64 else { return nil }
        return String(decoding: result, as: UTF8.self)
    }

    // The retained line's byte position stays stable when earlier rows
    // are removed. Its one-based cmark line number does not.
    func decodedLine(_ line: Int) -> (length: Int, text: String)? {
        guard line > 0 && line <= starts.count else { return nil }
        return decodedLines[starts[line - 1]]
    }

    func confirmedLiterals(in doc: Document) -> Bool {
        guard !decodedLines.isEmpty else { return true }
        var confirmed = 0
        for case let p as Paragraph in doc.children {
            guard let span = p.range, let entry = decodedLine(span.lowerBound.line) else { continue }
            guard p.childCount == 1, let t = p.child(at: 0) as? Markdown.Text, let raw = t.range,
                raw.lowerBound.line == span.lowerBound.line, raw.upperBound.line == raw.lowerBound.line,
                raw.lowerBound.column == 1, raw.upperBound.column == entry.length + 1
            else { return false }
            confirmed += 1
        }
        return confirmed == decodedLines.count
    }
}
