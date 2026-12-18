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

    private static func sort(_ children: inout [Child], cancelled: () -> Bool) throws {
        var comparisons = 0
        try children.sort { a, b in
            comparisons += 1
            if comparisons.isMultiple(of: 128), cancelled() { throw CancellationError() }
            if a.folder != b.folder { return a.folder }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
    }
    private static func listing(_ dir: URL, hidden: Bool, filter: String, cancelled: () -> Bool) throws -> (
        children: [Child], complete: Bool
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
                    let name = item.lastPathComponent
                    guard !skip.contains(name), let flags = try? item.resourceValues(forKeys: keys),
                        flags.isSymbolicLink != true
                    else { continue }
                    let folder = flags.isDirectory == true
                    if folder {
                        if flags.isPackage == true { continue }
                    } else if flags.isRegularFile != true
                        || !Paths.extensions.contains(item.pathExtension.lowercased())
                    {
                        continue
                    }
                    children.append(
                        Child(name: name, folder: folder, hidden: name.hasPrefix(".") || flags.isHidden == true))
                }
            }
            // A huge flat directory needs only its first N sorted candidates and
            // one overflow sentinel. Search must still descend into every folder.
            if children.count >= threshold {
                complete = false
                try children.removeAll { child in
                    if cancelled() { throw CancellationError() }
                    if !hidden && child.hidden { return true }
                    return !child.folder && !filter.isEmpty
                        && !child.name.localizedCaseInsensitiveContains(filter)
                }
                try sort(&children, cancelled: cancelled)
                if filter.isEmpty {
                    if children.count > rowLimit + 1 { children.removeLast(children.count - rowLimit - 1) }
                } else {
                    // The enumeration order is arbitrary. Keep the highest
                    // ranked files seen so far plus one overflow sentinel.
                    var tiers = Array(repeating: [Child](), count: Rank.allCases.count)
                    let folders = children.prefix(while: { $0.folder }).count
                    for child in children.dropFirst(folders) {
                        if cancelled() { throw CancellationError() }
                        guard
                            let range = child.name.range(of: filter, options: .caseInsensitive, locale: .current)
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
        return (children, complete)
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
        _ url: URL, expanded: Set<URL>, hidden: Bool, filter: String,
        index: Index = Index(), willMonitor: (URL) -> Void = { _ in }, cancelled: () -> Bool
    ) throws -> Result {
        var result = Result()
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
        func visit(_ dir: URL, _ depth: Int) throws {
            if cancelled() { throw CancellationError() }
            guard depth < 64 else {
                result.incomplete = true
                return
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
            if let listing = index.listings[dir], listing.stamp == before {
                children = listing.children
                complete = true
            } else {
                (children, complete) = try listing(dir, hidden: hidden, filter: filter, cancelled: cancelled)
            }
            if complete, let before, before == Stamp(dir) { result.index.store(children, in: dir, at: before) }
            for child in children {
                if cancelled() { throw CancellationError() }
                if !hidden && child.hidden { continue }
                let match =
                    filter.isEmpty
                    ? nil : child.name.range(of: filter, options: .caseInsensitive, locale: .current)
                if !filter.isEmpty && match == nil && !child.folder { continue }
                let entry = Entry(directory: dir, name: child.name, folder: child.folder, level: depth)
                if let match {
                    offer(entry, match)
                } else if filter.isEmpty {
                    guard result.rows.count < rowLimit else {
                        result.truncated = true
                        return
                    }
                    result.rows.append(entry)
                }
                guard child.folder else { continue }
                let path = entry.url
                if !filter.isEmpty || expanded.contains(path) {
                    do { try visit(path, depth + 1) } catch is CancellationError {
                        throw CancellationError()
                    } catch { result.incomplete = true }
                    if filter.isEmpty && result.truncated { return }
                }
            }
        }
        try visit(url, 0)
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
