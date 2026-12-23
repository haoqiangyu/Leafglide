import Foundation

/// Matches store positions in the immutable heading array. Two headings with
/// the same name remain distinct, even when their parent is collapsed.
public enum JumpQuery: Equatable {
    case all
    case matches([Int])
    case line(Int)  // zero-based source line
    case invalidLine

    /// A nil result leaves ordinary text (including bare numbers) to the caller.
    public static func sourceLine(_ input: String, lines: Int) -> Self? {
        guard input.first == ":" || input.first == "：" || input.first?.isWhitespace == true else { return nil }
        let key = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if key.first == ":" || key.first == "：" {
            let suffix = key.dropFirst().trimmingCharacters(in: .whitespaces)
            if suffix.utf8.allSatisfy({ $0 >= 48 && $0 <= 57 }) {
                guard let n = Int(suffix), n > 0, n <= lines else { return .invalidLine }
                return .line(n - 1)
            }
        }
        return nil
    }

    public static func resolve(
        _ input: String, headings: [Heading], lines: Int, cancelled: () -> Bool = { false }
    ) throws -> Self {
        try resolve(input, headings: headings, lines: lines, cancelled: cancelled) { _, _ in }
    }

    static func resolve(
        _ input: String, headings: [Heading], lines: Int?, exact: Bool = false, cancelled: () -> Bool,
        onMatch: (String, Range<String.Index>) -> Void
    ) throws -> Self {
        if cancelled() { throw CancellationError() }
        let key = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if key.isEmpty { return .all }
        if let lines, let command = sourceLine(key, lines: lines) { return command }
        // A paste can be much longer than every individual heading. Check the
        // key once. Case and width can still expand mixed text (e.g. ß → ss).
        let length = key.utf8.count >= 256 ? key.utf16.count : 0
        let simple = length > 0 && key.utf16.allSatisfy(Search.plainPattern)
        var wide: Search.WidePattern?
        var indices = [Int]()
        for i in headings.indices {
            if i.isMultiple(of: 32), cancelled() { throw CancellationError() }
            let title = headings[i].title
            if length > 0 {
                // The same conservative expansion bound used in document search.
                let units = title.utf16.count
                if length > units * 8 { continue }
                if simple && units < length && title.utf16.allSatisfy(Search.plainPattern) { continue }
            }
            if let match = try Search.headingMatch(title, query: key, simple: simple, wide: &wide, exact: exact, cancelled: cancelled) {
                onMatch(title, match)
                indices.append(i)
            }
        }
        return .matches(indices)
    }
}

extension Source {
    /// Decode only a bounded prefix. A JSON line can be the whole file.
    public func previewLine(_ index: Int) -> String {
        guard lineBytes.indices.contains(index) else { return "" }
        let bytes = text.utf8
        let lower = lineBytes[index]
        let upper = index + 1 < lineBytes.count ? lineBytes[index + 1] - 1 : bytes.count
        var end = min(upper, lower + 640)
        let first = bytes.index(bytes.startIndex, offsetBy: lower)
        var last = bytes.index(bytes.startIndex, offsetBy: end)
        while end < upper && end > lower && bytes[last] & 0xc0 == 0x80 {
            last = bytes.index(before: last)
            end -= 1
        }
        return String(decoding: bytes[first..<last], as: UTF8.self).trimmingCharacters(
            in: .whitespacesAndNewlines)
            + (end < upper ? "…" : "")
    }
}
