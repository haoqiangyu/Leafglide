import Foundation

/// Scan non-fenced intervals before cmark consumes escapes. Positions used by
/// the grammar are UTF-8 bytes. Only completed tokens need UTF-16 ranges.
struct ExtensionTokens {
    enum Kind {
        case math(display: Bool)
        case note
        case quote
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

    // Exported JSON can escape both brackets and braces. Look for an object
    // key, not just a brace: a TeX set can also begin with \{ and a quote.
    private func isJSONArray(_ open: Int, _ first: Int, _ close: Int) -> Bool {
        var j = first
        if bytes[j] == 92 { j += 1 }
        if j < close && bytes[j] == 123 {
            j += 1
            while j < close && whitespace(j) { j += 1 }
            guard j < close && bytes[j] == 34 else { return false }
            j += 1
            while j < close && bytes[j] != 34 { j += bytes[j] == 92 ? 2 : 1 }
            j += 1
            while j < close && whitespace(j) { j += 1 }
            return j < close && bytes[j] == 58
        }

        // A number list by itself can be math. Require a quoted field name
        // and validate the whole list so e.g. "point": \[1, \sqrt{2}\] survives.
        var k = open
        while k > start && (bytes[k - 1] == 32 || bytes[k - 1] == 9) { k -= 1 }
        guard k > start && bytes[k - 1] == 58 else { return false }
        k -= 1
        while k > start && (bytes[k - 1] == 32 || bytes[k - 1] == 9) { k -= 1 }
        guard k > start && bytes[k - 1] == 34 else { return false }
        if bytes[first] == 34 { return true }
        switch bytes[first] {
        case 45, 48...57, 102, 110, 116:  // Number, false, null, true.
            var array = Data(bytes[(open + 1)..<close])
            array.append(93)
            return (try? JSONSerialization.jsonObject(with: array)) != nil
        default: return false
        }
    }

    // A new opener starts a fresh candidate, so even malformed runs are linear.
    // On rejection leave the original escapes to cmark, including any formatting.
    private func bracketEnd(_ i: Int) -> Int? {
        var j = i + 2
        var first: Int?
        var lineBreak = false
        while j < end {
            if Source.isLineEnd(bytes, at: j) {
                if lineBreak { return nil }
                lineBreak = true
            } else if !whitespace(j) {
                lineBreak = false
                if bytes[j] == 92 && j + 1 < end {
                    switch bytes[j + 1] {
                    case 93:
                        guard let first, !isJSONArray(i, first, j) else { return nil }
                        return j
                    case 91: return nil
                    case 34, 42, 43, 45, 46, 61, 94, 96, 126:
                        // Markdown punctuation escapes unsupported by SwiftMath.
                        return nil
                    case 92:  // TeX row break, possibly followed by [spacing].
                        first = first ?? j
                        j += 2
                        continue
                    default: break
                    }
                }
                first = first ?? j
            }
            j += 1
        }
        return nil
    }

    private mutating func pairEnd(_ i: Int, dollar: Bool, display: Bool) -> Int? {
        if display && !dollar { return bracketEnd(i) }
        if dollar ? noDoubleDollar : i < noParen { return nil }
        let a: UInt8 = dollar ? 36 : 92
        let b: UInt8 = dollar ? 36 : 41
        var j = i + 2
        while j < end {
            if !display && newline(j) { break }
            if j > i + 2 && bytes[j] == a && j + 1 < end && bytes[j + 1] == b { return j }
            j += 1
        }
        if dollar { noDoubleDollar = true } else { noParen = j }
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

    // CommonMark treats the stars in 字**“ and ”**字 as facing away
    // from the quotation. Mask only the adjacent quote, leaving cmark
    // responsible for pairing delimiters and parsing the contents.
    private func strongQuote(at i: Int) -> NSRange? {
        guard i > start, i + 2 < end, bytes[i + 1] == 42,
            bytes[i - 1] >= 128, bytes[i + 2] >= 128 else { return nil }
        let stars = text.utf8.index(text.startIndex, offsetBy: i)
        let left = text.unicodeScalars[text.unicodeScalars.index(before: stars)]
        let right = scalar(i + 2)
        if left.properties.isIdeographic, "“‘「『".unicodeScalars.contains(right) {
            return range(i + 2, i + 2 + right.utf8.count)
        }
        if right.properties.isIdeographic, "”’」』".unicodeScalars.contains(left) {
            return range(i - left.utf8.count, i)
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
            case 42:
                if let quote = strongQuote(at: i), !visit(.quote, quote, quote) { return false }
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
