import Foundation
import Markdown

// Keep a reversible byte map. cmark columns are UTF-8 byte columns, not String indices.
struct Protection {
    enum Token {
        case math(String, Bool)
        case note(String, Bool)
        case quote(String)
    }
    var text: String
    var metadata: String?
    var tokens = [Token]()
    private var literals = [String]()
    func originalLength(of token: Int) -> Int { literals[token].utf8.count }
    // Markdown can place protected input in an attribute, a link destination
    // or a code node. Keep the exact delimiters there, including escaped TeX.
    func unprotect(_ value: String) -> String {
        guard !literals.isEmpty, mayContainMarker(value) else { return value }
        let ns = value as NSString
        var out = ""
        var last = 0
        for match in tokenPattern.matches(in: value, range: NSRange(location: 0, length: ns.length)) {
            guard let i = Int(ns.substring(with: match.range(at: 1))), literals.indices.contains(i) else {
                continue
            }
            out += ns.substring(with: NSRange(location: last, length: match.range.location - last))
            out += literals[i]
            last = NSMaxRange(match.range)
        }
        out += ns.substring(from: last)
        return out
    }
    var notes = [String: Int]()
    var starts: LinePositions
    var decodedLines = [Int: (length: Int, text: String)]()
    var plainRows = [Int: PlainTable]()
    var paragraphs = [Int: Range<Int>]()
    var restoredCount = 0
    var uncompressedLength: Int?
    var changes = [(start: Int, end: Int, original: Int, delta: Int)]()
    let marker: String
    func mayContainMarker(_ value: String) -> Bool {
        if marker.utf8.count == 3 { return value.containsByte(0xEE) && value.contains(marker) }
        return value.contains(marker)
    }
    var tokenPattern: NSRegularExpression
    static let fences = try! NSRegularExpression(
        pattern: #"(?m)^(?: {0,3}>[ \t]?)*[ \t]*(`{3,}|~{3,})([^\r\n]*)"#)
    // Only a line prefix (including quote markers) can introduce a
    // definition. A colon following a reference in prose is punctuation.
    private static func definitionPrefix(_ text: NSString, at start: Int) -> Bool {
        var i = start
        var spaces = 0
        while i > 0 {
            i -= 1
            switch text.character(at: i) {
            case 10, 13: return spaces <= 3
            case 32: spaces += 1
            case 62 where spaces <= 4: spaces = 0
            default: return false
            }
        }
        return spaces <= 3
    }
    init(_ source: Source, compactScan: Bool = true, cancelled: @escaping () -> Bool = { false }) throws {
        text = source.text
        starts = source.lineBytes
        var mark = "\u{E000}"
        // U+E000 starts with EE. Most documents can skip the NSString scan entirely.
        if text.containsByte(0xEE), (text as NSString).range(of: mark, options: .literal).location != NSNotFound {
            mark = UUID().uuidString.replacingOccurrences(of: "-", with: "")
        }
        marker = mark
        tokenPattern = try NSRegularExpression(pattern: mark + "([0-9]+)\u{E001}")
        let input = text as NSString
        var edits = [(NSRange, String)]()
        var fence: String?
        var start = 0
        if let header = Self.frontMatter(source, length: input.length) {
            metadata = input.substring(with: header)
            edits.append((header, ""))
            start = NSMaxRange(header)
        }
        if text.containsByte(36) || text.containsByte(94)
            || (text.containsByte(42) && (text.containsByte(0xE2) || text.containsByte(0xE3)))
            || (text.containsByte(92) && (text.containsByte(40) || text.containsByte(91)))
        {
            let plan = ExtensionScan(source, start: start, compact: compactScan)
            var interrupted = false
            let fragment = plan.text as NSString
            var excess = false
            var list = [Token]()
            var original = [String]()
            var cursor = plan.start
            func scan(through end: Int) {
                guard end > cursor, !excess else { return }
                let bounds = NSRange(location: cursor, length: end - cursor)
                let finished = ExtensionTokens.scan(plan.text, range: bounds, cancelled: cancelled) {
                    kind, whole, content in
                    let token: Token
                    var range = whole
                    switch kind {
                    case .math(let display):
                        token = .math(fragment.substring(with: content), display)
                    case .quote:
                        token = .quote(fragment.substring(with: content))
                    case .note:
                        let id = fragment.substring(with: content)
                        let colon = NSMaxRange(range) == NSMaxRange(content) + 2
                        let definition = colon && Self.definitionPrefix(fragment, at: range.location)
                        if colon && !definition { range.length -= 1 }
                        let next = NSMaxRange(range)
                        if !definition, next < fragment.length {
                            // Explicit link and image labels belong to cmark.
                            let c = fragment.character(at: next)
                            if c == 40
                                || (c == 91 && next + 1 < fragment.length
                                    && fragment.character(at: next + 1) != 94)
                            {
                                return true
                            }
                        }
                        token = .note(id, definition)
                    }
                    edits.append((plan.original(range), mark + String(list.count) + "\u{E001}"))
                    original.append(fragment.substring(with: range))
                    list.append(token)
                    excess = list.count > 50000
                    return !excess
                }
                if !finished && !excess { interrupted = true }
            }
            // Limit each math scan to a non-fenced interval. A stray opening
            // delimiter must never consume a closing fence or another block.
            Self.fences.enumerateMatches(
                in: plan.text, range: NSRange(location: plan.start, length: fragment.length - plan.start)
            ) { m, _, stop in
                guard let m else { return }
                let delimiter = fragment.substring(with: m.range(at: 1))
                let tail = fragment.substring(with: m.range(at: 2))
                if let open = fence {
                    if delimiter.hasPrefix(open) && tail.trimmingCharacters(in: .whitespaces).isEmpty {
                        fence = nil
                        cursor = NSMaxRange(m.range)
                    }
                } else if !delimiter.hasPrefix("`") || !tail.contains("`") {
                    scan(through: m.range.location)
                    fence = delimiter
                }
                if excess || interrupted { stop.pointee = true }
            }
            if fence == nil && !interrupted { scan(through: fragment.length) }
            if interrupted { throw CancellationError() }
            literals = original
            if excess { throw Failure.complexity }
            tokens = list
            var defined = Set<String>()
            for case .note(let id, true) in tokens { defined.insert(id) }
            for case .note(let id, false) in tokens where notes[id] == nil && defined.contains(id) {
                notes[id] = notes.count + 1
            }
        }
        guard !edits.isEmpty else { return }
        var out = ""
        out.reserveCapacity(text.utf8.count)
        var last = text.startIndex
        var delta = 0
        for (range, replacement) in edits {
            let lower = String.Index(utf16Offset: range.location, in: text)
            let upper = String.Index(utf16Offset: NSMaxRange(range), in: text)
            out.append(contentsOf: text[last..<lower])
            let a = out.utf8.count
            let orig = a + delta
            delta += text.utf8.distance(from: lower, to: upper) - replacement.utf8.count
            out += replacement
            changes.append((a, out.utf8.count, orig, delta))
            last = upper
        }
        out.append(contentsOf: text[last...])
        starts = LinePositions()
        starts.append(0)
        out.withUTF8 { bytes in
            for i in bytes.indices where Source.isLineEnd(bytes, at: i) { starts.append(i + 1) }
        }
        text = out
    }
    func offset(_ loc: SourceLocation) -> Int {
        let n =
            (loc.line > 0 && loc.line <= starts.count
                ? starts[loc.line - 1] : (uncompressedLength ?? text.utf8.count))
            + max(0, loc.column - 1)
        return originalOffset(n)
    }
    func originalOffset(_ n: Int) -> Int {
        guard let first = changes.first, n >= first.start else { return n }
        let change = changes[changes.floorIndex(n) { $0.start }]
        return n < change.end ? change.original : n + change.delta
    }
}
