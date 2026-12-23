import Foundation

extension Paths {
    /// Keep the result in tab order, including empty tabs. Multiple views of
    /// one file share a directory hint and are numbered in their visible order.
    public static func tabContexts(_ urls: [URL?]) -> [(parent: String?, position: String?)] {
        var result = Array<(parent: String?, position: String?)>(repeating: (nil, nil), count: urls.count)
        var names = [String: [Int]]()
        for (index, url) in urls.enumerated() {
            if let url { names[url.lastPathComponent, default: []].append(index) }
        }
        // Don't decode full paths for unique names or resolve any bookmarks.
        for slots in names.values where slots.count > 1 {
            var files = [String: [Int]]()
            for index in slots {
                if let url = urls[index] { files[displayPath(url), default: []].append(index) }
            }
            if files.count > 1 {
                shortestParents(files, path: { $0.key }) { file, parent in
                    for i in file.value { result[i].parent = parent }
                }
            }
            for indices in files.values where indices.count > 1 {
                for (offset, i) in indices.enumerated() {
                    result[i].position = "\(offset + 1)/\(indices.count)"
                }
            }
        }
        return result
    }

    /// Local presentation state only. Never use this for access or file
    /// identity. A bookmark can spell /var as /private/var even for
    /// the same document. Avoid filesystem queries for dormant tabs.
    public static func displayPath(_ url: URL) -> String {
        var path = url.path
        // Only a repeated slash or a dot component can require rewriting.
        // Normalize those lexically, without resolving arbitrary symlinks.
        var dots: Int?
        for byte in path.utf8 {
            if byte == 0x2F {
                if let dots, dots <= 2 {
                    path = NSString.path(withComponents: url.standardized.pathComponents)
                    break
                }
                dots = 0
            } else if byte == 0x2E {
                dots? += 1
            } else {
                dots = nil
            }
        }
        if path.hasPrefix("/private/var/") || path.hasPrefix("/private/tmp/") || path.hasPrefix("/private/etc/") {
            return String(path.dropFirst("/private".count))
        }
        return path
    }

    /// Recent items are keyed by URL, without per-view numbering.
    public static func tabParents(_ urls: [URL]) -> [URL: String] {
        var result = [URL: String]()
        for group in Dictionary(grouping: urls, by: \.lastPathComponent).values where group.count > 1 {
            shortestParents(group, path: { $0.path }) { result[$0] = $1 }
        }
        return result
    }

    private static func shortestParents<Item>(
        _ items: some Collection<Item>, path: (Item) -> String, apply: (Item, String) -> Void
    ) {
        let entries = items.map { item in
            let path = path(item)
            // Split decoded paths on the slash byte, even when the next
            // component starts with a combining mark. Keep the root distinct.
            var parts = path.utf8.split(separator: 0x2F).dropLast().reversed().map {
                String(decoding: $0, as: UTF8.self)
            }
            if path.utf8.first == 0x2F { parts.append("") }
            return (item: item, parts: parts)
        }.sorted { $0.parts.lexicographicallyPrecedes($1.parts) }

        // In reverse directory order, a longest shared suffix is always
        // adjacent. Compare each pair once, reusing the previous match.
        var left = 0
        for (index, entry) in entries.enumerated() {
            var right = 0
            if index + 1 < entries.count {
                let next = entries[index + 1].parts
                while right < min(entry.parts.count, next.count), entry.parts[right] == next[right] {
                    right += 1
                }
            }
            let suffix = entry.parts.prefix(max(left, right) + 1).reversed().joined(separator: "/")
            apply(entry.item, suffix.isEmpty ? "/" : suffix)
            left = right
        }
    }
}

extension JumpQuery {
    /// Match all words in any order. Preserve tab order within a rank and
    /// prefer a matching file name to incidental hits in ancestor directories.
    /// Never resolve bookmarks or read file attributes on this path.
    public static func resolveTabs(
        _ input: String, urls: [URL?], start: String, exact: Bool = false, cancelled: () -> Bool = { false }
    ) throws -> Self {
        if cancelled() { throw CancellationError() }
        var options: String.CompareOptions = [.widthInsensitive, .diacriticInsensitive]
        if !exact { options.insert(.caseInsensitive) }
        let locale = Locale(identifier: "en_US_POSIX")
        func fold(_ s: String) -> String { s.folding(options: options, locale: locale) }
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { return .all }
        // Do not tokenize a pasted document into millions of temporary strings.
        if text.utf8.count > 16_384 { return .matches([]) }
        let key = fold(text)
        // Ranking still compares the complete phrase. For the unordered
        // fallback each term needs only one match, even after a long paste.
        var words = [String]()
        var seen = Set<Substring>()
        let unique = key.utf8.count >= 64
        for (index, part) in key.split(whereSeparator: { $0.isWhitespace }).enumerated() {
            if index > 0, index.isMultiple(of: 256), cancelled() { throw CancellationError() }
            if !unique || seen.insert(part).inserted { words.append(String(part)) }
        }
        guard !words.isEmpty else { return .matches([]) }
        var ranks = Array(repeating: [Int](), count: 4)
        for (i, url) in urls.enumerated() {
            if i.isMultiple(of: 16), cancelled() { throw CancellationError() }
            let name = fold(url?.lastPathComponent ?? start)
            if name == key {
                ranks[0].append(i)
            } else if name.hasPrefix(key) {
                ranks[1].append(i)
            } else if words.allSatisfy({ name.contains($0) }) {
                ranks[2].append(i)
            } else if let url {
                let path = fold(url.path)
                if words.allSatisfy({ path.contains($0) }) { ranks[3].append(i) }
            }
        }
        return .matches(ranks.flatMap { $0 })
    }
}
