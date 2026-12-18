import Foundation

/// Fenced code without container prefixes differs from its source only at
/// line breaks. Keep direct runs for LF / CR and bounded slices for CRLF.
enum CodeLineCursor {
    static func normalized(
        _ src: UnsafeBufferPointer<UInt8>, origin: Int, _ value: UnsafeBufferPointer<UInt8>,
        first: Int, cancelled: () -> Bool
    ) throws -> [Mapping]? {
        var mappings = [Mapping]()
        var byte = origin, start = origin, logical = first, base = first
        var folded = false
        var poll = origin + 65536
        func flush() {
            if start < byte {
                mappings.append(Mapping(bytes: start..<byte,
                    logical: NSRange(location: base, length: logical - base), replay: folded))
            }
            start = byte
            base = logical
            folded = false
        }
        for index in value.indices {
            let c = value[index]
            guard byte < src.count else {
                // An unfinished fence at EOF can have a synthetic final LF.
                // It occupies a logical position but consumes no source bytes.
                guard index == value.count - 1, c == 10 else { return nil }
                flush()
                mappings.append(Mapping(bytes: byte..<byte, logical: NSRange(location: logical, length: 1)))
                return mappings
            }
            if byte >= poll {
                if cancelled() { throw CancellationError() }
                poll = byte + 65536
            }
            if c & 192 != 128 {
                if folded && byte - start >= LiteralCursor.stride { flush() }
                if c == 10 && src[byte] == 13 {
                    if byte + 1 < src.count && src[byte + 1] == 10 {
                        if byte - start >= LiteralCursor.stride { flush() }
                        folded = true
                        byte += 1
                    }
                } else if c != src[byte] {
                    return nil
                }
                logical += c >= 240 ? 2 : 1
            } else if c != src[byte] {
                return nil
            }
            byte += 1
        }
        flush()
        return mappings
    }

    // Never interpret Markdown escapes or entities in a code block.
    static func replay(_ source: Source, _ m: Mapping, offset: Int, fromRaw: Bool) -> Int {
        var text = source.text
        return text.withUTF8 { bytes in
            var raw = 0, body = 0, i = m.bytes.lowerBound
            while i < m.bytes.upperBound {
                let c = bytes[i]
                if c == 13, i + 1 < m.bytes.upperBound, bytes[i + 1] == 10 {
                    if fromRaw && offset <= raw + 1 { return body }
                    if !fromRaw && offset == body { return raw }
                    raw += 1
                    i += 1
                }
                let units = c >= 240 ? 2 : 1
                if fromRaw && offset < raw + units { return body + offset - raw }
                if !fromRaw && offset < body + units { return raw + offset - body }
                raw += units
                body += units
                i += c < 128 ? 1 : (c < 224 ? 2 : (c < 240 ? 3 : 4))
            }
            return fromRaw ? body : raw
        }
    }
}
