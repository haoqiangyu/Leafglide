import Foundation

public struct Entry: Identifiable {
    public var id: URL { url }
    // A visible cell or an open request needs a URL. Other rows share the
    // directory URL and the name already retained by the directory index.
    public let directory: URL
    public var url: URL { directory.appendingPathComponent(name, isDirectory: folder) }
    public let name: String
    public let folder: Bool
    public let level: Int
}

public enum Tree {
    public static let rowLimit = 10_000
    public static let watchLimit = 97

    // Cache names, not prefetched NSURLs (which retain resource dictionaries).
    // Each operation reads one immutable snapshot and returns only the directories
    // it visited. A cancelled scan can never publish half an index.
    fileprivate struct Child {
        let name: String
        let folder: Bool
        let hidden: Bool
    }
    fileprivate struct Listing {
        let stamp: Stamp
        let children: [Child]
    }
    public struct Index {
        fileprivate var includeTXT = false
        fileprivate var listings = [URL: Listing]()
        public init() {}
        public private(set) var count = 0
        fileprivate mutating func store(_ children: [Child], in dir: URL, at stamp: Stamp) {
            guard listings.count < 256, count + children.count <= 16_384 else { return }
            listings[dir] = Listing(stamp: stamp, children: children)
            count += children.count
        }
        public mutating func invalidate(_ url: URL) {
            if let old = listings.removeValue(forKey: url) { count -= old.children.count }
        }
    }
    public struct Result {
        public fileprivate(set) var rows = [Entry]()
        public fileprivate(set) var directories = [URL]()
        public fileprivate(set) var truncated = false
        public fileprivate(set) var incomplete = false
        public fileprivate(set) var limitedMonitoring = false
        public fileprivate(set) var index = Index()
    }

    private static let skip = Set([".git", "node_modules", ".build", "build", "DerivedData", "dist", "target"])
    private static let keys: Set<URLResourceKey> = [
        .isDirectoryKey, .isSymbolicLinkKey, .isPackageKey, .isHiddenKey, .isRegularFileKey,
    ]

    private static func candidate(_ item: URL, includeTXT: Bool) throws -> Child? {
        let name = item.lastPathComponent
        guard !skip.contains(name) else { return nil }
        let flags = try item.resourceValues(forKeys: keys)
        guard flags.isSymbolicLink != true else { return nil }
        let folder = flags.isDirectory == true
        if folder {
            if flags.isPackage == true { return nil }
        } else if flags.isRegularFile != true || !Paths.extensions.contains(item.pathExtension.lowercased())
            && !(includeTXT && item.pathExtension.lowercased() == "txt") {
            return nil
        }
        return Child(name: name, folder: folder, hidden: name.hasPrefix(".") || flags.isHidden == true)
    }

