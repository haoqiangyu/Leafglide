import Foundation

enum CodeLanguage: String {
    case swift, rust, python, javascript, typescript, json, bash, go

    init?(label: String) {
        guard label.utf8.count <= 32 else { return nil }
        switch label.lowercased() {
        case "py", "python3": self = .python
        case "js", "mjs", "cjs": self = .javascript
        case "ts": self = .typescript
        case "rs": self = .rust
        case "sh", "shell": self = .bash
        case "golang": self = .go
        case let name:
            guard let language = Self(rawValue: name) else { return nil }
            self = language
        }
    }

    private static let script =
        "async await break case catch class const continue debugger default delete do else export extends false finally for from function get if import in instanceof let new null of return set static super switch this throw true try typeof undefined var void while with yield"
    private static let keywords: [Self: Set<String>] = [
        .swift:
            "actor any as associatedtype async await break case catch class continue convenience default defer deinit do else enum extension fallthrough false fileprivate final for func guard if import in init inout internal is let mutating nil nonisolated open operator override private protocol public repeat required rethrows return self Self some static struct subscript super switch throw throws true try typealias var weak where while",
        .rust:
            "as async await break const continue crate dyn else enum extern false fn for if impl in let loop match mod move mut pub ref return self Self static struct super trait true type unsafe use where while",
        .python:
            "and as assert async await break case class continue def del elif else except False finally for from global if import in is lambda match None nonlocal not or pass raise return True try while with yield",
        .javascript: script,
        .typescript: script
            + " abstract as asserts declare enum implements infer interface is keyof module namespace private protected public readonly satisfies type",
        .json: "false true null",
        .go:
            "break case chan const continue default defer else fallthrough false for func go goto if import interface map nil package range return select struct switch true type var",
        .bash:
            "case do done elif else esac fi for function if in select then time until while break continue cd declare echo eval exec exit export false local printf read readonly return set shift source test true unset",
    ].mapValues { Set($0.split(separator: " ").map(String.init)) }
    private static let types: [Self: Set<String>] = [
        .rust: "bool char str f32 f64 i8 i16 i32 i64 i128 isize u8 u16 u32 u64 u128 usize",
        .go:
            "any bool byte complex64 complex128 error float32 float64 int int8 int16 int32 int64 rune string uint uint8 uint16 uint32 uint64 uintptr",
        .typescript: "any bigint boolean never number object string symbol unknown",
        .python: "bool bytes complex dict float int list object set str tuple type",
    ].mapValues { Set($0.split(separator: " ").map(String.init)) }

    func role(_ word: String) -> CodeRole? {
        if Self.keywords[self]?.contains(word) == true { return .keyword }
        if Self.types[self]?.contains(word) == true { return .type }
        if self != .json && self != .bash, let first = word.utf8.first, (65...90).contains(first) { return .type }
        return nil
    }
}

enum CodeRole: UInt8, CaseIterable { case string, keyword, number, comment, type, key, variable }

// Positions are UTF-16 indices relative to the beginning of a size-limited
// block. Even a dense stream of tokens takes eight bytes per token.
struct CodeToken {
    private let start: UInt32
    private let endAndRole: UInt32
    init(_ start: Int, _ end: Int, _ role: CodeRole) {
        self.start = UInt32(start)
        endAndRole = UInt32(end) << 3 | UInt32(role.rawValue)
    }
    var lower: Int { Int(start) }
    var upper: Int { Int(endAndRole >> 3) }
    var role: CodeRole { CodeRole(rawValue: UInt8(endAndRole & 7))! }
}

// A single forward scan per visible block. No parsing or evaluation of user
// code. Unsupported constructs keep their literal text and base foreground.
struct CodeLexer {
    let language: CodeLanguage
    private let text: [UInt16]
    private var i = 0
    private var expectsValue = true
    private var heredoc: (word: ArraySlice<UInt16>, stripTabs: Bool)?

