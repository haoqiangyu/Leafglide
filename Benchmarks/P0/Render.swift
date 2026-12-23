// Appended to a disposable copy of CodeLexer.swift. Keep non-ASCII
// identifiers on String equality to preserve canonical equivalence.
import AppKit
extension CodeLanguage {
    private typealias Entry = ([UInt16], CodeRole?, Bool)
    private static let groups: [Self: [Int: [Entry]]] = {
        var result: [Self: [Int: [Entry]]] = [:]
        let operators = Set("return throw case yield await typeof void new in of".split(separator: " ").map(String.init))
        for language in keywords.keys {
            var words = keywords[language]!.union(types[language] ?? [])
            if language == .javascript || language == .typescript { words.formUnion(operators) }
            for word in words {
                let units = Array(word.utf16)
                let key = units.count * 128 + Int(units[0])
                result[language, default: [:]][key, default: []].append((units, language.role(word), operators.contains(word)))
            }
        }
        return result
    }()
    func lookup(_ word: ArraySlice<UInt16>) -> (CodeRole?, Bool) {
        let first = word.first!
        if let entries = Self.groups[self]?[word.count * 128 + Int(first)] {
            for e in entries where word.elementsEqual(e.0) { return (e.1, e.2) }
        }
        return (self != .json && self != .bash && (65...90).contains(first) ? .type : nil, false)
    }
}

func measure<T>(_ name: String, _ variant: String, _ block: () -> T) -> T {
    let start = DispatchTime.now().uptimeNanoseconds
    let result = block()
    let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
    print(String(decoding: try! JSONSerialization.data(withJSONObject: [
        "sample": name, "version": variant, "total": elapsed
    ] as [String: Any]), as: UTF8.self))
    return result
}

for language in [CodeLanguage.swift, .javascript, .typescript, .json, .bash, .rust, .go, .python] {
    let body = String(repeating: "func method(value: UInt8) { let result = true; return /foo/g }\nclass A { async await type Array Key iK mixed中文 }\n", count: 600) as NSString
    for i in 0..<30 {
        var reference: [CodeToken]?
        for use in i.isMultiple(of: 2) ? [false, true] : [true, false] {
            let tokens = measure(language.rawValue, use ? "grouped" : "original") {
                var lexer = CodeLexer(language, body: body, range: NSRange(location: 0, length: body.length))
                lexer.grouped = use
                return lexer.scan()!
            }
            if let reference {
                precondition(reference.elementsEqual(tokens) {
                    $0.lower == $1.lower && $0.upper == $1.upper && $0.role == $1.role
                })
            }
            reference = tokens
        }
    }
}

// Exact measurement only. Scope one cache to one immutable document,
// font, tab settings and wrap mode, and index by the fragment number.
let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedSystemFont(ofSize: 14, weight: .regular)]
let pieces = (0..<12).map { n in
    (0..<60).map { i in "let var\(i) = someValue[\(n)]  // 中文\t👩🏽‍💻 e\u{301} עברית" }.joined(separator: "\n")
}
func width(_ text: String) -> CGFloat {
    var longest: CGFloat = 0
    var previous: Substring?
    for line in text.split(separator: "\n") {
        if let previous, previous.utf8.elementsEqual(line.utf8) { continue }
        longest = max(longest, (line as NSString).size(withAttributes: attrs).width)
        previous = line
    }
    return longest
}
for repeated in [false, true] {
    let indices = repeated ? Array(pieces.indices) + pieces.indices.reversed() : Array(pieces.indices)
    for i in 0..<30 {
        var results = [[CGFloat]]()
        for use in i.isMultiple(of: 2) ? [false, true] : [true, false] {
            results.append(measure(repeated ? "return" : "first", use ? "cached" : "original") {
                var cache = [Int: CGFloat]()
                return indices.map { index in
                    if use, let prior = cache[index] { return prior }
                    let value = width(pieces[index])
                    if use { cache[index] = value }
                    return value
                }
            })
        }
        precondition(results[0] == results[1])
    }
}