    // Stream the same documents as the file tree, independent of expansion,
    // filename filters and the tree's visible row limit.
    static func walkDocuments(
        _ root: URL, hidden: Bool, includeTXT: Bool = false, cancelled: () -> Bool, skipped: @escaping () -> Void,
        visit: (URL) throws -> Bool
    ) throws {
        if cancelled() { throw CancellationError() }
        guard let iterator = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: Array(keys), options: [.skipsPackageDescendants],
            errorHandler: { _, _ in skipped(); return true }
        ) else { skipped(); return }
        var more = true
        while more {
            more = try autoreleasepool {
                if cancelled() { throw CancellationError() }
                guard let url = iterator.nextObject() as? URL else { return false }
                let child: Child?
                do { child = try candidate(url, includeTXT: includeTXT) } catch { skipped(); child = nil }
                guard let child, hidden || !child.hidden else {
                    iterator.skipDescendants()
                    return true
                }
                if child.folder {
                    if iterator.level >= 64 { iterator.skipDescendants(); skipped() }
                    return true
                }
                return try visit(url)
            }
        }
    }

    private enum Rank: Int, CaseIterable {
        case fullHere, fullBelow, stemHere, stemBelow, folder, prefix, folderPrefix, substring
    }
    private static func rank(
        _ name: String, _ range: Range<String.Index>, folder: Bool, root: Bool
    ) -> Rank {
        if range.lowerBound != name.startIndex { return .substring }
        if range.upperBound == name.endIndex {
            if folder { return .folder }
            return root ? .fullHere : .fullBelow
        }
        if folder { return .folderPrefix }
        if name[range.upperBound...].first == ".", name.lastIndex(of: ".") == range.upperBound {
            return root ? .stemHere : .stemBelow
        }
        return .prefix
    }

    /// Rank explicitly opened documents like files at the root, preserving tab order within a tier.
    public static func matchingNames(_ urls: [URL], query: String, exact: Bool, cancelled: () -> Bool) throws -> [URL] {
        var tiers = Array(repeating: [URL](), count: Rank.allCases.count)
        for url in urls {
            if cancelled() { throw CancellationError() }
            let name = url.lastPathComponent
            if let match = name.range(of: query, options: exact ? [] : .caseInsensitive, locale: .current) {
                tiers[rank(name, match, folder: false, root: true).rawValue].append(url)
            }
        }
        return tiers.flatMap { $0 }
    }

    private static func sort(_ children: inout [Child], cancelled: () -> Bool) throws {
        var comparisons = 0
        try children.sort { a, b in
            comparisons += 1
            if comparisons.isMultiple(of: 128), cancelled() { throw CancellationError() }
            if a.folder != b.folder { return a.folder }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
    }
    private static func listing(_ dir: URL, hidden: Bool, includeTXT: Bool, filter: String, exact: Bool, probe: Bool, cancelled: () -> Bool) throws -> (
        children: [Child], complete: Bool, hasFile: Bool
    ) {
        var failure: Error?
        guard
            let iterator = FileManager.default.enumerator(
                at: dir, includingPropertiesForKeys: Array(keys),
                options: [.skipsSubdirectoryDescendants, .skipsPackageDescendants],
                errorHandler: { _, error in
                    failure = error
                    return false
                })
        else { throw CocoaError(.fileReadUnknown) }
        var children = [Child]()
        var complete = true
        var hasFile = false
        var threshold = 2 * rowLimit
        var more = true
        while more {
            try autoreleasepool {
                for _ in 0..<128 {
                    if cancelled() { throw CancellationError() }
                    guard let item = iterator.nextObject() as? URL else {
                        more = false
                        break
                    }
                    guard let child = try? candidate(item, includeTXT: includeTXT) else { continue }
                    if !child.folder && (hidden || !child.hidden) {
                        hasFile = true
                        if probe { return }
                    }
                    children.append(child)
                }
            }
            // A collapsed branch only needs one visible document as evidence.
            if probe && hasFile { return ([], false, true) }
            // A huge flat directory needs only its first N sorted candidates and
            // one overflow sentinel. Search must still descend into every folder.
            if children.count >= threshold {
                complete = false
                try children.removeAll { child in
                    if cancelled() { throw CancellationError() }
                    if !hidden && child.hidden { return true }
                    return !child.folder && !filter.isEmpty
                        && child.name.range(of: filter, options: exact ? [] : .caseInsensitive, locale: .current) == nil
                }
                try sort(&children, cancelled: cancelled)
                if filter.isEmpty {
                    // Empty folders don't consume the visible row budget.
                    let keep = children.prefix(while: { $0.folder }).count + rowLimit + 1
                    if children.count > keep { children.removeLast(children.count - keep) }
                } else {
                    // The enumeration order is arbitrary. Keep the highest
                    // ranked files seen so far plus one overflow sentinel.
                    var tiers = Array(repeating: [Child](), count: Rank.allCases.count)
                    let folders = children.prefix(while: { $0.folder }).count
                    for child in children.dropFirst(folders) {
                        if cancelled() { throw CancellationError() }
                        guard
                            let range = child.name.range(of: filter, options: exact ? [] : .caseInsensitive, locale: .current)
                        else { continue }
                        let priority = rank(child.name, range, folder: false, root: true)
                        tiers[priority.rawValue].append(child)
                    }
                    children.removeLast(children.count - folders)
                    var remaining = rowLimit + 1
                    for tier in tiers where remaining > 0 {
                        children.append(contentsOf: tier.prefix(remaining))
                        remaining -= min(remaining, tier.count)
                    }
                }
                threshold = children.count + rowLimit
            }
        }
        if let failure { throw failure }
        try sort(&children, cancelled: cancelled)
        return (children, complete, hasFile)
    }

    // A workspace may contain thousands of READMEs. Each row already owns
    // its parent directory. Resolve aliases on the two inputs, never per row.
    public static func index(of url: URL, in rows: [Entry], root: URL) -> Int? {
        let name = url.lastPathComponent
        guard let first = rows.firstIndex(where: { $0.name == name }) else { return nil }
        if rows[first].url == url { return first }
        var parent = url.deletingLastPathComponent().standardized
        // A security-scoped bookmark may turn /var into /private/var or
        // vice versa. Rebase the normalized target onto the scanned root.
        if !parent.absoluteString.hasPrefix(root.absoluteString) {
            let base = root.standardizedFileURL.pathComponents
            let path = url.standardizedFileURL.deletingLastPathComponent().pathComponents
            guard path.starts(with: base) else { return nil }
            parent = root
            for part in path.dropFirst(base.count) {
                parent.appendPathComponent(part, isDirectory: true)
            }
        }
        return rows[first...].firstIndex {
            guard $0.name == name, $0.directory == parent else { return false }
            let candidate = $0.url
            return candidate == url || candidate.standardizedFileURL == url.standardizedFileURL
        }
    }

    public static func snapshot(
        _ url: URL, expanded: Set<URL>, hidden: Bool, filter: String, exact: Bool = false,
        includeTXT: Bool = false, index: Index = Index(), willMonitor: (URL) -> Void = { _ in }, cancelled: () -> Bool
    ) throws -> Result {
        var result = Result()
        result.index.includeTXT = includeTXT
        // Bound the result set, not the rank of a later filename. A better
        // match evicts the last entry of the worst tier, preserving ties.
        var tiers = Array(repeating: [Entry](), count: Rank.allCases.count)
        var matched = 0
        func offer(_ entry: Entry, _ range: Range<String.Index>) {
            let priority = rank(entry.name, range, folder: entry.folder, root: entry.level == 0).rawValue
            if matched == rowLimit {
                result.truncated = true
                guard let worst = tiers.lastIndex(where: { !$0.isEmpty }), worst > priority else { return }
                tiers[worst].removeLast()
            } else {
                matched += 1
            }
            tiers[priority].append(entry)
        }
        func visit(_ dir: URL, _ depth: Int, probe: Bool) throws -> Bool {
            if cancelled() { throw CancellationError() }
            guard depth < 64 else {
                result.incomplete = true
                return false
            }
            if result.directories.count < watchLimit {
                willMonitor(dir)
                result.directories.append(dir)
            } else {
                result.limitedMonitoring = true
            }
            let before = Stamp(dir)
            let children: [Child]
            let complete: Bool
            var hasFile: Bool
            if index.includeTXT == includeTXT, let listing = index.listings[dir], listing.stamp == before {
                children = listing.children
                complete = true
                hasFile = children.contains { !$0.folder && (hidden || !$0.hidden) }
            } else {
                (children, complete, hasFile) = try listing(
                    dir, hidden: hidden, includeTXT: includeTXT, filter: filter, exact: exact, probe: probe, cancelled: cancelled)
            }
            if complete, let before, before == Stamp(dir) { result.index.store(children, in: dir, at: before) }
            if probe && hasFile { return true }
            for child in children {
                if cancelled() { throw CancellationError() }
                if !hidden && child.hidden { continue }
                let entry = Entry(directory: dir, name: child.name, folder: child.folder, level: depth)
                let match = filter.isEmpty ? nil : child.name.range(of: filter, options: exact ? [] : .caseInsensitive, locale: .current)
                if !child.folder {
                    if let match { offer(entry, match) }
                    else if filter.isEmpty {
                        guard result.rows.count < rowLimit else { result.truncated = true; return true }
                        result.rows.append(entry)
                    }
                    continue
                }

                let path = entry.url
                let browse = filter.isEmpty && !probe
                let full = result.rows.count == rowLimit
                // Reserve the parent before the descendants. Roll it back when
                // the entire branch contains no readable Markdown candidates.
                if browse && !full { result.rows.append(entry) }
                let found: Bool
                do {
                    found = try visit(path, depth + 1, probe: probe || (browse && (full || !expanded.contains(path))))
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    result.incomplete = true
                    found = false
                }
                if !found {
                    if browse && !full { result.rows.removeLast() }
                    continue
                }
                if probe { return true }
                hasFile = true
                if let match { offer(entry, match) }
                if browse && (full || result.truncated) { result.truncated = true; return true }
            }
            return hasFile
        }
        _ = try visit(url, 0, probe: false)
        for tier in tiers where !tier.isEmpty {
            if cancelled() { throw CancellationError() }
            if result.rows.isEmpty { result.rows = tier } else { result.rows.append(contentsOf: tier) }
        }
        return result
    }
    public static func scan(
        _ url: URL, expanded: Set<URL>, hidden: Bool, filter: String, cancelled: () -> Bool
    ) throws -> [Entry] {
        if cancelled() { return [] }
        return try snapshot(url, expanded: expanded, hidden: hidden, filter: filter, cancelled: cancelled).rows
    }
}
