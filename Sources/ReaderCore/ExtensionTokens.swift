import Foundation

/// Scan non-fenced intervals before cmark consumes escapes. Positions used by
/// the grammar are UTF-8 bytes. Only completed tokens need UTF-16 ranges.
struct ExtensionTokens {
    enum Kind {
        case math(display: Bool)
        case note
    }

    static func scan(
        _ text: String, range: NSRange, cancelled: () -> Bool,
        visit: (Kind, NSRange, NSRange) -> Bool
    ) -> Bool {
        let start = String.Index(utf16Offset: range.location, in: text)
        let end = String.Index(utf16Offset: NSMaxRange(range), in: text)
        let lower = text.utf8.distance(from: text.startIndex, to: start)
        let upper = text.utf8.distance(from: text.startIndex, to: end)
        var input = text
        return input.withUTF8 { bytes in
            var scanner = ExtensionTokens(text: text, bytes: bytes, start: lower, end: upper)
            return scanner.read(cancelled: cancelled, visit: visit)
        }
    }

    let text: String
    let bytes: UnsafeBufferPointer<UInt8>
    let start: Int
    let end: Int
    // After a failed lookahead, no later opener of the same type can
    // succeed before this boundary. Do not rescan long malformed suffixes.
    private var noNote = 0
    private var noParen = 0
    private var noBracket = false
    private var noDoubleDollar = false
    private var noCode = [Int]()

    private func range(_ a: Int, _ b: Int) -> NSRange {
        let lower = text.utf8.index(text.startIndex, offsetBy: a)
        let upper = text.utf8.index(text.startIndex, offsetBy: b)
        return NSRange(lower..<upper, in: text)
    }

    private func scalar(_ i: Int) -> Unicode.Scalar {
        text.unicodeScalars[text.utf8.index(text.startIndex, offsetBy: i)]
    }

    private func whitespace(_ i: Int) -> Bool {
        let c = bytes[i]
        return c == 32 || (9...13).contains(c)
            || ((c == 0xC2 || c == 0xE1 || c == 0xE2 || c == 0xE3) && scalar(i).properties.isWhitespace)
    }

    private func newline(_ i: Int) -> Bool {
        switch bytes[i] {
        case 10, 13: return true
        case 0xC2: return i + 1 < end && bytes[i + 1] == 0x85
        case 0xE2:
            return i + 2 < end && bytes[i + 1] == 0x80 && (bytes[i + 2] == 0xA8 || bytes[i + 2] == 0xA9)
        default: return false
        }
    }

    private func atLineStart(_ i: Int) -> Bool {
        if i == start { return true }
        switch bytes[i - 1] {
        case 10, 13: return true
        case 0x85: return i >= start + 2 && newline(i - 2)
        case 0xA8, 0xA9: return i >= start + 3 && newline(i - 3)
        default: return false
        }
    }

    private mutating func skipCode(_ i: Int) -> Int {
        var next = i + 1
        while next < end && bytes[next] == 96 { next += 1 }
        let length = next - i
        // Same limit and exact run length as swift-cmark's inline parser.
        guard length <= 80 else { return next }
        if noCode.isEmpty { noCode = Array(repeating: 0, count: 81) }
        if i < noCode[length] { return next }
        var j = next
        while j < end && !newline(j) {
            if bytes[j] != 96 {
                j += 1
                continue
            }
            let tick = j
            repeat { j += 1 } while j < end && bytes[j] == 96
            if j - tick == length { return j }
        }
        noCode[length] = j
        return next
    }

    private mutating func noteEnd(_ i: Int) -> Int? {
        guard i >= noNote else { return nil }
        var j = i + 2
        while j < end && !whitespace(j) {
            if bytes[j] == 93 { return j > i + 2 ? j : nil }
            j += 1
        }
        noNote = j
        return nil
    }

