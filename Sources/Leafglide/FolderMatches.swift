import ReaderCore
import SwiftUI

/// Publish ranked names first, then fill in snippets without moving the selection.
final class FolderMatches: ObservableObject {
    struct Group {
        let url: URL
        let folder: Bool
        let nameMatch: Bool
        var body: FolderTextSearch.Group?
        var hits: [FolderTextSearch.Hit] { body?.hits ?? [] }
    }
    struct Row: Equatable {
        let group: Int
        let hit: Int?
    }
    struct Destination {
        let tab: UUID
        let digest: Data
        let preserve: Bool
        let range: NSRange
        let query: String
        let exact: Bool
    }
    private static let queue = WorkLane(limit: 1, qos: .utility)
    private var job: BlockOperation?
    private var delayed: WorkLane.Delayed?
    private var names = [String: Int]()
    private(set) var documentTabs = [URL: UUID]()
    private(set) var parents = [URL: String]()
    private var moves = [NavigationMovement]()
    private(set) var groups = [Group]()
    private(set) var rows = [Row]()
    private(set) var collapsed = Set<Int>()
    private(set) var count = 0
    private(set) var skipped = 0
    private(set) var truncated = false
    private(set) var stopped = false
    private(set) var query = ""
    private(set) var exact = false
    private(set) var preserve = false
    private(set) var generation = UUID()
    @Published private(set) var version: UInt = 0
    @Published var cursor: Int?
    var loading: Bool { job != nil }
    var pending: Destination?
    var submit: (() -> Void)?
    deinit { job?.cancel() }

    func stop() {
        job?.cancel()
        job = nil
        submit = nil
        moves = []
        stopped = true
        version &+= 1
    }
    func reset() {
        stop()
        stopped = false
        query = ""
        exact = false
        generation = UUID()
        names = [:]
        documentTabs = [:]
        parents = [:]
        groups = []
        rows = []
        collapsed = []
        count = 0
        skipped = 0
        truncated = false
        cursor = nil
        pending = nil
    }
    func search(in desk: Desk, text: String, matchCase: Bool) {
        reset()
        query = text
        exact = matchCase
        guard !text.isEmpty else { return }
        let op = BlockOperation()
        job = op
        let library = Library.shared
        preserve = library.options.preserve
        let language = library.language
        let scope: FolderTextSearch.Scope
        // Snapshot only tab identities and immutable inputs. Do not activate dormant tabs.
        var documents = [FolderTextSearch.OpenDocument]()
        var seen = Set<String>()
        for owner in desk.searchWindows {
            let active = owner.tabs.contains(where: { $0 === owner.active }) ? [owner.active] : []
            for tab in active + owner.tabs {
                guard let ref = tab.place?.ref, seen.insert(Paths.displayPath(ref.url)).inserted else { continue }
                documentTabs[ref.url] = tab.id
                let current = tab === owner.active && owner.parsedBreaks == preserve ? owner.doc : nil
                documents.append(.init(ref, snapshot: current))
            }
        }
        if let root = desk.folder.ref?.url {
            scope = .folder(root, hidden: library.options.hidden, includeTXT: library.options.includeTXT, opened: documents)
        } else {
            scope = .documents(documents)
        }
        op.addExecutionBlock { [weak self, weak op, lease = desk.folder.lease, preserve, documents, seen] in
            guard let op, !op.isCancelled else { return }
            defer { withExtendedLifetime(lease) {} }
            do {
                let urls = documents.map { $0.reference.url }
                let parents = Paths.tabParents(urls)
                let names = try Tree.matchingNames(urls, query: text, exact: matchCase, cancelled: { op.isCancelled })
                var entries = names.prefix(Tree.rowLimit).map { Group(url: $0, folder: false, nameMatch: true) }
                var partial = false
                if case .folder(let root, let hidden, let includeTXT, _) = scope {
                    let result = try Tree.snapshot(root, expanded: [], hidden: hidden, filter: text,
                                                   exact: matchCase, includeTXT: includeTXT, cancelled: { op.isCancelled })
                    for row in result.rows where entries.count < Tree.rowLimit && !seen.contains(Paths.displayPath(row.url)) {
                        entries.append(Group(url: row.url, folder: row.folder, nameMatch: true))
                    }
                    partial = result.incomplete
                }
                let ranked = entries, incomplete = partial
                var lookup = [String: Int]()
                for (i, group) in ranked.enumerated() where !group.folder { lookup[group.url.path] = i }
                DispatchQueue.main.async { [weak self, lookup] in
                    guard let self, self.job === op else { return }
                    self.names = lookup
                    self.groups = ranked
                    self.count = ranked.count
                    self.parents = parents
                    self.skipped = incomplete ? 1 : 0
                    self.truncated = ranked.count == Tree.rowLimit
                    self.publish()
                }
                let remaining = Tree.rowLimit - ranked.count
                try FolderTextSearch.scan(
                    scope, query: text, exact: matchCase, preserve: preserve, language: language,
                    limit: remaining, cancelled: { op.isCancelled }
                ) { batch in
                    DispatchQueue.main.async { [weak self] in
                        guard let self, self.job === op else { return }
                        self.skipped += batch.skipped
                        self.truncated = self.truncated || batch.truncated
                        for group in batch.groups {
                            if let index = self.names[group.url.path] {
                                self.groups[index].body = group
                            } else {
                                self.groups.append(Group(url: group.url, folder: false, nameMatch: false, body: group))
                            }
                            self.count += group.hits.count
                        }
                        self.publish()
                    }
                }
            } catch {
                guard !op.isCancelled else { return }
                DispatchQueue.main.async { [weak self] in
                    if self?.job === op { self?.skipped += 1 }
                }
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.job === op else { return }
                self.job = nil
                self.submit = nil
                self.moves = []
                self.version &+= 1
            }
        }
        delayed = Self.queue.schedule(op, after: 0.14)
    }

