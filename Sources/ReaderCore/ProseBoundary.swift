// Recognize a conservative subset of one uninterrupted paragraph. Only
// decide where a fresh tree can start. cmark still parses the actual bytes.
struct ProseBoundary {
    private struct Delimiter {
        let symbol: UInt8, width: Int
    }
    private var emphasis = [Delimiter]()
    private var ticks = 0
    private var literalTail = false
    private var label = false
    private(set) var references = false

    var closed: Bool { emphasis.isEmpty && ticks == 0 && !label }

    // Only the last tree can contain an unmatched backtick. If it is
    // followed solely by literal text, there are no hidden delimiters
    // that could pair with an opener in a previous tree.
    var safeAtEOF: Bool { closed || (ticks > 0 && literalTail && emphasis.isEmpty) }

    mutating func consume(_ bytes: UnsafeBufferPointer<UInt8>, _ line: Range<Int>) -> Bool {
        let start = line.lowerBound, end = line.upperBound
        var i = start
        // Reject container markers, indentation, BOM and potential headings,
        // including inside a code span. Block processing precedes inlines.
        switch bytes[i] {
        case 65...90, 97...122, 128...238, 240...244, 42, 95, 96, 91: break
        case 48...57:
            while i < end && (48...57).contains(bytes[i]) { i += 1 }
            if i < end && (bytes[i] == 46 || bytes[i] == 41) { return false }
        default: return false
        }
        while i < end {
            let c = bytes[i]
            if c == 96 {
                let at = i
                repeat { i += 1 } while i < end && bytes[i] == c
                let width = i - at
                if width > 80 || (at == start && width >= 3) { return false }
                if ticks == 0 {
                    guard !label else { return false }
                    ticks = width
                    literalTail = true
                } else if ticks == width {
                    ticks = 0
                } else {
                    literalTail = false
                }
                continue
            }
            if ticks > 0 {
                if i == start && (c == 42 || c == 95 || c == 91) { return false }
                switch c {
                case 32, 45, 48...57, 65...90, 97...122: break
                default: literalTail = false
                }
                i += 1
                continue
            }
            switch c {
            case 42, 95:
                // Whitespace on the outside and a word on the inside make
                // the flanking direction unambiguous even for underscores.
                let at = i
                repeat { i += 1 } while i < end && bytes[i] == c
                let width = i - at
                guard !label else { return false }
                if at == start || bytes[at - 1] == 32 {
                    guard width <= 2, emphasis.count < 8, i < end, Self.word(bytes, at: i) else { return false }
                    emphasis.append(Delimiter(symbol: c, width: width))
                } else {
                    guard let opener = emphasis.popLast(), c == opener.symbol, width == opener.width,
                        i == end || bytes[i] == 32 else { return false }
                    var last = at - 1
                    while last > start && bytes[last] & 0xC0 == 0x80 { last -= 1 }
                    guard Self.word(bytes, at: last) else { return false }
                }
                continue
            case 91:
                guard closed, i == start || bytes[i - 1] != 33 else { return false }
                label = true
            case 93:
                guard label, i + 2 < end else { return false }
                label = false
                if bytes[i + 1] == 91 {
                    // A simple explicit reference needs the definition
                    // group and its expansion limits in every batch.
                    references = true
                    i += 2
                    let first = i
                    while i < end && bytes[i] != 93 {
                        switch bytes[i] {
                        case 45, 48...57, 65...90, 95, 97...122: break
                        default: return false
                        }
                        i += 1
                    }
                    guard first < i, i < end, i - first <= 999 else { return false }
                    i += 1
                    continue
                }
                guard bytes[i + 1] == 40 else { return false }
                i += 2
                let first = i
                while i < end && bytes[i] != 41 {
                    switch bytes[i] {
                    case 35, 37, 43, 45...58, 61, 63, 65...90, 95, 97...122, 126, 128...255: break
                    default: return false
                    }
                    i += 1
                }
                guard first < i && i < end else { return false }
            case 0...8, 10...31, 58, 60, 64, 92, 124, 126: return false
            case 46 where i >= start + 3:
                if bytes[i - 1] | 32 == 119 && bytes[i - 2] | 32 == 119 && bytes[i - 3] | 32 == 119 { return false }
            default: break
            }
            i += 1
        }
        return true
    }

    private static func word(_ bytes: UnsafeBufferPointer<UInt8>, at i: Int) -> Bool {
        switch bytes[i] {
        case 65...90, 97...122, 48...57: return true
        // U+4E00...U+9FFF. The buffer is the UTF-8 view of a valid String.
        case 0xE4: return bytes[i + 1] >= 0xB8
        case 0xE5...0xE9: return true
        default: return false
        }
    }
}