    // All three paired forms require a nonempty body. Only the two
    // display forms can cross a line break.
    private mutating func pairEnd(_ i: Int, dollar: Bool, display: Bool) -> Int? {
        if dollar ? noDoubleDollar : (display ? noBracket : i < noParen) { return nil }
        let a: UInt8 = dollar ? 36 : 92
        let b: UInt8 = dollar ? 36 : (display ? 93 : 41)
        var j = i + 2
        while j < end {
            if !display && newline(j) { break }
            if j > i + 2 && bytes[j] == a && j + 1 < end && bytes[j + 1] == b { return j }
            j += 1
        }
        if dollar { noDoubleDollar = true } else if display { noBracket = true } else { noParen = j }
        return nil
    }

    private func digitWidth(_ i: Int) -> Int {
        guard i < end else { return 0 }
        if bytes[i] < 128 { return (48...57).contains(bytes[i]) ? 1 : 0 }
        let s = scalar(i)
        return s.properties.generalCategory == .decimalNumber ? s.utf8.count : 0
    }

    private func isPrice(_ i: Int) -> Bool {
        var j = i
        func digits() {
            while true {
                let n = digitWidth(j)
                if n == 0 { return }
                j += n
            }
        }
        digits()
        if j == i { return false }
        if j < end && bytes[j] == 46 && digitWidth(j + 1) > 0 {
            j += 1
            digits()
        }
        if j < end && bytes[j] == 44 { return true }
        let before = j
        while j < end && (bytes[j] == 32 || bytes[j] == 9) { j += 1 }
        return j > before && j < end && (65...90).contains(bytes[j] & 0xDF)
    }

    private func dollarEnd(_ i: Int) -> Int? {
        var j = i + 1
        guard j < end, !whitespace(j), !isPrice(j) else { return nil }
        var space = false
        while j < end {
            switch bytes[j] {
            case 36:
                return j > i + 1 && !space && digitWidth(j + 1) == 0 ? j : nil
            case 96: return nil
            case 92:
                j += 1
                if j == end || newline(j) { return nil }
                space = false
            case 9, 32: space = true
            default:
                if whitespace(j) { return nil }
                space = false
            }
            j += 1
        }
        return nil
    }

    private mutating func read(
        cancelled: () -> Bool, visit: (Kind, NSRange, NSRange) -> Bool
    ) -> Bool {
        var i = start
        var checkpoint = start
        while i < end {
            if i >= checkpoint {
                if cancelled() { return false }
                checkpoint = i + 65536
            }
            let c = bytes[i]
            switch c {
            case 9, 32:
                if atLineStart(i)
                    && (c == 9
                        || (i + 3 < end && bytes[i + 1] == 32
                            && bytes[i + 2] == 32 && bytes[i + 3] == 32))
                {
                    while i < end && !newline(i) { i += 1 }
                    continue
                }
            case 96:
                i = skipCode(i)
                continue
            case 91 where i + 1 < end && bytes[i + 1] == 94:
                if let close = noteEnd(i) {
                    let next = close + 1
                    let colon = next < end && bytes[next] == 58
                    let limit = next + (colon ? 1 : 0)
                    if !visit(.note, range(i, limit), range(i + 2, close)) { return false }
                    i = limit
                    continue
                }
            case 36, 92:
                guard i + 1 < end else { return true }
                let next = bytes[i + 1]
                if c == 92 {
                    if next == 36 || next == 92 || next == 96 {
                        i += 2
                        continue
                    }
                    if next != 40 && next != 91 {
                        i += 1
                        continue
                    }
                    if next == 91 {
                        let j = i + 2
                        if j < end && bytes[j] == 94 {
                            i = j + 1
                            continue
                        }
                        if j + 1 < end && bytes[j] == 92 && bytes[j + 1] == 94 {
                            i = j + 2
                            continue
                        }
                    }
                }
                let display = next != 40
                if c == 92 || next == 36, let close = pairEnd(i, dollar: c == 36, display: display) {
                    if !visit(.math(display: display), range(i, close + 2), range(i + 2, close)) { return false }
                    i = close + 2
                    continue
                }
                if c == 36, let close = dollarEnd(i) {
                    if !visit(.math(display: false), range(i, close + 1), range(i + 1, close)) { return false }
                    i = close + 1
                    continue
                }
            default: break
            }
            i += 1
        }
        return true
    }
}