    init(_ language: CodeLanguage, body: NSString, range: NSRange) {
        self.language = language
        text = [UInt16](unsafeUninitializedCapacity: range.length) { buffer, length in
            if let address = buffer.baseAddress { body.getCharacters(address, range: range) }
            length = range.length
        }
    }

    private func at(_ offset: Int) -> UInt16 { text.indices.contains(offset) ? text[offset] : 0 }
    private var c: UInt16 { at(i) }
    private var next: UInt16 { at(i + 1) }
    private var script: Bool { language == .javascript || language == .typescript }
    private func digit(_ n: UInt16) -> Bool { (48...57).contains(n) }
    private func letter(_ n: UInt16) -> Bool {
        n == 95 || (65...90).contains(n) || (97...122).contains(n) || n >= 128
    }
    private mutating func skipSpaces() { while c == 32 || c == 9 { i += 1 } }

    mutating func scan(cancelled: () -> Bool = { false }) -> [CodeToken]? {
        var tokens = [CodeToken]()
        var checkpoint = 0
        while i < text.count {
            if i >= checkpoint {
                if cancelled() { return nil }
                checkpoint = i + 2048
            }
            let start = i
            if let role = token() { tokens.append(CodeToken(start, i, role)) }
            assert(i > start)
        }
        return cancelled() ? nil : tokens
    }

    private mutating func token() -> CodeRole? {
        let first = c
        if first == 10, let marker = heredoc {
            heredoc = nil
            i += 1
            while i < text.count {
                if marker.stripTabs { while c == 9 { i += 1 } }
                let start = i
                while i < text.count && c != 10 { i += 1 }
                if text[start..<i].elementsEqual(marker.word) { break }
                if i < text.count { i += 1 }
            }
            return .string
        }
        if first <= 32 {
            i += 1
            return nil
        }
        if language == .bash {
            if first == 60, next == 60 { return beginHereDocument() }
            if first == 92 {
                i = min(text.count, i + 2)
                return nil
            }
            if first == 36, next == 123 {
                i += 2
                while i < text.count, c != 10 && c != 125 { i += 1 }
                if c == 125 { i += 1 }
                return .variable
            }
            if first == 36, letter(next) || digit(next) || next == 35 || next == 63 {
                i += 2
                while letter(c) || digit(c) { i += 1 }
                return .variable
            }
        }
        let slashComments = language != .python && language != .bash && language != .json
        let shellBoundary = i == 0 || at(i - 1) <= 32 || [59, 124, 38, 40, 41].contains(at(i - 1))
        if (first == 47 && slashComments && next == 47)
            || (first == 35 && (language == .python || (language == .bash && shellBoundary)))
            || (first == 35 && i == 0 && next == 33 && language != .json)
        {
            while i < text.count && c != 10 { i += 1 }
            return .comment
        }
        if first == 47 && slashComments && next == 42 {
            i += 2
            var depth = 1
            let nested = language == .swift || language == .rust
            while i < text.count && depth > 0 {
                if c == 42 && next == 47 {
                    depth -= 1
                    i += 2
                } else if nested && c == 47 && next == 42 {
                    depth += 1
                    i += 2
                } else {
                    i += 1
                }
            }
            return .comment
        }
        if script && first == 47 && expectsValue { return regexp() }
        if first == 35 && language == .swift || first == 114 && language == .rust {
            let start = i + (language == .rust ? 1 : 0)
            var end = start
            // Limit the delimiter length to bound work on malformed input.
            while at(end) == 35 && end - start < 255 { end += 1 }
            if at(end) == 34 {
                i = end
                return quoted(hashes: end - start, raw: true)
            }
            if first == 35 {
                i = end
                return nil
            }
        }
        if first == 39 && language == .rust && letter(next) && at(i + 2) != 39
            && !(next >= 0xD800 && next <= 0xDBFF && at(i + 3) == 39)
        {
            i += 2
            while letter(c) || digit(c) { i += 1 }
            return .variable
        }
        if first == 34 || (first == 39 && language != .json)
            || (first == 96 && (script || language == .go || language == .bash || language == .swift))
        {
            return quoted()
        }
        if digit(first) || (first == 46 && digit(next)) {
            number()
            expectsValue = false
            return .number
        }
        if letter(first) || (script && first == 36) {
            let start = i
            i += 1
            while letter(c) || digit(c) || (script && c == 36) { i += 1 }
            expectsValue = false
            if i - start > 24 || first >= 128 { return nil }
            let name = String(decoding: text[start..<i], as: UTF16.self)
            if script {
                switch name {
                case "return", "throw", "case", "yield", "await", "typeof", "void", "new", "in", "of":
                    expectsValue = true
                default: break
                }
            }
            return language.role(name)
        }
        i += 1
        expectsValue = first != 41 && first != 93 && first != 125 && first != 46
        return nil
    }

