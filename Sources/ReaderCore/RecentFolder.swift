import Foundation

package struct Place: Codable {
    package var ref: Reference
    package var anchor: Anchor?
    package var folds: Set<Int>
    package var source: Bool
    package var percent: Int?
    // A folder tab can remain in the window after replacing its file tree.
    // Switching back to that tab isn't a new standalone open.
    package var inFolder: Bool?

    package init(ref: Reference, anchor: Anchor? = nil, folds: Set<Int> = [], source: Bool = false, percent: Int? = nil) {
        self.ref = ref
        self.anchor = anchor
        self.folds = folds
        self.source = source
        self.percent = percent
    }
}

/// The visit list survives closing a tab. Only the separate, ordered snapshot
/// participates in restoration. Never read dormant documents to build either.
package struct RecentFolder: Codable, Identifiable {
    package private(set) var root: Reference
    package private(set) var visits = [Reference]()
    package private(set) var tabs = [Place]()
    package private(set) var selected: Int?
    package var id: String { Paths.displayPath(root.url) }

    package init(_ root: Reference) { self.root = root }

    package static func contains(_ file: URL, in root: URL) -> Bool {
        guard file.isFileURL, root.isFileURL else { return false }
        let path = Paths.displayPath(file), folder = Paths.displayPath(root)
        return path != folder && path.hasPrefix(folder == "/" ? "/" : folder + "/")
    }

    package mutating func note(_ refs: [Reference]) {
        var seen = Set<String>()
        var ordered = [Reference]()
        for var entry in refs.suffix(30).reversed() + visits {
            guard Self.contains(entry.url, in: root.url),
                seen.insert(Paths.displayPath(entry.url)).inserted else { continue }
            entry.bookmark = nil // Closed files are reached through the folder's grant.
            ordered.append(entry)
            if ordered.count == 30 { break }
        }
        visits = ordered
    }

    package mutating func snapshot(_ places: [Place], active: Int?) {
        var next = [Place]()
        var index: Int?
        for (i, var place) in places.enumerated() where Self.contains(place.ref.url, in: root.url) {
            if i == active { index = next.count }
            place.inFolder = true
            next.append(place)
        }
        tabs = next
        // An unrelated document or a blank start page may have focus.
        if index == nil, !tabs.isEmpty {
            let paths = tabs.map { Paths.displayPath($0.ref.url) }
            index = visits.lazy.compactMap { paths.firstIndex(of: Paths.displayPath($0.url)) }.first ?? 0
        }
        selected = index
    }

    package mutating func move(_ old: URL, to ref: Reference) {
        let path = Paths.displayPath(old)
        let inside = Self.contains(ref.url, in: root.url)
        if let i = visits.firstIndex(where: { Paths.displayPath($0.url) == path }) {
            if inside {
                visits[i].url = ref.url
                note([])
            } else {
                visits.remove(at: i)
            }
        }
        for i in tabs.indices.reversed() where Paths.displayPath(tabs[i].ref.url) == path {
            if inside { tabs[i].ref = ref }
            else {
                tabs.remove(at: i)
                if let index = selected {
                    selected = tabs.isEmpty ? nil : min(index > i ? index - 1 : index, tabs.count - 1)
                }
            }
        }
    }

    // A security-scoped bookmark can follow a directory rename. Rebase by
    // components so literal '#', '%' and nested names survive the move.
    package mutating func renew(_ reference: Reference) {
        let previous = root.url
        root = reference
        guard Paths.displayPath(previous) != id else { return }
        func rebase(_ url: URL) -> URL? {
            guard Self.contains(url, in: previous) else { return nil }
            let components = (Paths.displayPath(url) as NSString).pathComponents
            let depth = (Paths.displayPath(previous) as NSString).pathComponents.count
            return components.dropFirst(depth).reduce(reference.url) { $0.appendingPathComponent($1, isDirectory: false) }
        }
        for i in visits.indices {
            if let url = rebase(visits[i].url) { visits[i].url = url }
        }
        for i in tabs.indices {
            if let url = rebase(tabs[i].ref.url) {
                tabs[i].ref.url = url
                tabs[i].ref.bookmark = nil
            }
        }
    }
}
