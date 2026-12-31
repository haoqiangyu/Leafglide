import ReaderCore
import ReaderMarks
import ReaderPreview
import ReaderRendering
import SwiftUI

struct LocatedMark: Identifiable {
    let value: ReadingMark
    var resolution: MarkResolution
    var relocatedPage: Int?
    var recovering = false
    var page: Int? { relocatedPage ?? value.point.page }
    var id: UUID { value.id }
    static func precedes(_ a: Self, _ b: Self) -> Bool {
        (a.page ?? 0, a.location, a.value.updated) < (b.page ?? 0, b.location, b.value.updated)
    }
    var location: Int { resolution.range?.location ?? value.point.offset }
}

final class MarkController: NSObject, ObservableObject {
    weak var desk: Desk?
    @Published var local: [LocatedMark] = []
    @Published var results: [ReadingMark] = []
    @Published var query = "" { didSet { if query != oldValue { search() } } }
    @Published var across = false { didSet { if across != oldValue { search() } } }
    @Published var hidden = false { didSet { apply() } }
    @Published var repair: ReadingMark?
    @Published var selected: UUID?
    @Published var searching = false
    @Published var loading = false
    @Published var searchLimit = 100
    @Published var drafts: [UUID: NoteDraft] = [:]
    var popover: NSPopover?
    weak var notePreview: NSView?
    private var pending: ReadingMark?
    private var searchJob: BlockOperation?
    private var resolveJob: BlockOperation?
    private var recoveryJob: BlockOperation?
    private var recoveryVisit: UUID?
    private let idle = MarkRecoveryIdle()
    private static let recoveryLane = WorkLane(limit: 1, qos: .background)
    private var revision: UUID?
    private var requested = false
    private var waiting = [(revision: UUID, source: Bool, run: () -> Void)]()
    private var mode = false
    private static let workers: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 2
        queue.qualityOfService = .userInitiated
        return queue
    }()

    init(_ desk: Desk) { self.desk = desk }
    deinit { resolveJob?.cancel(); searchJob?.cancel(); recoveryJob?.cancel() }

    var selection: MarkHit? {
        if let stream = desk?.stream { return stream.viewer?.selectedMark }
        return desk?.reader.noteHit
    }
    func changedDocument() {
        if requested { return }
        requested = true
        DispatchQueue.main.async { [weak self] in
            guard let self, let desk = self.desk else { return }
            self.requested = false
            guard self.revision != (desk.doc?.revision ?? desk.stream?.id) || self.mode != desk.source else {
                self.resumeActions()
                self.followPending()
                return
            }
            self.dismissCard()
            self.repair = nil
            self.selected = nil
            self.mode = desk.source
            self.revision = desk.doc?.revision ?? desk.stream?.id
            self.waiting.removeAll { $0.revision != self.revision || $0.source != self.mode }
            if let pending = self.pending, desk.active.url?.path != pending.path { self.pending = nil }
            self.local = []
            self.apply()
            self.reload()
        }
    }

    func reload() {
        resolveJob?.cancel()
        recoveryJob?.cancel()
        recoveryJob = nil
        recoveryVisit = nil
        dismissCard()
        guard let desk else { return }
        if desk.marksVisible { search() }
        guard let path = desk.displayedURL?.path else { loading = false; return }
        let store = desk.library.markStore
        let snapshot = desk.doc
        let changes = desk.lastChanges
        let stream = desk.stream?.input
        let pageCount = PreviewSlice.sliceCount(bytes: desk.stream?.page.totalBytes ?? 0)
        let source = desk.source
        let token = snapshot?.revision ?? desk.stream?.id
        let job = BlockOperation()
        loading = true
        resolveJob = job
        job.addExecutionBlock { [weak self, weak job, lease = desk.active.lease] in
            guard let job, !job.isCancelled else { return }
            defer { withExtendedLifetime(lease) {} }
            let result = Result { () throws -> [LocatedMark] in
                var all = try store.list(path: path, cancelled: { job.isCancelled })
                if all.isEmpty, let snapshot, !job.isCancelled, try store.reconnect(snapshot) {
                    all = try store.list(path: path, cancelled: { job.isCancelled })
                    DispatchQueue.main.async { [weak self] in
                        if let self, self.across && self.desk?.marksVisible == true { self.search() }
                    }
                }
                let points = all.map(\.point)
                let rows: [LocatedMark]
                if let snapshot {
                    let hits = MarkResolver.resolve(points, in: snapshot, displayingSource: source,
                                                    changes: changes, cancelled: { job.isCancelled })
                    rows = zip(all, hits).map { LocatedMark(value: $0.0, resolution: $0.1) }
                } else if let stream {
                    let changed = points.contains { $0.page != nil && $0.source == stream.raw && $0.stamp != stream.markRevision }
                    let cached = changed ? (try? store.streamLocations(path: path, revision: stream.markRevision)) ?? [:] : [:]
                    let uncached = all.filter { cached[$0.id] == nil }
                    let hits = StreamMarkResolver.resolve(uncached.map(\.point), source: stream.raw, revision: stream.markRevision,
                                                          pageCount: pageCount, cancelled: { job.isCancelled }) { page in
                        let slice = try PreviewSlice.read(stream.url, index: page, matching: stream.stamp,
                                                          cancelled: { job.isCancelled })
                        return try stream.text(slice, op: job) as NSString
                    }
                    guard !job.isCancelled, hits.count == uncached.count else { throw CancellationError() }
                    rows = zip(uncached, hits).map { mark, hit in
                        let p = mark.point
                        return LocatedMark(value: mark, resolution: hit.resolution, relocatedPage: hit.page,
                                           recovering: p.page != nil && p.source == stream.raw &&
                                               p.stamp != stream.markRevision && hit.resolution == .missing)
                    } + all.compactMap { mark in
                        guard let hit = cached[mark.id] else { return nil }
                        return LocatedMark(value: mark, resolution: hit.resolution, relocatedPage: hit.page)
                    }
                } else { return [] }
                if job.isCancelled { throw CancellationError() }
                return rows.sorted(by: LocatedMark.precedes)
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, let desk = self.desk, self.resolveJob === job, !job.isCancelled,
                      token == (desk.doc?.revision ?? desk.stream?.id), desk.source == source else { return }
                self.loading = false
                self.resolveJob = nil
                switch result {
                case .success(let rows):
                    self.local = rows
                    self.apply()
                    if let stream = desk.stream { self.recoverMovedMarks(in: stream) }
                    self.resumeActions()
                    self.followPending()
                case .failure:
                    self.waiting.removeAll()
                    self.failed()
                }
            }
        }
        Self.workers.addOperation(job)
    }

    func streamDidMove() {
        if recoveryJob != nil {
            recoveryVisit = nil
            idle.moved()
        }
    }

    private func recoverMovedMarks(in document: StreamDocument) {
        let targets = local.filter(\.recovering).map(\.value)
        guard !targets.isEmpty, let desk else { return }
        let input = document.input, token = document.id
        let store = desk.library.markStore
        let job = BlockOperation()
        recoveryJob = job
        // The built-in outline walk and foreground navigation have priority.
        if let outline = document.indexJob { job.addDependency(outline) }
        idle.moved()
        job.addExecutionBlock { [weak job, weak self, idle, lease = desk.active.lease] in
            guard let job, !job.isCancelled else { return }
            defer { withExtendedLifetime(lease) {} }
            let results: [StreamLocation]?
            do {
                try idle.wait(job)
                results = try StreamMarkResolver.recover(targets.map(\.point), url: input.url, stamp: input.stamp,
                                                         cancelled: { job.isCancelled }, beforeSlice: { try idle.wait(job) }) {
                    try input.text($0, op: job) as NSString
                }
            } catch { results = nil }
            guard !job.isCancelled else { return }
            let updates = Array(zip(targets, results ?? []))
            if results != nil {
                try? store.cacheLocations(updates, revision: input.markRevision, cancelled: { job.isCancelled })
            }
            let byID = Dictionary(uniqueKeysWithValues: updates.map { ($0.0.id, ($0.0.point, $0.1)) })
            DispatchQueue.main.async { [weak self] in
                guard let self, self.recoveryJob === job, !job.isCancelled, self.desk?.stream?.id == token else { return }
                self.recoveryJob = nil
                var rows = self.local
                for i in rows.indices where rows[i].recovering {
                    rows[i].recovering = false
                    guard let (point, hit) = byID[rows[i].id], rows[i].value.point == point else { continue }
                    rows[i].resolution = hit.resolution
                    rows[i].relocatedPage = hit.page
                }
                self.local = rows.sorted(by: LocatedMark.precedes)
                self.apply()
                if let id = self.recoveryVisit, let row = rows.first(where: { $0.id == id }) {
                    self.recoveryVisit = nil
                    self.visit(row.value)
                }
            }
        }
        _ = Self.recoveryLane.schedule(job, after: 0.35)
    }

    func apply() {
        guard let desk, revision == (desk.doc?.revision ?? desk.stream?.id), mode == desk.source else { return }
        var pages = [Int: [MarkInk]]()
        for row in local {
            if let range = row.resolution.range {
                pages[row.page ?? -1, default: []].append(MarkInk(row.id, range, note: row.value.note != nil))
            }
        }
        if let stream = desk.stream { stream.viewer?.setMarks(pages, hidden: hidden) }
        else { desk.reader.setMarks(pages[-1] ?? [], hidden: hidden) }
    }

    func search(more: Bool = false) {
        searchJob?.cancel()
        if !more { searchLimit = 100 }
        guard let desk, across || desk.displayedURL == nil else { searching = false; results = []; return }
        let term = query, limit = searchLimit
        let job = BlockOperation()
        let store = desk.library.markStore
        searchJob = job
        searching = true
        job.addExecutionBlock { [weak job, weak self] in
            guard let job, !job.isCancelled else { return }
            let found = try? store.list(query: term, limit: limit + 1, cancelled: { job.isCancelled })
            DispatchQueue.main.async { [weak self] in
                guard let self, self.searchJob === job, !job.isCancelled else { return }
                self.searching = false
                self.results = found ?? []
                if found == nil { self.failed() }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + (term.isEmpty ? 0 : 0.14)) { [weak job] in
            if let job, !job.isCancelled { Self.workers.addOperation(job) }
        }
    }

    func moved(_ old: URL, to url: URL) {
        if pending?.path == old.path { pending?.path = url.path }
        for draft in drafts.values where draft.mark.path == old.path {
            draft.mark.path = url.path
            draft.previous?.path = url.path
        }
        if desk?.marksVisible == true { search() }
    }

    func handle(_ action: MarkAction, in view: NSView, at rect: NSRect) {
        switch action {
        case .bookmark(let hit): bookmark(hit)
        case .annotate(let hit): annotate(hit, view: view, rect: rect)
        case .invalidSelection: invalid()
        case .open(let ids), .preview(let ids):
            let wanted = Set(ids)
            let rows = local.filter { wanted.contains($0.id) }
            if rows.count == 1, let row = rows.first, row.value.note == nil {
                _ = replace(row.value, with: nil)
            } else if case .preview = action, let rail = view as? MarkRail {
                preview(rows.map(\.value), in: rail, at: rect)
            } else if !rows.isEmpty {
                present(rows.map(\.value), view: view, rect: rect)
            }
        }
    }

    private func make(_ hit: MarkHit, note: Bool) -> ReadingMark? {
        guard let desk, let url = desk.displayedURL else { return nil }
        var r = hit.range
        if !note {
            guard let range = hit.bookmarkExcerpt else { return nil }
            r = range
        }
        let point: MarkPoint?
        var title = ""
        var preview: String?
        if let doc = desk.doc, hit.page == nil {
            guard hit.revision == nil || (hit.revision == doc.revision && hit.source == desk.source) else { return nil }
            let pos = desk.source ? doc.position(sourceOffset: r.location) : r.location
            guard !doc.blocks.isEmpty else { return nil }
            let block = doc.block(at: pos)
            point = MarkPoint(document: doc, range: r, source: desk.source)
            title = doc.heading(at: block)?.title ?? ""
            if !note, case .heading = doc.blocks[block].kind, block + 1 < doc.blocks.count {
                let next = doc.blocks[block + 1].range
                if let sample = MarkHit.excerpt(doc.body, at: next.location, end: NSMaxRange(next)) {
                    preview = doc.body.substring(with: sample)
                }
            }
        } else if let stream = desk.stream, let page = hit.page {
            point = MarkPoint(text: hit.text, range: r, source: stream.input.raw, page: page,
                              byte: hit.byte, stamp: stream.input.markRevision)
            if let byte = hit.byte, let first = desk.headings.first, first.block <= byte {
                title = desk.headings[desk.headings.floorIndex(byte) { $0.block }].title
            }
        } else { return nil }
        guard let point else { return nil }
        if title.isEmpty { title = String(point.quote.prefix(42)) }
        var mark = ReadingMark(path: url.path, point: point, title: String(title.prefix(160)))
        mark.preview = preview
        return mark
    }

    // Commands issued during an initial load must see the persisted state.
    // Retain the requested position, and drop the command on a tab or mode switch.
    private func waitForMarks(_ run: @escaping () -> Void) -> Bool {
        guard let desk, let token = desk.doc?.revision ?? desk.stream?.id, loading || requested else { return false }
        waiting.append((token, desk.source, run))
        return true
    }

    private func resumeActions() {
        guard !loading, !requested else { return }
        let actions = waiting
        waiting.removeAll()
        for item in actions where item.revision == revision && item.source == mode { item.run() }
    }

    func bookmark(_ target: MarkHit? = nil) {
        guard let desk, let hit = target ?? desk.stream?.viewer?.streamBookmark ?? desk.reader.bookmarkHit(),
              let mark = make(hit, note: false) else { invalid(); return }
        if waitForMarks({ [weak self] in self?.toggle(mark) }) { return }
        toggle(mark)
    }

    private func toggle(_ mark: ReadingMark) {
        guard mark.path == desk?.displayedURL?.path else { return }
        if let existing = local.first(where: {
            $0.value.note == nil && $0.page == mark.point.page && $0.resolution.range?.location == mark.point.offset
        }) {
            _ = replace(existing.value, with: nil)
        } else {
            _ = replace(nil, with: mark)
        }
    }

    func annotate(_ hit: MarkHit? = nil, view: NSView? = nil, rect: NSRect? = nil) {
        guard let hit = hit ?? selection, var mark = make(hit, note: true) else { invalid(); return }
        if waitForMarks({ [weak self, weak view] in self?.annotate(hit, view: view, rect: rect) }) { return }
        if var copy = repair {
            guard copy.path == desk?.displayedURL?.path else { repair = nil; return }
            if copy.note == nil {
                guard let book = desk?.stream?.viewer?.streamBookmark ?? desk?.reader.bookmarkHit(at: hit.range.location),
                      let target = make(book, note: false) else { invalid(); return }
                mark = target
            }
            copy.point = mark.point
            copy.title = mark.title
            copy.preview = mark.preview
            copy.updated = Date()
            if replace(repair, with: copy) { repair = nil }
            return
        }
        if let same = local.first(where: {
            $0.value.note != nil && $0.page == mark.point.page && $0.resolution.range == mark.point.range
        }) {
            mark = same.value
        } else if let draft = drafts.values.first(where: { $0.mark.path == mark.path && $0.mark.point == mark.point }) {
            mark = draft.mark
        }
        present([mark], editing: true, view: view, rect: rect)
    }

    func invalid() { desk?.notify(L("请选择不含图片的文字（最多 4096 字符）", "Select text without images (up to 4096 characters)"), tone: .warning) }
    func failed() { desk?.notify(L("无法读写标记，请重试", "Could not access marks. Try again."), tone: .warning) }

    @discardableResult func replace(_ old: ReadingMark?, with new: ReadingMark?, undo: Bool = false) -> Bool {
        guard let desk else { return false }
        if !undo && new != nil && !desk.library.remembersReading && !desk.library.confirmedPrivateMarks {
            let alert = NSAlert()
            alert.messageText = L("标记会在本机保留文件路径、摘录和批注，清除历史不会删除标记。", "Marks store file paths, excerpts and notes on this Mac, even after clearing history.")
            alert.addButton(withTitle: L("保存", "Save"))
            alert.addButton(withTitle: L("取消", "Cancel"))
            guard alert.runModal() == .alertFirstButtonReturn else { return false }
            desk.library.confirmedPrivateMarks = true
        }
        do { try desk.library.markStore.replace(old, with: new) }
        catch MarkStore.Failure.conflict {
            let alert = NSAlert()
            alert.messageText = L("标记已在其他窗口更改。请保留草稿并重新打开标记。", "This mark changed in another window. Keep your draft and reopen the mark.")
            alert.runModal()
            return false
        } catch { failed(); return false }
        desk.markUndo.registerUndo(withTarget: self) { owner in _ = owner.replace(new, with: old, undo: true) }
        desk.markUndo.setActionName(L("标记", "Marks"))
        if let id = old?.id { drafts[id] = nil }
        if let id = new?.id { drafts[id] = nil }
        dismissCard()
        if !undo {
            desk.notify(new == nil ? L("已移除标记 · ⌘Z 撤销", "Mark removed · ⌘Z to undo") :
                (new?.note == nil ? L("已添加书签", "Bookmark added") : L("批注已保存", "Note saved")), tone: .success)
        }
        let path = (new ?? old)?.path
        for window in app.desks {
            if window.displayedURL?.path == path { window.marks.adopt(old, new) }
            else if window.marksVisible { window.marks.search() }
        }
        return true
    }

    /// The store has committed this edit. Publish it before the next click
    /// so toggling twice cannot create duplicate rows. Historical points
    /// needing relocation always go through the background resolver.
    private func adopt(_ old: ReadingMark?, _ new: ReadingMark?) {
        guard let desk, !loading, !requested, revision == (desk.doc?.revision ?? desk.stream?.id),
              mode == desk.source else { reload(); return }
        let previous = old.flatMap { value in local.first { $0.id == value.id } }
        var rows = local
        if let new {
            let row: LocatedMark
            if let previous, previous.value.point == new.point {
                row = LocatedMark(value: new, resolution: previous.resolution, relocatedPage: previous.relocatedPage,
                                  recovering: previous.recovering)
            } else if let doc = desk.doc, new.point.matchesRevision(of: doc), new.point.source == mode {
                row = LocatedMark(value: new, resolution: .found(new.point.range))
            } else if let input = desk.stream?.input, new.point.page != nil, new.point.stamp == input.markRevision {
                row = LocatedMark(value: new, resolution: new.point.source == input.raw ? .found(new.point.range) : .otherMode)
            } else { reload(); return }
            rows.removeAll { $0.id == new.id }
            let at = rows.firstIndex { LocatedMark.precedes(row, $0) } ?? rows.endIndex
            rows.insert(row, at: at)
        } else if let old {
            rows.removeAll { $0.id == old.id }
            if selected == old.id { selected = nil }
            if repair?.id == old.id { repair = nil }
        }
        local = rows
        if recoveryJob != nil && !rows.contains(where: \.recovering) { recoveryJob?.cancel(); recoveryJob = nil }
        apply()
        if desk.marksVisible && across { search() }
    }

    func visit(_ mark: ReadingMark) {
        recoveryVisit = nil
        dismissCard()
        guard let desk else { return }
        if desk.displayedURL?.path == mark.path, repair?.id != mark.id { repair = nil }
        if desk.displayedURL?.path != mark.path {
            let url = URL(fileURLWithPath: mark.path)
            if let ref = desk.tabs.first(where: { $0.url == url })?.place?.ref ?? desk.library.recentFile(at: url) {
                pending = mark
                desk.open(ref)
            } else if FileManager.default.isReadableFile(atPath: url.path) {
                pending = mark
                desk.open(Reference(url))
            } else {
                let panel = NSOpenPanel()
                panel.message = L("请选择标记对应的文件", "Choose the file for this mark")
                panel.directoryURL = url.deletingLastPathComponent()
                guard panel.runModal() == .OK, let chosen = panel.url, Paths.same(url, chosen) else { return }
                pending = mark
                desk.open(Reference(chosen))
            }
            return
        }
        if requested || loading || (desk.stream != nil && desk.stream?.viewer == nil) { pending = mark; return }
        guard let row = local.first(where: { $0.id == mark.id }) else {
            present([mark])
            return
        }
        selected = mark.id
        if row.recovering {
            recoveryVisit = row.id
            desk.notify(L("正在查找…", "Searching…"))
            return
        }
        switch row.resolution {
        case .otherMode:
            guard desk.source != row.value.point.source else { present([mark], missing: true); return }
            pending = mark
            desk.toggleMode()
        case .missing: present([mark], missing: true)
        case .found(let r):
            desk.record()
            desk.pauseFollowing()
            if let page = row.page { desk.stream?.viewer?.visitMark(page: page, range: r) }
            else { desk.reader.visitMark(r) }
        }
    }

    func followPending() {
        guard let mark = pending, let desk, desk.displayedURL?.path == mark.path,
              !loading, !requested, desk.stream == nil || desk.stream?.viewer != nil else { return }
        pending = nil
        visit(mark)
    }
}

/// Yield between slices while the reader is scrolling. Only the low
/// priority worker sleeps. The UI never waits on a file or the parser.
private final class MarkRecoveryIdle {
    private let lock = NSLock()
    private var deadline = 0.0
    func moved() {
        lock.withLock { deadline = ProcessInfo.processInfo.systemUptime + 0.35 }
    }
    func wait(_ job: Operation) throws {
        while !job.isCancelled {
            let delay = lock.withLock { deadline } - ProcessInfo.processInfo.systemUptime
            if delay <= 0 { return }
            Thread.sleep(forTimeInterval: min(delay, 0.05))
        }
        throw CancellationError()
    }
}