    private mutating func number() {
        if c == 48, [88, 120, 66, 98, 79, 111].contains(next) {
            let radix = next | 32
            i += 2
            while digit(c) || c == 95 || (radix == 120 && (97...102).contains(c | 32)) { i += 1 }
            return
        }
        while digit(c) || c == 95 { i += 1 }
        if c == 46 && digit(next) {
            i += 1
            while digit(c) || c == 95 { i += 1 }
        }
        if c == 69 || c == 101 {
            let exponent = i + (next == 43 || next == 45 ? 2 : 1)
            if digit(at(exponent)) {
                i = exponent
                while digit(c) || c == 95 { i += 1 }
            }
        }
    }

    private mutating func quoted(hashes: Int = 0, raw: Bool = false) -> CodeRole {
        expectsValue = false
        let quote = c
        let triple = (language == .swift || language == .python) && next == quote && at(i + 2) == quote
        let multiline = triple || quote == 96 || language == .rust || language == .bash
        let escapes = !raw && !(language == .go && quote == 96) && !(language == .bash && quote == 39)
        i += triple ? 3 : 1
        while i < text.count {
            if !multiline && c == 10 { break }
            if escapes && c == 92 {
                i = min(text.count, i + 2)
                continue
            }
            if c == quote && (!triple || (next == quote && at(i + 2) == quote)) {
                i += triple ? 3 : 1
                var consumed = 0
                while consumed < hashes && c == 35 {
                    i += 1
                    consumed += 1
                }
                if consumed < hashes { continue }
                if language == .json {
                    var after = i
                    while after < text.count && at(after) <= 32 { after += 1 }
                    if at(after) == 58 {
                        // The colon belongs to the field label. Keep the two
                        // together as one color run in compact JSON.
                        i = after + 1
                        return .key
                    }
                }
                break
            }
            i += 1
        }
        return .string
    }

    private mutating func regexp() -> CodeRole {
        i += 1
        var bracket = false
        while i < text.count && c != 10 {
            if c == 92 {
                i = min(text.count, i + 2)
                continue
            }
            if c == 47 && !bracket {
                i += 1
                while letter(c) { i += 1 }
                break
            }
            if c == 91 { bracket = true }
            if c == 93 { bracket = false }
            i += 1
        }
        expectsValue = false
        return .string
    }

    private mutating func beginHereDocument() -> CodeRole? {
        i += 2
        if c == 60 {
            i += 1
            return nil
        }
        let strip = c == 45
        if strip { i += 1 }
        skipSpaces()
        let quote: UInt16 = c == 39 || c == 34 ? c : 0
        if quote != 0 { i += 1 }
        let start = i
        while letter(c) || digit(c) { i += 1 }
        if i > start, quote == 0 || c == quote {
            heredoc = (text[start..<i], strip)
            if quote != 0 { i += 1 }
            return .string
        }
        return nil
    }
}
