import Foundation
import ReaderCore
import SwiftUI

final class Folder: ObservableObject {
    let matches = FolderMatches()
    var ref: Reference?
    var lease: Scope?
    var expanded = Set<URL>()
    private(set) var watches = [URL: FileWatch]()
    private(set) var job: BlockOperation?
    private(set) var update: DispatchWorkItem?
    private var index = Tree.Index()
    private var epoch = UUID()
    private var dirty = Set<URL>()
    private var committedExpansion = Set<URL>()
    private(set) var displayedFilter = ""
    #if LEAF_BENCH
        var indexedNames: Int { index.count }
        var firstVisible = false
    #endif
    @Published private(set) var rows = [Entry]()
    private(set) var version: UInt = 0
    @Published private(set) var cursor: Int?
    private var revealAfterScan: URL?
    @Published var filter = "" {
        didSet {
            guard filter != oldValue else { return }
            revealAfterScan = nil
            schedule(delay: filter.isEmpty ? 0 : 0.055)
        }
    }
    var ready: Bool { ref != nil && update == nil && !loading && filter == displayedFilter }
    func indexOfEntry(_ url: URL) -> Int? {
        guard let root = ref?.url else { return nil }
        return Tree.index(of: url, in: rows, root: root)
    }
    func choose(_ index: Int, version: UInt) {
        guard version == self.version, filter == displayedFilter, rows.indices.contains(index) else { return }
        if cursor != index { cursor = index }
    }
    func changingDocument() {
        if filter.isEmpty { cursor = nil }
    }
    func revealSearchResult(_ url: URL, folder: Bool) {
        reveal(url, folder: folder)
        schedule(delay: 0)
    }
    private func reveal(_ url: URL, folder: Bool) {
        guard let root = ref?.url else { return }
        var parent = folder ? url : url.deletingLastPathComponent()
        let depth = root.pathComponents.count
        while parent != root && parent.pathComponents.count > depth {
            expanded.insert(parent)
            parent = parent.deletingLastPathComponent()
        }
        revealAfterScan = url
    }
    @Published private(set) var error = ""
    @Published private(set) var loading = false
    private static let queue = WorkLane(limit: 2)
    private let pressure = DispatchSource.makeMemoryPressureSource(
        eventMask: [.normal, .warning, .critical], queue: .main)
    private var suspended = false
    init() {
        pressure.setEventHandler { [weak self] in
            guard let self else { return }
            self.suspended = !self.pressure.data.intersection([.warning, .critical]).isEmpty
            if self.suspended { self.index = Tree.Index() }
        }
        pressure.resume()
    }
    deinit { pressure.cancel() }
    func open(_ reference: Reference) {
        close()
        var ref = reference
        lease = ref.access()
        self.ref = ref
        watches[ref.url] = FileWatch(ref.url, directory: true, changed: changeHandler())
        schedule(delay: 0)
    }
    func toggle(_ url: URL) {
        if !displayedFilter.isEmpty {
            filter = ""
            reveal(url, folder: true)
        } else if !expanded.insert(url).inserted {
            expanded.remove(url)
        }
        schedule(delay: 0)
    }
    func close() {
        matches.reset()
        epoch = UUID()
        cursor = nil
        revealAfterScan = nil
        version &+= 1
        ref = nil
        filter = ""
        cancel()
        for watch in watches.values { watch.stop() }
        watches = [:]
        index = Tree.Index()
        dirty = []
        lease = nil
        expanded = []
        committedExpansion = []
        displayedFilter = ""
        rows = []
        error = ""
    }
    private func cancel() {
        job?.cancel()
        job = nil
        update?.cancel()
        update = nil
        loading = false
    }
    func refresh() {
        index = Tree.Index()
        schedule(delay: 0)
    }
    func stopLoading() {
        filter = displayedFilter
        expanded = committedExpansion
        cancel()
        error = L("已停止扫描", "Scan stopped")
    }
    private func changeHandler() -> (URL) -> Void {
        { [weak self, epoch] changed in
            guard let self, self.epoch == epoch else { return }
            self.dirty.insert(changed)
            if self.job == nil && self.update == nil { self.schedule(delay: 0.06) }
        }
    }
    private func observe(_ urls: [URL], adding prepared: [URL: FileWatch]) {
        let requested = Set(urls)
        for (url, watch) in watches where !requested.contains(url) {
            watch.stop()
            watches.removeValue(forKey: url)
        }
        for (url, watch) in prepared where requested.contains(url) { watches[url] = watch }
    }
    func schedule(delay: Double = 0.05) {
        guard ref != nil else { return }
        job?.cancel()
        job = nil
        update?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.scan() }
        update = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }
    private func scan() {
        update = nil
        guard let dir = ref?.url else { return }
        loading = true
        for url in dirty { index.invalidate(url) }
        dirty.removeAll()
        let op = BlockOperation()
        let hidden = Library.shared.options.hidden, includeTXT = Library.shared.options.includeTXT
        let monitored = Set(watches.keys)
        let handler = changeHandler()
        op.addExecutionBlock { [weak self, weak op, lease, expanded, filter, index] in
            guard let op else { return }
            defer { withExtendedLifetime(lease) {} }
            #if LEAF_FOLDER_TIMING
                let started = DispatchTime.now().uptimeNanoseconds
            #endif
            // Open each new event stream before walking the directory. Keep
            // metadata reads and descriptor setup off the UI thread. The
            // event handlers still run on main and mark changes during a scan.
            var prepared = [URL: FileWatch]()
            let result = try? Tree.snapshot(
                dir, expanded: expanded, hidden: hidden, filter: filter, includeTXT: includeTXT, index: index,
                willMonitor: { url in
                    if !monitored.contains(url) {
                        prepared[url] = FileWatch(url, directory: true, changed: handler)
                    }
                }, cancelled: { op.isCancelled })
            guard !op.isCancelled else { return }
            #if LEAF_FOLDER_TIMING
                let background = DispatchTime.now().uptimeNanoseconds - started
            #endif
            DispatchQueue.main.async { [weak self, prepared] in
                guard let self, self.job === op, !op.isCancelled else { return }
                #if LEAF_FOLDER_TIMING
                    FolderTiming.background = background
                    let delivered = DispatchTime.now().uptimeNanoseconds
                    defer { FolderTiming.delivery = DispatchTime.now().uptimeNanoseconds - delivered }
                #endif
                self.job = nil
                self.loading = false
                #if LEAF_FOLDER_TIMING
                    let watchStart = DispatchTime.now().uptimeNanoseconds
                #endif
                self.observe(result?.directories ?? [dir], adding: prepared)
                #if LEAF_FOLDER_TIMING
                    FolderTiming.monitoring = DispatchTime.now().uptimeNanoseconds - watchStart
                #endif
                self.committedExpansion = expanded
                let previous = self.cursor.flatMap {
                    self.displayedFilter == filter && self.rows.indices.contains($0) ? self.rows[$0].url : nil
                }
                let target = self.revealAfterScan ?? previous
                self.revealAfterScan = nil
                self.version &+= 1
                self.displayedFilter = filter
                let oldRows = self.rows
                self.rows = result?.rows ?? []
                // Dropping thousands of file names during a filter change can
                // interrupt layout. Retire this single buffer off the UI thread.
                if oldRows.count >= 1024 {
                    DispatchQueue.global(qos: .utility).async { withExtendedLifetime(oldRows) {} }
                }
                let retained = target.flatMap(self.indexOfEntry)
                self.cursor = retained ?? (filter.isEmpty ? nil : self.rows.indices.first)
                if !self.suspended { self.index = result?.index ?? Tree.Index() }
                if let result {
                    var notices = [String]()
                    if result.truncated { notices.append(L("仅显示前一万项", "First 10,000 items shown")) }
                    if result.incomplete { notices.append(L("部分目录无法读取", "Some folders could not be read")) }
                    self.error = notices.joined(separator: "\n")
                } else {
                    self.error = L("无法读取文件夹", "Cannot read folder")
                }
                if !self.dirty.isEmpty { self.schedule(delay: 0.06) }
            }
        }
        job = op
        Self.queue.submit(op)
    }
}

extension Desk {
    var folderVisible: Bool { sidebarVisible && files && !showingResults && folder.ref != nil && jump == nil }
    var globalSearchVisible: Bool { jump?.scope == .global }

    func showFolder() {
        if globalSearchVisible { jump?.dismiss(restore: false) }
        active.findResults = false
        sidebar = true
        setFolderPane(open: true)
    }

    func openEntry(_ row: Int, version: UInt) {
        guard folderVisible, folder.version == version, folder.filter == folder.displayedFilter,
            folder.rows.indices.contains(row)
        else { return }
        let entry = folder.rows[row]
        folder.choose(row, version: version)
        if entry.folder {
            folder.toggle(entry.url)
        } else {
            open(Reference(entry.url))
            if active.url?.standardizedFileURL == entry.url.standardizedFileURL { reader.takeFocus() }
        }
    }
}