    func submitNow() { delayed?.submitNow() }

    private func selectable(_ row: Row) -> Bool {
        row.hit != nil || groups[row.group].nameMatch || collapsed.contains(row.group)
    }
    private func publish() {
        let selected = cursor.map { rows[$0] }
        rows.removeAll(keepingCapacity: true)
        for (index, group) in groups.enumerated() {
            rows.append(Row(group: index, hit: nil))
            if !collapsed.contains(index) {
                for hit in group.hits.indices { rows.append(Row(group: index, hit: hit)) }
            }
        }
        version &+= 1
        cursor = selected.flatMap { rows.firstIndex(of: $0) } ?? rows.firstIndex(where: selectable)
        guard cursor != nil else { return }
        for move in moves { navigate(move) }
        moves = []
        let action = submit
        submit = nil
        action?()
    }
    func toggle(_ group: Int) {
        submit = nil
        if !collapsed.insert(group).inserted { collapsed.remove(group) }
        publish()
        cursor = rows.firstIndex(of: Row(group: group, hit: nil))
    }
    func navigate(_ movement: NavigationMovement) {
        guard let cursor else {
            if loading { moves.append(movement) }
            return
        }
        let target = movement.apply(to: cursor, count: rows.count)
        let delta = target < cursor ? -1 : 1
        var i = target
        while rows.indices.contains(i) {
            if selectable(rows[i]) { self.cursor = i; return }
            i += delta
        }
        if i < 0 { self.cursor = rows.firstIndex(where: selectable) }
    }
}

extension App {
    func refreshDocumentSearches() {
        for desk in desks where desk.globalSearchVisible {
            if !desk.canSearchGlobally { desk.jump?.dismiss() }
            else if desk.jump?.query.isEmpty == false { desk.jump?.refreshGlobalSearch() }
        }
    }
}

extension Desk {
    fileprivate var searchWindows: [Desk] { [self] + app.desks.filter { $0 !== self } }
    var canSearchGlobally: Bool {
        folder.ref != nil || searchWindows.contains { $0.tabs.contains { $0.url != nil } }
    }

    func submitFolderMatch() {
        let matches = folder.matches
        if let row = matches.cursor {
            openFolderMatch(row, generation: matches.generation)
        } else if matches.loading {
            matches.submit = { [weak self] in self?.submitFolderMatch() }
            matches.submitNow()
        }
    }

    func openFolderMatch(_ index: Int, generation: UUID, disclosure: Bool = false) {
        let matches = folder.matches
        guard globalSearchVisible, generation == matches.generation, matches.rows.indices.contains(index) else { return }
        let row = matches.rows[index]
        let group = matches.groups[row.group]
        if row.hit == nil && (!group.nameMatch || disclosure) && !group.hits.isEmpty {
            matches.toggle(row.group)
            return
        }
        let query = matches.query, exact = matches.exact, preserve = matches.preserve
        let target: Desk
        if let root = folder.ref?.url, matches.documentTabs[group.url] == nil {
            let url = URL(fileURLWithPath: group.url.path, isDirectory: group.folder)
            guard url.resolvingSymlinksInPath().pathComponents.starts(with: root.resolvingSymlinksInPath().pathComponents),
                let flags = try? url.resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey]),
                (group.folder ? flags.isDirectory : flags.isRegularFile) == true, flags.isSymbolicLink != true else {
                notify(L("文件已更改，正在重新搜索", "File changed. Searching again."))
                jump?.refreshGlobalSearch()
                return
            }
            jump?.dismiss(restore: false)
            if group.folder { showFolder() } else { open(Reference(url)) }
            folder.revealSearchResult(url, folder: group.folder)
            target = self
        } else {
            // Never re-open a closed document or redirect a hit to a replacement tab.
            guard let id = matches.documentTabs[group.url],
                let owner = searchWindows.first(where: { $0.tabs.contains { $0.id == id } }),
                let tab = owner.tabs.first(where: { $0.id == id && $0.url == group.url }) else {
                jump?.refreshGlobalSearch()
                return
            }
            jump?.dismiss(restore: owner !== self)
            if owner !== self {
                owner.window?.makeKeyAndOrderFront(nil)
                owner.jump?.dismiss(restore: false)
            }
            owner.activate(tab, force: owner.startup)
            target = owner
        }
        guard let hit = row.hit, let body = group.body else { return }
        // Loading another tab may finish after the overlay and all its rows are gone.
        target.folder.matches.pending = .init(tab: target.active.id, digest: body.digest, preserve: preserve,
                                              range: body.hits[hit].range, query: query, exact: exact)
        target.revealFolderMatch()
    }

    func revealFolderMatch() {
        let matches = folder.matches
        guard let doc, let pending = matches.pending else { return }
        matches.pending = nil
        guard pending.tab == active.id else { return }
        let range = pending.range
        guard doc.source.digest == pending.digest, parsedBreaks == pending.preserve,
            NSMaxRange(range) <= doc.body.length else {
            notify(L("文件已更改，正在重新搜索", "File changed. Searching again."))
            if jump == nil {
                openGlobalSearch()
                jump?.update(pending.query, exact: pending.exact)
            }
            return
        }
        let offset = source ? doc.sourcePosition(range.location) : range.location
        if !alreadyAt(offset) { record() }
        if source {
            reader.jumpToSourceLine(at: offset)
        } else {
            reader.jump(to: offset)
        }
        if jump == nil { reader.takeFocus() }
    }
}
