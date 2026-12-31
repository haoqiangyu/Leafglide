import ReaderCore
import ReaderRendering
import ReaderPreview
import SwiftUI
import os

final class Desk: NSObject, ObservableObject, NSWindowDelegate {
    weak var window: NSWindow?
    // Dock and Window menus identify the folder even as document tabs change.
    func updateWindowTitle() {
        let url = folder.ref?.url ?? active.url
        window?.representedURL = url
        window?.title = url?.lastPathComponent ?? "Leafglide"
    }
    let folder = Folder()
    let library = Library.shared
    lazy var marks = MarkController(self)
    let markUndo = UndoManager()
    @Published var marksVisible = false
    var sidebarMode: Int {
        get { marksVisible ? 2 : files ? 1 : 0 }
        set {
            if newValue == 2 { showMarks() } else { files = newValue == 1 }
        }
    }
    func showMarks() {
        active.findResults = false
        sidebar = true
        marksVisible = true
        marks.search()
    }
    var openings = [OpenBatch]()
    var drops = [DropRequest]()
    var openingIntent = UUID()
    @Published var preparing = false
    var tabLabels = [TabLabel]()
    private var closed = [ClosedTab]()
    var canReopen: Bool { !closed.isEmpty }

    func forgetClosed(_ url: URL? = nil) {
        closed.removeAll { url == nil || $0.place.ref.url == url }
    }

    func reopenTab() {
        guard let saved = closed.popLast() else { return }
        // Resolve renamed files and reuse live tabs just like Open Recent.
        app.recent(saved.place.ref, in: self, restoring: saved)
    }

    private(set) var tabRevision: UInt64 = 0
    @Published var tabs = [Tab]() {
        didSet {
            // Preserve scroll and hover state when the existing tabs are
            // still the prefix of the new list. Only retired keys need cleanup.
            if oldValue.count > 1 && !tabs.starts(with: oldValue, by: { $0 === $1 }) {
                tabRevision &+= 1
            }
            updateTabNames()
        }
    }
    let tabSurfaces = NSHashTable<MoreActions.TabMenu.Surface>.weakObjects()
    var showsTabs: Bool { tabs.count > 1 || active.url != nil }
    @Published var active = Tab()
    // The sidebar belongs to the window. A new start tab can still list
    // documents from sibling tabs, unlike an entirely empty window.
    var sidebarAvailable: Bool {
        marksVisible || active.url != nil || folder.ref != nil || tabs.contains { $0.url != nil }
    }
    @Published var sidebar = true
    // Edge previews accept navigation without reserving reader space or entering the session.
    @Published var sidebarPreview = false
    var sidebarVisible: Bool { sidebar || sidebarPreview }
    @Published var sidebarWidth = SidebarWidth.saved {
        didSet { SidebarWidth.saved = sidebarWidth }
    }
    @Published private var documentFiles = false
    @Published private var startFiles = true
    // A start page has no outline. Show files without overwriting the
    // document pane selection when switching back to the reader.
    var files: Bool {
        get { !marksVisible && (active.url == nil ? startFiles : documentFiles) }
        set {
            marksVisible = false
            if active.url == nil { startFiles = newValue }
            else { documentFiles = newValue }
        }
    }
    func setFolderPane(open: Bool) {
        marksVisible = false
        documentFiles = open
        startFiles = true
    }

    @Published var settings = false {
        didSet { if !settings && confirmingHistoryClear { confirmingHistoryClear = false } }
    }
    @Published var confirmingHistoryClear = false
    @Published var defaultsOpen = false
    @Published var jump: JumpSession?
    @Published var loading = false
    private(set) var userInitiatedRead = false
    // Keep the update bar in place through successive reads. Only a
    // verified revision can be applied, reviewed or reused by another desk.
    private enum Update {
        case current, checking, ready(Snapshot, stamp: Stamp, preserve: Bool), stream(StreamDocument)
    }
    @Published private var update = Update.current
    var pendingRevision: UUID? {
        if case .stream(let document) = update { return document.id }
        return staged?.revision
    }
    var pending: Bool { pendingRevision != nil }
    var checkingUpdate: Bool { if case .checking = update { return true }; return false }
    var showsUpdate: Bool { if case .current = update { return false }; return true }
    var staged: Snapshot? {
        guard case .ready(let snapshot, _, _) = update else { return nil }
        return snapshot
    }
    private var stagedBreaks: Bool {
        guard case .ready(_, _, let preserve) = update else { return false }
        return preserve
    }
    var needsBanner: Bool {
        showsUpdate || copying || preparing || problem != nil
    }

    // A new row above or below the page changes the hit point or the
    // auto-scroll threshold in the middle of a drag. While tracking, use
    // the existing title slot. A bar already visible at press time stays.
    private var bannerAtPress: Bool?
    var statusInTitle: Bool {
        bannerAtPress == false && needsBanner && (reader.isInteracting || headerReader?.isInteracting == true)
    }
    private func trackBanner() {
        if reader.isInteracting || headerReader?.isInteracting == true {
            if bannerAtPress == nil { bannerAtPress = needsBanner }
        } else if let wasVisible = bannerAtPress {
            bannerAtPress = nil
            if !wasVisible && needsBanner { objectWillChange.send() }
        }
    }

    @Published var review: RevisionChanges?
    private(set) var lastChanges: RevisionChanges?
    var visibleChanges: RevisionChanges? {
        guard error.isEmpty, let lastChanges, (staged ?? doc)?.revision == lastChanges.revision else { return nil }
        return lastChanges
    }
    private enum Problem {
        case reading(Failure), locating(Failure), cancelled, layout
    }
    @Published private var problem: Problem?
    var problemTitle: String {
        switch problem {
        case nil: return ""
        case .cancelled: return L("已取消打开", "Opening cancelled")
        case .layout: return L("原生排版引擎不可用", "TextKit 2 unavailable")
        case .locating(let failure): return L("未更换文件 · ", "File unchanged · ") + reason(failure)
        case .reading(let failure): return reason(failure)
        }
    }
    var lastReadable: Bool { doc != nil && accessIssue != nil && problem != nil }
    var error: String {
        problemTitle + (lastReadable ? L(" · 仍显示上次内容", " · Showing the last readable version") : "")
    }
    private(set) var accessIssue: Failure?
    @Published var notice: Notice?
    var toast: String { notice?.text ?? "" }
    private var pendingDocumentAction: ((Desk) -> Void)?
    @Published var imagePanel = false
    var focusedImageSite: RemoteImageSite?
    @Published var doc: Snapshot? {
        didSet {
            if imagePanel && oldValue?.revision != doc?.revision { imagePanel = false }
            if oldValue?.revision != doc?.revision { marks.changedDocument() }
        }
    }
    @Published private(set) var stream: StreamDocument? {
        willSet { stream?.indexJob?.cancel() }
        didSet { if oldValue !== stream { marks.changedDocument() } }
    }
    var resultCount: Int { stream?.matches.count ?? hits.count }
    var resultsReady: Bool { !searching || stream != nil }
    var headings: [Heading] { doc?.headings ?? stream?.index.headings ?? [] }
    @Published var streamCopyPercent: Int?

    var displayedURL: URL? { doc?.source.url ?? stream?.url }
    @Published var find = false
    var searchOrder = SearchOrder()
    @Published var focusRequest = 0 {
        didSet { searchOrder.used(.document) }
    }
    // Reject retained rows from another query, revision or tab, even if its
    // result count and selected index happen to be identical.
    private(set) var resultsVersion: UInt = 0
    @Published var hits: SearchHits = [] { didSet { resultsVersion &+= 1 } }
    @Published var match = 0
    @Published var searching = false
    private var pendingSearch: WorkLane.Delayed?
    private var queuedSteps = 0
    private var searchNavigation: UInt = 0
    private var previewAnchor: ReaderCore.Anchor?
    // A line command is transient. Never store it as the tab's last text search.
    @Published private(set) var lineInput: String?
    var lineCommand: JumpQuery? {
        guard let lineInput, let doc else { return nil }
        let value = lineInput.trimmingCharacters(in: .whitespacesAndNewlines)
        let command = value.hasPrefix(":") || value.hasPrefix("：") ? value : ":" + value
        return JumpQuery.sourceLine(command, lines: doc.source.lineBytes.count) ?? .invalidLine
    }
    func editFind(_ input: String) {
        if lineInput != nil { lineInput = input }
        else { setQuery(input) }
    }
    func beginLineInput() {
        guard doc != nil else { return }
        settings = false
        showFind(true)
        rememberMatch()
        lineInput = ""
        search(jump: false, keep: true)
    }
    func findLiteral() {
        guard let lineInput else { return }
        setQuery(lineInput)
        focusRequest += 1
    }
    func findInSource(_ raw: Bool) {
        if raw != source { toggleMode() }
        if lineInput != nil { findLiteral() } else { focusRequest += 1 }
    }
    private func visitSourceLine(_ number: Int) {
        guard let doc, doc.source.lineOffsets.indices.contains(number) else { return }
        if !source || !alreadyAt(doc.source.lineOffsets[number], headingStart: true) { record() }
        if !source { toggleMode() }
        // Entering source may commit an external save held behind a selection.
        guard let fresh = self.doc, fresh.source.lineOffsets.indices.contains(number) else {
            notify(L("文档已更改，找不到该行", "The document changed and that line is no longer available"))
            return
        }
        reader.jumpToSourceLine(at: fresh.source.lineOffsets[number])
        reader.takeFocus()
    }
    func confirmLine() {
        guard case .line(let index) = lineCommand else { return }
        showFind(false)
        visitSourceLine(index)
    }
    @Published private var queryText = ""
    var query: String {
        get { queryText }
        set { setQuery(newValue) }
    }
    private func setQuery(_ value: String, selectedOffset: Int? = nil) {
        lineInput = nil
        queryText = value
        active.query = value
        search(jump: selectedOffset == nil, refining: true, preferredOffset: selectedOffset)
    }
    @Published var exact = false {
        didSet {
            active.exact = exact
            search()
        }
    }
    @Published private var displayedHeading: Int?
    var section: String? {
        guard let displayedHeading, headings.indices.contains(displayedHeading) else { return nil }
        return headings[displayedHeading].id
    }
    // When a subtree is collapsed, highlight the closest visible ancestor.
    // Keep the actual heading for Previous/Next and the navigation history.
    var outlineRow: Int? { displayedHeading.flatMap(outline.row(forHeading:)) }
    var outlineSelection: String? { outlineRow.map { outline[$0].id } }
    #if LEAF_BENCH || LEAF_OUTLINE_PROBE
        let outlineMarkers = NSHashTable<NavigationRow>.weakObjects()
        let measuringNavigation = ProcessInfo.processInfo.environment["LEAF_NAV"] != nil
    #endif
    @Published var progress = 0
    private var positionTicket: UInt = 0
    private(set) var headingIndex: Int?
    private(set) var outlineVersion: UInt = 0
    @Published private(set) var outline = HeadingOutline() {
        didSet { outlineVersion &+= 1 }
    }
    @Published var outlineFocus: UUID?
    @Published private(set) var outlineSearchOpen = false
    @Published private(set) var outlineRequest = 0
    @Published private(set) var outlineExact = false
    @Published private(set) var outlineFilter = ""
    @Published private(set) var outlineMatch = 0
    @Published private var browseRow: Int?
    private var outlineJob: BlockOperation?
    private var submitOutline = false
    private var outlineMoves = [NavigationMovement]()
    var filteringOutline: Bool { outlineJob != nil }
    var hasHeadings: Bool { !headings.isEmpty }
    var outlineVisible: Bool { sidebarVisible && !files && !marksVisible && !showingResults }
    var outlineSearchVisible: Bool { outlineSearchOpen && outlineVisible && hasHeadings }
    var outlineCursor: Int? {
        guard outlineSearchOpen, !filteringOutline else { return nil }
        if !outline.isFiltered { return browseRow }
        return outline.matchRows.indices.contains(outlineMatch) ? outline.matchRows[outlineMatch] : nil
    }
    @Published var meta = false {
        didSet {
            active.metadataOpen = meta
            if !meta {
                active.headerSelection = nil
                headerReader = nil
                applyIfReady()
            }
        }
    }
    @Published var copying = false
    var parsedBreaks = false
    var reader = ReadingView(frame: NSRect(x: 0, y: 0, width: 800, height: 700))
    private weak var headerReader: ReadingView?
    var busy: Bool {
        reader.isHoldingRevision || headerReader?.isHoldingRevision == true || reader.parkedSelection != nil
            || (doc != nil && active.headerSelection != nil)
    }
    func attachHeader(_ view: ReadingView) {
        headerReader = view
        bindFindSelection(view)
        view.onBusy = { [weak self, weak view] holding in
            guard let self, self.headerReader === view else { return }
            self.trackBanner()
            if !holding { self.applyIfReady() }
        }
        if let saved = active.headerSelection {
            active.headerSelection = nil
            if !view.restoreSelection(saved, preserve: false, reveal: true) {
                DispatchQueue.main.async { [weak self] in self?.applyIfReady() }
            }
        }
    }
    @discardableResult
    private func applyIfReady() -> Bool {
        guard !busy || (staged.flatMap { transferableSelection(to: $0) } != nil) else { return false }
        return applyPendingUpdate(pendingRevision)
    }

    private func transferableSelection(to snapshot: Snapshot) -> ReadingSelection? {
        guard !copying, let doc, let lastChanges, !reader.isInteracting,
            headerReader?.isHoldingRevision != true, active.headerSelection == nil, reader.parkedSelection == nil
        else { return nil }
        return reader.savedSelection(preserve: parsedBreaks)?.moved(from: doc, to: snapshot, changes: lastChanges)
    }

    // A second save may already be on disk inside FileWatch's coalescing
    // interval. Validate once at release, never per drag event or frame.
    @discardableResult
    func applyPendingUpdate(_ revision: UUID?) -> Bool {
        guard let revision, revision == pendingRevision, !copying, parseJob == nil else { return false }
        switch update {
        case .ready(let snapshot, let stamp, _) where stamp == Stamp(snapshot.source.url):
            commit(snapshot)
        case .stream(let document) where document.page.stamp == Stamp(document.url):
            commitStream(document)
        default:
            supersedePending()
            if let watch { watch.recheck() } else { load() }
            return false
        }
        return true
    }
    var watch: FileWatch?
    var parseJob: BlockOperation?, searchJob: BlockOperation?, hide: DispatchWorkItem?
    private func supersedePending() {
        guard pending else { return }
        lastChanges = nil
        update = .checking
    }
    private var confirmEmpty: DispatchWorkItem?
    #if LEAF_BENCH
        var readCount = 0
        var parseCount = 0
        var revisions = [UUID]()
        var isConfirmingEmpty: Bool { confirmEmpty != nil }
    #endif
    var reloadAgain = false, lastStyle: ReadingStyle?, lastMode = false
    private var target: String?
    private(set) var startup = true
    static var releaseWork: DispatchWorkItem?
    static let parseQueue = WorkLane(limit: 1)
    static let searchQueue = WorkLane(limit: 2)
    @Published var editorRequest: EditorRequest?
    @Published var editorWait: Notice?
    var session: Session? {
        var places = [Place]()
        places.reserveCapacity(tabs.count)
        var selected = 0
        for tab in tabs {
            if tab === active { selected = places.count }
            if let place = tab.place { places.append(place) }
        }
        if places.isEmpty && folder.ref == nil { return nil }
        return Session(
            places: places, active: min(selected, max(0, places.count - 1)), folder: folder.ref, sidebar: sidebar,
            startPage: active.url == nil && !places.isEmpty ? selected : nil)
    }
    init(_ session: Session? = nil) {
        super.init()
        restoreTabs(session)
    }
    private func restoreTabs(_ session: Session?) {
        guard let session else { tabs = [active]; return }
        sidebar = session.sidebar
        if let root = session.folder {
            folder.open(root)
            documentFiles = session.places.isEmpty
        }
        // Publish once so didSet computes the directory hints just once,
        // even when restoring a selected start page among document tabs.
        var restored = session.places.map { Tab($0) }
        if let i = session.startPage, (0...restored.count).contains(i) {
            restored.insert(active, at: i)
        } else if !restored.isEmpty {
            active = restored[min(restored.count - 1, max(0, session.active))]
        }
        tabs = restored.isEmpty ? [active] : restored
    }
    func start() {
        startup = false
        if active.url != nil { activate(active, force: true) }
    }
    func windowWillClose(_ notification: Notification) {
        jump?.dismiss(restore: false)
        cancelOpening()
        stop(retainForSwitch: false)
        for tab in tabs {
            if let url = tab.url { SnapshotCache.shared.remove(url, for: tab.id) }
        }
        let peers = app.desks.lazy.filter { $0 !== self }
        ReadingView.forgetDiagramFailures(
            tabs.lazy.compactMap(\.url), keeping: peers.flatMap { $0.tabs.lazy.compactMap(\.url) })
        forgetClosed()
        library.captureFolder(session)
        folder.close()
        app.desks.removeAll { $0 === self }
        app.refreshDocumentSearches()
        app.windows.removeAll { $0 === self.window }
        library.save()
        app.readerDidClose()
    }
    func stop(retainForSwitch: Bool = true, switchingTo next: Tab? = nil) {
        pendingDocumentAction = nil
        folder.matches.pending = nil
        folder.matches.submit = nil
        cancelEditorRequest()
        outlineJob?.cancel()
        outlineJob = nil
        outlineMoves.removeAll()
        submitOutline = false
        outlineSearchOpen = false
        outlineFilter = ""
        review = nil
        lastChanges = nil
        if showsUpdate { update = .current }
        confirmEmpty?.cancel()
        confirmEmpty = nil
        hide?.cancel()
        hide = nil
        notice = nil
        Transfer.shared.cancel(for: self)
        if let place = active.place, place.ref.url == displayedURL { library.remember(place) }
        if stream != nil { stream = nil }
        if retainForSwitch, tabs.contains(where: { $0 === active }), let doc, active.url == doc.source.url {
            rememberMatch()
            active.savedSelection = reader.savedSelection(preserve: parsedBreaks) ?? reader.parkedSelection
            if let headerReader { active.headerSelection = headerReader.savedSelection(preserve: false) }
        } else if doc != nil {
            active.matchAnchor = nil
            active.savedSelection = nil
            active.headerSelection = nil
            active.metadataOpen = false
            active.match = 0
        }
        if retainForSwitch, tabs.contains(where: { $0 === active }), let doc, active.url == doc.source.url,
            accessIssue != nil {
            SnapshotCache.shared.retainUnreadable(doc.source, for: active.id)
        } else if retainForSwitch, tabs.contains(where: { $0 === active }), let doc, active.url == doc.source.url,
            !app.desks.contains(where: {
                $0 !== self && ($0.doc?.body === doc.body || $0.staged?.body === doc.body)
            })
        {
            // When scanning more tabs than the cache can hold, avoid
            // compressing every large document on the way to an unread one.
            // Revisiting a tab starts retaining the working set again.
            let packing = tabs.count <= SnapshotCache.capacity || next?.hasDisplayed == true
            SnapshotCache.shared.store(doc, preserve: parsedBreaks, allowPacking: packing)
        }
        watch?.stop()
        watch = nil
        parseJob?.cancel()
        searchJob?.cancel()
        parseJob = nil
        searchJob = nil
        active.lease = nil
        bannerAtPress = nil
        headerReader = nil
        reloadAgain = false
        // Short blocks and heading-heavy outlines can dominate the source bytes.
        let large = (doc?.source.size ?? 0) >= 512 << 10 || (doc?.blocks.count ?? 0) >= 16_384
        var releasedMedia = false
        reader.closeDocument()
        if doc != nil {
            let last = !app.desks.contains(where: { $0 !== self && $0.doc != nil })
            let closing = !retainForSwitch || !tabs.contains(where: { $0 === active })
            ReadingView.detachedReader(releaseIdle: last && closing)
            if last { releasedMedia = ReadingView.clearMedia() }
        }
        if large || releasedMedia {
            // Wait for the previous view to release its data and for the AppKit
            // autorelease pool to drain before returning spare allocator pages.
            Self.releaseWork?.cancel()
            let item = DispatchWorkItem {
                ReadingView.trimRecycledViews()
                DispatchQueue.global(qos: .utility).async { _ = malloc_zone_pressure_relief(nil, 0) }
            }
            Self.releaseWork = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: item)
        }
        if doc != nil { os_signpost(.event, log: trace, name: "document_closed") }
    }
    func open(_ ref: Reference) {
        open(ref, matching: tabs.first(where: { $0.url.map { Paths.same($0, ref.url) } ?? false }))
    }
    func open(_ ref: Reference, matching tab: Tab?) {
        if let tab {
            tab.place?.inFolder = nil
            // An explicit open can restore access after a bookmark expires.
            if tab === active, !startup, canLocate, let old = tab.url {
                var candidate = ref
                let lease = candidate.access()
                withExtendedLifetime(lease) { reconnect(candidate.url, replacing: old, tab: tab.id) }
                return
            }
            // Opening another hard link must not redirect the live reader,
            // watcher and future session to a different directory.
            if tab.url == ref.url && ref.bookmark != nil { tab.place?.ref = ref }
            if tab === active, displayedURL != nil, error.isEmpty, let current = tab.place?.ref {
                recordVisit(current)
            }
            activate(tab, force: startup || (tab === active && !error.isEmpty))
            return
        }
        let tab = Tab(opening: ref)
        if active.url == nil, let i = tabs.firstIndex(where: { $0 === active }) {
            tabs[i] = tab
        } else {
            tabs.append(tab)
        }
        activate(tab)
    }
    func newTab() {
        if showingResults { sidebar = true }
        let tab = Tab()
        tabs.append(tab)
        activate(tab)
    }
    // Closing a document leaves other tabs and the folder available.
    // On the remaining start page, ⌘W closes the window through AppKit.
    func closeTab(_ tab: Tab) {
        guard tabs.contains(where: { $0 === tab }) else { return }
        if tabs.count == 1, folder.ref == nil || tab.url == nil, openings.isEmpty, drops.isEmpty {
            window?.performClose(nil)
        } else {
            close(tab)
            if tab.url != nil, active.url == nil, folder.ref != nil, !tabs.contains(where: { $0.url != nil }) {
                showFolder()
            }
        }
    }

    // In-place removal also supports pending batch opens and reader reuse benchmarks.
    func close(_ tab: Tab) {
        guard let i = tabs.firstIndex(where: { $0 === tab }) else { return }
        guard marks.mayClose(tab.url) else { return }
        if let place = tab.place {
            if library.remembersReading {
                if tab === active { rememberMatch() }
                forgetClosed(place.ref.url)
                closed.append(ClosedTab(tab: tab, place: place, index: i))
                if closed.count > 10 { closed.removeFirst() }
            }
        }
        tabs.remove(at: i)
        releaseResources(of: tab)
        if tabs.isEmpty { tabs.append(Tab()) }
        if tab === active {
            let source = tabs.first { $0 === tab.openedFrom }
            activate(source ?? tabs[min(i, tabs.count - 1)])
        }
        library.save()
    }
    private func releaseResources(of tab: Tab) {
        guard let url = tab.url else { return }
        SnapshotCache.shared.remove(url, for: tab.id)
        ReadingView.forgetDiagramFailures(
            [url], keeping: app.desks.lazy.flatMap { $0.tabs.lazy.compactMap(\.url) })
    }

    func performTabAction(on tab: Tab, needsDocument: Bool, _ action: @escaping (Desk) -> Void) {
        guard tabs.contains(where: { $0 === tab }) else { return }
        if tab !== active { activate(tab) }
        if !needsDocument || displayedURL != nil {
            action(self)
        } else if parseJob != nil {
            // Switching tabs starts an asynchronous read. Run once after the reader is ready.
            pendingDocumentAction = action
        }
    }

    func activate(_ tab: Tab, force: Bool = false, fragment: String? = nil) {
        guard tabs.contains(where: { $0 === tab }) else { return }
        openingIntent = UUID()
        if tab === active && !force { return }
        jump?.dismiss(restore: false)
        folder.changingDocument()
        stop(switchingTo: tab)
        startup = false
        if tab.url == nil && !startFiles { startFiles = true }
        active = tab
        target = fragment
        loading = false
        problem = nil
        accessIssue = nil
        doc = nil
        lastStyle = nil
        meta = tab.metadataOpen
        displayedHeading = nil
        headingIndex = nil
        progress = 0
        outline = HeadingOutline()
        hits = []
        searching = false
        find = tab.find
        query = tab.query
        exact = tab.exact
        match = tab.match
        updateWindowTitle()
        let available = window?.contentView?.bounds.width ?? 1200
        let side = sidebar || (find && tab.findResults) ? min(sidebarWidth, SidebarWidth.limit(in: available)) : 0
        reader = ReadingView(
            frame: NSRect(x: 0, y: 0, width: max(400, available - side), height: 690),
            reusing: reader)
        bind()
        guard var place = tab.place else {
            library.save()
            return
        }
        let savedURL = place.ref.url
        tab.lease = place.ref.access()
        tab.place = place
        if savedURL != place.ref.url {
            tab.resetImageAccess()
            migrateLocation(savedURL, to: place.ref)
            // A bookmark can resolve a path alias on first activation. Look up
            // the canonical URL only for a normal open, never link/history jumps.
            if tab.resumeOnAccess && place.anchor == nil {
                tab.place = library.place(for: place.ref)
            }
        }
        tab.resumeOnAccess = false
        observe(place.ref.url)
        load(opening: true)
    }
    func observe(_ url: URL) {
        watch?.stop()
        let tabID = active.id
        watch = FileWatch(url) { [weak self] url in
            guard let self, self.active.id == tabID else { return }
            if let old = self.active.url, url != old {
                let ref = Reference(url)
                self.active.lease = Scope(url)
                self.migrateLocation(old, to: ref)
            }
            self.load()
        }
        watch?.allowsIntermediateRead = { [weak self] in
            guard let self, self.active.id == tabID else { return false }
            return !self.busy && !self.copying
        }
    }
    private func revealSource(_ offset: Int) {
        guard !source, let doc else { return }
        record()
        toggleMode()
        if self.doc?.revision == doc.revision { reader.jump(to: offset) }
        reader.takeFocus()
    }
    func bind() {
        reader.bindMarks { [weak self, weak reader] event, view, rect in
            guard let self, self.reader === reader else { return }
            self.marks.handle(event, in: view, at: rect)
        }
        reader.setSelectionToolbarEnabled(library.options.showSelectionToolbar)
        bindFindSelection(reader)
        reader.onShowFormula = { [weak self] position in
            guard let self, let doc = self.doc else { return }
            self.revealSource(doc.sourcePosition(position))
        }
        reader.onShowSource = { [weak self] block in
            guard let self, !self.source, let doc = self.doc, doc.blocks.indices.contains(block) else { return }
            self.revealSource(doc.source.utf16(doc.blocks[block].source.lowerBound))
        }
        reader.onRemote = { [weak self] site in self?.showImageSites(site) }
        reader.onFootnote = { [weak self] span in
            guard let self, let doc = self.doc, !self.source,
                let pos = self.active.notes.follow(span, in: doc)
            else { return false }
            self.record()
            self.reader.jump(to: pos)
            return true
        }
        reader.onLink = { [weak self, weak reader] path in
            guard let self, self.reader === reader else { return }
            self.link(path)
        }
        reader.allowsOpenWith = Self.canOpenAttachment
        reader.onChooseApplication = { [weak self, weak reader] url, address in
            guard let self, self.reader === reader else { return }
            self.openAttachment(url, address: address, choose: true)
        }
        reader.onRevealLink = { [weak self, weak reader] url, address in
            guard let self, self.reader === reader else { return }
            self.revealLink(url, address: address)
        }
        reader.onLinkInTab = { [weak self, weak reader] url, fragment in
            guard let self, self.reader === reader, let here = self.active.place, self.doc != nil,
                url.isFileURL, url == here.ref.url || Paths.extensions.contains(url.pathExtension.lowercased())
            else { return }
            let ref = url == here.ref.url ? here.ref : Reference(url)
            let tab = Tab(Place(ref: ref))
            tab.openedFrom = self.active
            let i = self.tabs.firstIndex { $0 === self.active }
            self.tabs.insert(tab, at: i.map { $0 + 1 } ?? self.tabs.count)
            self.activate(tab, fragment: fragment)
        }
        reader.onImage = { [weak self] in self?.zoom($0) }
        reader.onRevealImage = { url in
            guard url.isFileURL else { return }
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
        reader.onGrant = { [weak self] image in self?.panel(folder: true, grant: true, image: image) }
        reader.onLargeByteCopy = { [weak self] prepare in
            guard let self else { return }
            Transfer.shared.startBytes(self, kind: self.reader.copyKind, prepare)
        }
        reader.onLargeCopy = { [weak self] prepare in
            guard let self else { return }
            Transfer.shared.start(self, kind: self.reader.copyKind, prepare)
        }
        reader.onCopy = { [weak self] text in
            guard let self else { return }
            self.copy(text, kind: self.reader.copyKind)
        }
        reader.onWrap = { [weak self] in self?.library.options.wrap.toggle() }
        reader.onBrowse = { [weak self, weak reader] in
            guard let self, self.reader === reader else { return }
            self.previewAnchor = nil
            self.pauseFollowing()
        }
        reader.followsEnd = { [weak tab = active] in tab?.follow == true }
        reader.onBusy = { [weak self, weak reader] busy in
            guard let self, self.reader === reader else { return }
            self.trackBanner()
            if self.source && !busy { self.active.headerSelection = nil }
            if !busy || (self.pending && !self.reader.isInteracting) { self.applyIfReady() }
        }
        reader.onPosition = { [weak self, weak reader] anchor, index, progress in
            guard let self, let reader, self.reader === reader, let doc = self.doc else { return }
            self.active.place?.anchor = anchor
            self.active.place?.folds = reader.openFolds
            // Commands can arrive several times before SwiftUI publishes
            // the sidebar state. Resolve their origin synchronously.
            let headings = doc.headings
            let current =
                headings.first.map { $0.block <= index } == true
                ? headings.floorIndex(index) { $0.block } : nil
            self.headingIndex = current
            // Rounding alone can show 100% many screens before the end.
            let pct = progress >= 1 ? 100 : min(99, max(0, Int((progress * 100).rounded())))
            self.active.place?.percent = pct
            // Multiple jumps can finish in one run-loop pass. Invalidate
            // pending publications even when we end where we started.
            self.positionTicket &+= 1
            let ticket = self.positionTicket
            if self.displayedHeading != current || self.progress != pct {
                DispatchQueue.main.async { [weak self, weak reader] in
                    guard let self, reader === self.reader, self.positionTicket == ticket else { return }
                    if self.displayedHeading != current { self.displayedHeading = current }
                    if self.progress != pct { self.progress = pct }
                }
            }
            self.library.save()
        }
        reader.onRendered = { [weak self, weak reader] ok in
            guard let self, self.reader === reader else { return }
            if !ok { self.problem = .layout }
            #if LEAF_BENCH
                Bench.shared.rendered(self, ok)
            #endif
        }
    }
    // Move an inactive or selection-paused snapshot into the single read
    // operation. Release a mismatch before allocating another parse tree.
    private final class ReadCandidate {
        var snapshot: Snapshot?
        var packet: PackedSnapshot?
        var recovery: Source.RecoveryText?
        var recoveryPacket: SnapshotCache.RecoveryPacket?
        var peers = [Data: Snapshot]()
        var current: Source.ByteReference?
        var baseline: Source?
        var references: [Source.ByteReference] {
            var result = [Source.ByteReference]()
            if let snapshot { result.append(snapshot.source.byteReference) }
            if let current { result.append(current) }
            for peer in peers.values { result.append(peer.source.byteReference) }
            return result
        }
        func releaseModels() {
            recovery = nil
            recoveryPacket = nil
            current = nil
            snapshot = nil
            peers.removeAll()
        }
    }
    func load(
        manual: Bool = false, reparse: Bool = false, confirmed: Bool = false,
        replacement: Replacement? = nil, opening: Bool = false
    ) {
        guard let original = active.url else { return }
        let url = replacement?.lease.url ?? original
        if parseJob != nil && !manual && !reparse {
            reloadAgain = true
            return
        }
        parseJob?.cancel()
        confirmEmpty?.cancel()
        confirmEmpty = nil
        let preserve = library.options.preserve
        let candidate = ReadCandidate()
        if !manual && !reparse {
            if staged?.source.url == url && stagedBreaks == preserve {
                candidate.snapshot = staged
            } else if doc == nil {
                candidate.snapshot = SnapshotCache.shared.take(url, preserve: preserve)
            }
        }
        // A newer save supersedes any revision that was awaiting deselection.
        // In particular, a deleted or unreadable replacement must not leave a
        // stale "refresh now" button over the error message.
        supersedePending()
        let id = active.id
        #if LEAF_BENCH
            readCount += 1
            Bench.shared.session?.requests += 1
            Bench.shared.windows?.reads.append(url)
        #endif
        let op = BlockOperation()
        let prepareSource = source
        let fraction = active.place?.anchor?.progress ?? 0
        let language = library.language
        let width = max(1, reader.scrollView.contentSize.width - 62)
        let sameSource = doc?.source.url == url && parsedBreaks == preserve
        let old = reparse || manual || !sameSource ? nil : doc?.source.digest
        let refreshing = old != nil && !opening && replacement == nil
        if old != nil { candidate.current = doc?.source.byteReference }
        let returning = doc == nil && replacement == nil ? active.displayedRevision : nil
        let removed = replacement == nil && watch?.itemWasRemoved == true
        let previousSize = doc?.source.size ?? 0
        let nonempty = previousSize > 0 || stream != nil
        parseJob = op
        userInitiatedRead = manual || opening
        reloadAgain = false
        if manual { Transfer.shared.cancel(for: self) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.30) { [weak self, weak op] in
            if let self, let op, self.parseJob === op { self.loading = true }
        }
        op.addExecutionBlock { [weak op, weak self, lease = replacement?.lease ?? active.lease] in
            guard let op, !op.isCancelled else { return }
            defer {
                candidate.releaseModels()
                candidate.baseline = nil
                candidate.packet = nil
                withExtendedLifetime(lease) {}
            }
            func parse(_ s: Source, refreshing: Bool = false) throws -> Snapshot {
                if op.isCancelled { throw CancellationError() }
                #if LEAF_BENCH
                    DispatchQueue.main.async { [weak self] in self?.parseCount += 1 }
                #endif
                if s.prefersWorker, let worker = ParserService.bundledWorker {
                    return try ParserService.parse(
                        s, preserveBreaks: preserve, executable: worker, refreshing: refreshing,
                        cancelled: { op.isCancelled }
                    ) { peak in
                        #if LEAF_BENCH
                            DispatchQueue.main.async { Bench.shared.workerPeak = peak }
                        #endif
                    }
                }
                return try MarkdownAdapter.parse(s, preserveBreaks: preserve, cancelled: { op.isCancelled })
            }
            var version: Stamp?
            var preparedStream: StreamDocument?
            let result = Result<Snapshot?, Error> {
                // After a confirmed move or deletion the sandbox can report EPERM
                // for the old path. A restored file or atomic replacement still wins.
                if removed && Stamp(url) == nil { throw Failure.missing }
                var source: Source?
                for i in 0..<5 {
                    if op.isCancelled { throw CancellationError() }
                    var bytes = 0
                    do {
                        #if LEAF_BENCH
                            PipelineClock.mark("reading")
                        #endif
                        let revision = try FileReader.readRevision(
                            url, matching: old, alternate: candidate.snapshot?.source.digest,
                            reusable: Set(candidate.peers.keys), packed: candidate.packet,
                            comparing: candidate.references, onOversize: { bytes = Int($0) }, cancelled: { op.isCancelled })
                        // Locate can select a newer revision. Save As must reopen the bytes we wrote.
                        if let expected = replacement?.savedDigest, revision.digest != expected {
                            throw Failure.unstable
                        }
                        version = revision.stamp
                        #if LEAF_BENCH
                            PipelineClock.mark("validated")
                        #endif
                        if revision.digest == old { return nil }
                        if revision.digest == candidate.snapshot?.source.digest { return candidate.snapshot }
                        if let peer = candidate.peers[revision.digest] {
                            return peer.independentRevision(at: url, matching: revision.digest)
                        }
                        candidate.releaseModels()
                        source = revision.source
                        break
                    } catch Failure.tooLarge where bytes > 0 {
                        guard replacement?.savedDigest == nil else { throw Failure.unstable }
                        do {
                            let page = try LeafglidePreview.prepareStream(
                                url, bytes: bytes, progress: fraction, source: prepareSource,
                                language: language, op: op, width: width)
                            version = page.stamp
                            preparedStream = try StreamDocument(url: url, page: page, language: language)
                            return nil
                        } catch Failure.unstable where i < 4 { continue }
                    } catch Failure.unstable where i < 4 { Thread.sleep(forTimeInterval: 0.04) }
                }
                guard let s = source else { throw Failure.unstable }
                if let restored = candidate.packet?.restore(s, cancelled: { op.isCancelled }) {
                    #if LEAF_BENCH
                        PipelineClock.mark("restored")
                    #endif
                    return restored
                }
                candidate.packet = nil
                return try parse(s, refreshing: refreshing)
            }
            let streamed = preparedStream
            // Disk always wins. Only a failed reactivation of the same tab
            // may consult its last displayed revision. Never publish a cached
            // model from a different window merely because its URL matches.
            let rescued: Snapshot?
            if case .failure = result, let returning, !op.isCancelled {
                if let cached = candidate.snapshot, cached.revision == returning {
                    rescued = cached
                } else if let saved = candidate.recovery, saved.revision == returning {
                    rescued = try? parse(saved.restore(cancelled: { op.isCancelled }))
                } else {
                    rescued = candidate.recoveryPacket?.restore(cancelled: { op.isCancelled })
                }
            } else {
                rescued = nil
            }
            if prepareSource {
                if case .success(.some(let snapshot)) = result {
                    snapshot.prepareSourceIndex(cancelled: { op.isCancelled })
                } else {
                    rescued?.prepareSourceIndex(cancelled: { op.isCancelled })
                }
            }
            // Compare only two sources already needed by this refresh. No
            // previous parse tree or full text goes into the UI summary.
            let changes: RevisionChanges?
            if let baseline = candidate.baseline, case .success(.some(let next)) = result {
                changes = try? RevisionChanges.compare(baseline, next.source, cancelled: { op.isCancelled })
            } else {
                changes = nil
            }
            candidate.baseline = nil
            // An overwrite supersedes the parse. During sustained appends,
            // verify the entire prefix before displaying a progress update.
            let hasVersion = version != nil
            let current = hasVersion && version == Stamp(url)
            let extended: Bool
            if !current, hasVersion, !manual, !reparse, replacement == nil,
                case .success(.some(let snapshot)) = result, snapshot.source.size > previousSize
            {
                extended = FileReader.stillExtends(snapshot.source, cancelled: { op.isCancelled })
            } else {
                extended = false
            }
            #if LEAF_BENCH
                PipelineClock.mark("model")
                let stopped = CACurrentMediaTime()
                DispatchQueue.main.async { Bench.shared.response?.stopped(url, at: stopped) }
            #endif
            DispatchQueue.main.async { [weak self, weak op] in
                guard let self, let op, self.active.id == id, self.parseJob === op, !op.isCancelled else { return }
                self.parseJob = nil
                self.loading = false
                let queued = self.reloadAgain
                self.reloadAgain = false
                if let replacement {
                    if self.checkingUpdate { self.update = .current }
                    // A panel response must never retarget a tab that has since
                    // navigated, been closed, or followed a rename.
                    guard self.active.url == original else {
                        if queued { self.load() }
                        return
                    }
                    if current, let streamed {
                        self.adoptReplacement(from: original, replacement: replacement)
                        self.commitStream(streamed)
                        self.notify(L("文件已重新连接", "File reconnected"))
                        return
                    }
                    guard current, case .success(.some(let snapshot)) = result else {
                        let failure: Error
                        if case .failure(let e) = result { failure = e } else { failure = Failure.unstable }
                        self.problem = .locating(failure as? Failure ?? .unreadable)
                        if queued { self.load() }
                        return
                    }
                    self.finishRecovery(
                        from: original, replacement: replacement, snapshot: snapshot, preserve: preserve)
                    return
                }
                // A verified prefix is never staged for later release. A
                // selection or copy must keep its revision until the newest
                // snapshot is ready. Recheck even if a file event was missed.
                let progress = extended && self.active.url == url && !self.busy && !self.copying
                if progress { self.watch?.recheck() }
                if self.active.url != url || (!current && !progress && (queued || hasVersion)) {
                    if queued || manual || reparse {
                        self.load(manual: manual, reparse: reparse, opening: opening)
                    } else {
                        self.watch?.recheck()
                    }
                    return
                }
                defer {
                    if self.checkingUpdate && self.confirmEmpty == nil { self.update = .current }
                }
                switch result {
                case .failure(let e):
                    let failure = e as? Failure ?? .unreadable
                    self.accessIssue = failure
                    self.problem = .reading(failure)
                    if let rescued, self.doc == nil, rescued.source.url == url {
                        self.parsedBreaks = preserve
                        self.commit(rescued)
                    } else {
                        self.pendingDocumentAction = nil
                    }
                case .success(let snapshot):
                    self.accessIssue = nil
                    self.problem = nil
                    if let streamed {
                        if self.doc != nil && (self.busy || self.copying) && !manual {
                            self.lastChanges = nil
                            self.review = nil
                            self.update = .stream(streamed)
                        } else {
                            self.commitStream(streamed)
                        }
                    } else if let snapshot {
                        if snapshot.source.size == 0 && nonempty && !manual && !confirmed {
                            // A truncate followed by a write is common. Leave the sole
                            // parser free while waiting, then read from disk again.
                            let item = DispatchWorkItem { [weak self] in
                                guard let self, self.active.id == id, self.active.url == url else { return }
                                self.load(reparse: reparse, confirmed: true)
                            }
                            self.confirmEmpty = item
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.65, execute: item)
                            return
                        }
                        self.lastChanges = changes
                        if changes == nil { self.review = nil }
                        let rename = self.doc?.source.url != url && self.doc?.source.digest == snapshot.source.digest
                            && !self.reader.isInteracting && self.headerReader?.isInteracting != true
                        if (self.copying || (self.busy && !rename)) && !manual {
                            guard let version else { self.watch?.recheck(); return }
                            self.update = .ready(snapshot, stamp: version, preserve: preserve)
                            self.applyIfReady()
                        } else {
                            self.parsedBreaks = preserve
                            self.commit(snapshot)
                        }
                    }
                }
            }
        }
        // At admission the previous parse has already published on main. No
        // global document cache or strong peer references in waiting requests.
        let mayRestore = !manual && !reparse && doc == nil && candidate.snapshot == nil && replacement == nil
        let comparing = replacement == nil
        Self.parseQueue.submit(op) { [weak candidate, weak self] in
            guard let candidate else { return }
            if comparing && self?.active.id == id && self?.doc?.source.url == url {
                candidate.baseline = self?.doc?.source
            }
            if let returning {
                let cache = SnapshotCache.shared
                candidate.recovery = cache.recoverySource(url, for: id) ?? cache.packingText(url, revision: returning)
                candidate.recoveryPacket = cache.recoveryPacket(url, preserve: preserve, revision: returning)
            }
            if mayRestore { candidate.packet = SnapshotCache.shared.packed(url, preserve: preserve) }
            func consider(_ doc: Snapshot?, _ breaks: Bool) {
                guard breaks == preserve, let doc, doc.source.url == url,
                    doc.source.digest != old, doc.source.digest != candidate.snapshot?.source.digest
                else { return }
                candidate.peers[doc.source.digest] = doc
            }
            for desk in app.desks {
                consider(desk.doc, desk.parsedBreaks)
                consider(desk.staged, desk.stagedBreaks)
            }
        }
    }
    func cancel() {
        pendingDocumentAction = nil
        folder.matches.pending = nil
        if checkingUpdate { update = .current }
        confirmEmpty?.cancel()
        confirmEmpty = nil
        parseJob?.cancel()
        parseJob = nil
        loading = false
        reloadAgain = false
        if displayedURL == nil { problem = .cancelled }
    }
    func reason(_ e: Error) -> String {
        switch e as? Failure {
        case .encoding: return L("无法读取编码，请使用 UTF-8", "Unsupported encoding. Use UTF-8.")
        case .parser: return L("无法完成解析，请重试或用外部编辑器打开", "Parsing failed. Retry or open in an external editor.")
        case .complexity: return L("文档结构过于复杂", "Document exceeds structural limits")
        case .missing: return L("文件已移动或删除", "File moved or removed")
        case .permission: return L("需要文件访问权限", "Permission required")
        case .unstable: return L("文件仍在改写", "File is still changing")
        default: return L("无法读取文件", "Cannot read file")
        }
    }
    private func adoptReplacement(from old: URL, replacement: Replacement) {
        let lease = replacement.lease
        let savedCopy = replacement.savedDigest != nil
        if savedCopy, let anchor = reader.visibleAnchor { active.place?.anchor = anchor }
        let ref = Reference(lease.url)
        active.lease = lease
        if old != lease.url {
            active.resetImageAccess()
            active.follow = false
            if !savedCopy { active.folded = [] }
        }
        migrateLocation(old, to: ref, savedCopy: savedCopy)
        observe(lease.url)
        accessIssue = nil
        problem = nil
    }
    private func finishRecovery(from old: URL, replacement: Replacement, snapshot: Snapshot, preserve: Bool) {
        adoptReplacement(from: old, replacement: replacement)
        let savedCopy = replacement.savedDigest != nil
        parsedBreaks = preserve
        commit(snapshot, reconnected: true)
        if !savedCopy { notify(L("文件已重新连接", "File reconnected")) }
    }
    private func commitStream(_ document: StreamDocument) {
        let first = displayedURL == nil
        if showsUpdate { update = .current }
        if doc != nil {
            reader.closeDocument()
            ReadingView.detachedReader(releaseIdle: false)
            doc = nil
            headerReader = nil
            lastChanges = nil
            review = nil
        }
        target = nil
        lineInput = nil
        displayedHeading = nil
        headingIndex = nil
        let existing = stream.flatMap { old in
            old.input.stamp == document.input.stamp && old.indexJob == nil ? old.index : nil
        }
        if stream?.page.stamp != document.page.stamp { active.folded = [] }
        active.follow = false
        active.displayedRevision = nil
        active.displayedDigest = nil
        active.savedSelection = nil
        active.headerSelection = nil
        SnapshotCache.shared.remove(document.url, for: active.id)
        stream = document
        if let existing {
            document.index = existing
            refreshOutline()
        } else {
            startStreamOutline(document)
        }
        search(jump: false, keep: true)
        if let action = pendingDocumentAction {
            pendingDocumentAction = nil
            action(self)
        }
        if first, let ref = active.place?.ref { recordVisit(ref) }
        library.save()
    }

    func streamPosition(_ fraction: Double, id: UUID) {
        guard stream?.id == id else { return }
        if active.place?.anchor?.progress != fraction { marks.streamDidMove() }
        if let document = stream, !document.index.headings.isEmpty {
            DispatchQueue.main.async { [weak self] in
                guard let self, self.stream?.id == id else { return }
                self.updateStreamHeading()
            }
        }
        let percent = Int(fraction * 100)
        guard active.place?.anchor?.progress != fraction || active.place?.percent != percent || progress != percent
        else { return }
        active.place?.anchor = .streamed(progress: fraction)
        active.place?.percent = percent
        library.save()
        if progress != percent {
            DispatchQueue.main.async { [weak self] in
                guard let self, self.stream?.id == id else { return }
                self.progress = self.active.place?.percent ?? 0
            }
        }
    }

    func streamFailed(_ failure: Failure, id: UUID) {
        guard stream?.id == id else { return }
        if failure == .unstable {
            load()
        } else {
            stream = nil
            searchJob?.cancel()
            searchJob = nil
            searching = false
            hits = []
            refreshOutline()
            accessIssue = failure
            problem = .reading(failure)
        }
    }

    func commit(_ snapshot: Snapshot, reconnected: Bool = false) {
        if stream != nil { stream = nil }
        var outlineTarget: Int?
        if let previous = doc {
            let table = (window?.firstResponder as? OutlineTable) ?? (jump?.origin?.control as? OutlineTable)
            table?.prepareForSave(self, previous: previous, next: snapshot)
            if outline.isFiltered, let row = outlineCursor {
                outlineTarget = snapshot.relocatedHeading(outline.headingIndex(at: row), from: previous, using: lastChanges)
            }
        }
        #if LEAF_BENCH
            PipelineClock.mark("commit")
        #endif
        let first = doc == nil
        if lastChanges?.revision != snapshot.revision {
            lastChanges = nil
            review = nil
        }
        // A cached tab can be parsed again with a new revision ID. Only
        // restore its summary when the file and bytes still match.
        if lastChanges == nil, let saved = active.recentChanges,
            saved.url == snapshot.source.url, saved.digest == snapshot.source.digest {
            lastChanges = saved.changes.forRevision(snapshot.revision)
        }
        active.recentChanges = lastChanges.map { (snapshot.source.url, snapshot.source.digest, $0) }
        if let previous = doc?.source, let lastChanges {
            active.notes.rebase(from: previous, to: snapshot, using: lastChanges)
        }
        if !first { rememberMatch() }
        var movedSelection = transferableSelection(to: snapshot)
        var movedHeader: ReadingSelection?
        if let previous = doc?.source, (previous.url != snapshot.source.url || reconnected),
            previous.digest == snapshot.source.digest {
            let destination = snapshot.source.url
            movedSelection = (reader.savedSelection(preserve: parsedBreaks) ?? reader.parkedSelection)?
                .relocated(from: previous.url, to: destination)
            movedHeader = (headerReader?.savedSelection(preserve: false) ?? active.headerSelection)?
                .relocated(from: previous.url, to: destination)
            if active.matchAnchor?.url == previous.url { active.matchAnchor?.url = destination }
        }
        if snapshot.revision == staged?.revision { parsedBreaks = stagedBreaks }
        reader.discardParkedSelection()
        headerReader = nil
        bannerAtPress = nil
        if showsUpdate { update = .current }
        if !first || target != nil {
            active.headerSelection = movedHeader
        } else if source, let saved = active.headerSelection,
            snapshot.frontMatterSource().map({ saved.belongs(to: $0) }) != true
        {
            active.headerSelection = nil
        }
        if snapshot.metadata == nil && meta { meta = false }
        #if LEAF_BENCH
            if Bench.shared.refresh != nil { revisions.append(snapshot.revision) }
        #endif
        // Fold identifiers are positional. An edit can assign the same
        // identifier to unrelated content, even if the anchor still resolves.
        if first, let place = active.place, !place.folds.isEmpty,
            place.anchor?.matchesRevision(of: snapshot.source) != true {
            active.place?.folds = []
        }
        if !active.folded.isEmpty && active.displayedDigest != snapshot.source.digest {
            // A suspended tab has no previous tree for moving ambiguous IDs.
            // Show all headings in that case rather than hiding unrelated text.
            active.folded = doc.map {
                snapshot.relocatedFolds(active.folded, from: $0, using: lastChanges)
            } ?? []
        }
        doc = snapshot
        active.displayedRevision = snapshot.revision
        active.displayedDigest = snapshot.source.digest
        if first {
            if accessIssue == nil {
                SnapshotCache.shared.removeRecovery(for: active.id)
                if let ref = active.place?.ref { recordVisit(ref) }
            } else {
                SnapshotCache.shared.remove(snapshot.source.url, for: active.id)
            }
        }
        lastStyle = nil
        refreshOutline(target: outlineTarget)
        #if LEAF_BENCH
            PipelineClock.mark("outline")
        #endif
        render()
        #if LEAF_BENCH
            PipelineClock.mark("layout")
        #endif
        if let saved = first ? active.savedSelection : movedSelection {
            active.savedSelection = nil
            if target == nil {
                reader.restoreSelection(saved, preserve: parsedBreaks, allowParking: true)
            }
        }
        if let fragment = target {
            target = nil
            navigate(fragment)
        } else if active.follow {
            reader.bottom()
        }
        os_signpost(.event, log: trace, name: "search_ready")
        jump?.refreshHistory(snapshot)
        // Cross-file navigation discards the previous file's hit ranges. Use
        // the restored destination if there is no tab-specific find bookmark.
        let origin = first && active.matchAnchor == nil ? active.place?.anchor : nil
        search(jump: false, keep: true, origin: origin)
        revealFolderMatch()
        if first, let action = pendingDocumentAction {
            pendingDocumentAction = nil
            action(self)
        }
        if first && !find {
            DispatchQueue.main.async { [weak self, weak reader] in
                guard let self, self.reader === reader, !self.find, self.jump == nil else { return }
                reader?.takeFocus()
            }
        }
        library.save()
    }
    var source: Bool { active.place?.source == true }
    func render() {
        guard let doc else { return }
        var s = library.style
        s.allowedImageSites = active.imageSites
        if lastStyle == s && lastMode == source { return }
        let relabel = find && !source && lastStyle.map { $0.language != s.language } == true
        if relabel { rememberMatch() }
        lastStyle = s
        if lastMode != source { marks.changedDocument() }
        lastMode = source
        reader.show(
            doc, source: source, style: s, anchor: active.place?.anchor,
            folds: active.place?.folds ?? [], preserveBreaks: parsedBreaks)
        if relabel { search(jump: false, keep: true) }
    }
    func visit(_ heading: Heading) {
        if let stream {
            guard !headings.isEmpty else { return }
            let i = headings.floorIndex(heading.block) { $0.block }
            guard headings[i].id == heading.id else { return }
            record()
            stream.viewer?.visit(page: stream.index.pages[i], byte: heading.block)
            stream.viewer?.focusStream()
            return
        }
        guard let doc, let current = doc.heading(at: heading.block),
            current.block == heading.block, current.id == heading.id
        else { return }
        let block = doc.blocks[heading.block]
        let destination = source ? doc.source.utf16(block.source.lowerBound) : block.range.location
        if !alreadyAt(destination, headingStart: true) { record() }
        reader.goToHeading(heading.block)
        reader.takeFocus()
    }
    func alreadyAt(_ position: Int, headingStart: Bool = false) -> Bool {
        guard let anchor = active.place?.anchor, anchor.navigation == true, let coordinates = reader.coordinates
        else { return false }
        let current = coordinates.restore(anchor)
        if current == position { return true }
        // Switching to source maps a title to its first letter, but the
        // outline and line chooser address the leading Markdown hashes.
        // Preserve distinct search hits and positions deep in a long line.
        guard headingStart, source, let doc, let headingIndex, doc.headings.indices.contains(headingIndex),
            current > position, current - position <= 10,
            doc.source.utf16(doc.blocks[doc.headings[headingIndex].block].source.lowerBound) == position
        else { return false }
        let prefix = coordinates.text.substring(with: NSRange(location: position, length: current - position))
        let hashes = prefix.utf8.prefix { $0 == 35 }.count
        return (1...6).contains(hashes) && hashes < prefix.utf8.count
            && prefix.utf8.dropFirst(hashes).allSatisfy { $0 == 32 || $0 == 9 }
    }
    func refreshOutline(keepRows: Bool = false, target: Int? = nil) {
        outlineJob?.cancel()
        outlineJob = nil
        outlineMoves.removeAll()
        submitOutline = false
        outlineMatch = 0
        browseRow = nil
        if !hasHeadings {
            outlineSearchOpen = false
            outlineFilter = ""
        }
        guard hasHeadings, !outlineFilter.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            if let stream { outline = HeadingOutline(stream: stream.index.headings, folded: active.folded) }
            else { outline = HeadingOutline(doc, folded: active.folded) }
            return
        }
        let job = BlockOperation()
        outlineJob = job
        // Keep the last list in place between keystrokes. A new document
        // revision must drop its predecessor's heading storage immediately.
        if !keepRows { outline = HeadingOutline() }
        job.addExecutionBlock { [weak self, weak job, headings = headings, filter = outlineFilter, exact = outlineExact] in
            guard let job, let result = try? HeadingOutline(filter: filter, headings: headings, exact: exact, cancelled: { job.isCancelled })
            else { return }
            DispatchQueue.main.async { [weak self, weak job] in
                guard let self, let job, self.outlineJob === job else { return }
                self.outlineJob = nil
                var selection = 0
                if let target, let row = result.row(forHeading: target), !result.matchRows.isEmpty {
                    let hit = result.matchRows.floorIndex(row)
                    if result.matchRows[hit] == row { selection = hit }
                }
                for movement in self.outlineMoves {
                    selection = movement.apply(to: selection, count: result.matchRows.count)
                }
                self.outlineMoves.removeAll()
                self.outlineMatch = selection
                self.outline = result
                if self.submitOutline { self.chooseOutlineMatch() }
            }
        }
        Self.searchQueue.submit(job)
    }
    func openOutlineSearch(fromFind: Bool = false) {
        guard hasHeadings else { return }
        settings = false
        let text = fromFind ? lineInput ?? query : outlineFilter
        if fromFind { showFind(false) }
        active.findResults = false
        sidebar = true
        files = false
        outlineFocus = nil
        browseRow = nil
        searchOrder.used(.outline)
        outlineSearchOpen = true
        outlineRequest += 1
        filterOutline(text)
    }
    func toggleOutlineCase() {
        guard (window?.firstResponder as? NSTextView)?.hasMarkedText() != true else { return }
        outlineExact.toggle()
        refreshOutline(keepRows: true)
    }
    func filterOutline(_ input: String) {
        guard input != outlineFilter else { return }
        outlineFilter = input
        refreshOutline(keepRows: true)
    }
    func focusDocument() {
        if let stream { stream.viewer?.focusStream() } else { reader.takeFocus() }
    }
    func closeOutlineSearch() {
        outlineSearchOpen = false
        filterOutline("")
        focusDocument()
    }
    func moveOutlineMatch(_ movement: NavigationMovement) {
        guard !submitOutline else { return }
        if filteringOutline {
            outlineMoves.append(movement)
        } else if outline.isFiltered {
            outlineMatch = movement.apply(to: outlineMatch, count: outline.matchRows.count)
        } else if !outline.isEmpty {
            browseRow = movement.apply(to: browseRow ?? outlineRow ?? 0, count: outline.count)
        }
    }
    func visitOutlineRow(_ row: Int) {
        guard !filteringOutline, outline.indices.contains(row) else { return }
        if outlineSearchOpen { searchOrder.used(.outline) }
        if outlineSearchOpen && !outline.isFiltered { browseRow = row }
        let matches = outline.matchRows
        if !matches.isEmpty {
            let index = matches.floorIndex(row)
            if matches[index] == row { outlineMatch = index }
        }
        visit(outline[row])
    }
    func cancelOutlineSubmit() { submitOutline = false }
    func chooseOutlineMatch() {
        submitOutline = false
        guard outlineSearchVisible, jump == nil else { return }
        if filteringOutline { submitOutline = true; return }
        if let row = outlineCursor { visitOutlineRow(row) }
        else if !outline.isFiltered { visitOutlineRow(outlineRow ?? 0) }
    }
    func focusOutline() {
        guard hasHeadings else { return }
        if outlineSearchOpen { closeOutlineSearch() }
        active.findResults = false
        sidebar = true
        files = false
        settings = false
        outlineFocus = UUID()
    }
    func toggleMode() {
        if stream != nil {
            active.place?.source.toggle()
            load(reparse: true)
            return
        }
        guard doc != nil else { return }
        rememberMatch()
        prepareModeChange()
        active.place?.source.toggle()
        objectWillChange.send()
        render()
        if !finishModeChange() { search(jump: false, keep: true) }
    }
    private func prepareModeChange() {
        if let headerReader {
            active.headerSelection = headerReader.savedSelection(preserve: false)
            self.headerReader = nil
        }
    }
    private func finishModeChange() -> Bool {
        if hasHiddenSelection {
            notify(L("已保留选区，切回可复制，按 Esc 清除", "Switch back to copy the selection, or press Esc to clear"))
        }
        return applyIfReady()
    }
    var hasHiddenSelection: Bool {
        reader.parkedSelection != nil || (source && active.headerSelection != nil)
    }
    func showPendingSelection() {
        // The selection may have moved since the banner appeared. Resolve
        // it at click time without publishing every drag event to SwiftUI.
        if hasHiddenSelection {
            let showBody = reader.parkedSelection != nil
            toggleMode()
            if showBody { reader.revealSelection() }
        } else if reader.isHoldingRevision {
            reader.revealSelection()
        } else {
            headerReader?.revealSelection()
        }
    }
    func cancelReadingSelection() -> Bool {
        if stream?.viewer?.clearDocumentSelection() == true { return true }
        if headerReader?.hasFocusedSelection == true, headerReader?.cancelSelection() == true { return true }
        if reader.cancelSelection() || headerReader?.cancelSelection() == true { return true }
        return clearHiddenSelection()
    }

    // An unmounted pane cannot receive keyDown. Let the window release its
    // parked range if no visible selection, editor or overlay owns Escape.
    private func clearHiddenSelection() -> Bool {
        guard !find, jump == nil, !reader.isHoldingRevision, headerReader?.isHoldingRevision != true,
            hasHiddenSelection
        else { return false }
        reader.discardParkedSelection()
        if source { active.headerSelection = nil }
        notice = nil
        applyIfReady()
        return true
    }
    private func rememberMatch() {
        guard find, !searching, hits.indices.contains(match), let doc, let coordinates = reader.coordinates,
            let anchor = coordinates.anchor(at: hits[match].location)
        else { return }
        active.matchAnchor = (doc.source.url, query, exact, anchor)
    }

    private func bindFindSelection(_ view: ReadingView) {
        view.onFindSelection = { [weak self, weak view] in
            guard let self, let view, self.reader === view || self.headerReader === view,
                self.jump == nil, self.window?.attachedSheet == nil,
                (self.window?.firstResponder as? NSTextView)?.hasMarkedText() != true else { return }
            view.takeFocus()
            self.findSelection()
        }
    }
    private var focusedSelection: ReadingView? {
        guard doc != nil, jump == nil else { return nil }
        if reader.hasFocusedSelection { return reader }
        if headerReader?.hasFocusedSelection == true { return headerReader }
        return nil
    }
    var canFindSelection: Bool {
        focusedSelection != nil || (jump == nil && stream?.viewer?.selectionQuery != nil)
    }
    func findSelection() {
        if let stream, jump == nil, let term = stream.viewer?.selectionQuery {
            stream.preferredHit = (term.page, term.offset)
            find = true
            active.find = true
            active.usedFind = true
            focusRequest += 1
            setQuery(term.text, selectedOffset: term.offset)
            return
        }
        guard let view = focusedSelection else { return }
        guard let term = view.selectionQuery else {
            let message = view.selectionTooLongForFind
                ? L("选区过长，请选取较短的词句", "Selection too long. Select a shorter phrase.")
                : L("请在一行内选择要查找的文字", "Select text within a single line.")
            notify(message, tone: .warning)
            return
        }
        if view === headerReader {
            // Front matter is an exact prefix of source and omitted from body search.
            record()
            toggleMode()
            reader.jump(to: term.offset, flash: false)
        } else {
            reader.rememberSelectedOccurrence()
        }
        find = true
        active.find = true
        active.usedFind = true
        focusRequest += 1
        setQuery(term.text, selectedOffset: term.offset)
    }

    func showFind(_ show: Bool) {
        jump?.dismiss(restore: false)
        previewAnchor = nil
        if find && show {
            if lineInput != nil {
                lineInput = nil
                search(jump: false, keep: true)
            }
            focusRequest += 1
            return
        }
        if find { rememberMatch() }
        find = show
        active.find = show
        active.usedFind = true
        if !show { active.findResults = false; lineInput = nil }
        if show {
            focusRequest += 1
            search(jump: false, keep: true)
        } else {
            searchJob?.cancel()
            searchJob = nil
            searching = false
            hits = []
            if let stream {
                stream.matches = StreamMatches()
                stream.viewer?.show(nil, index: -1, jump: false)
                stream.viewer?.focusStream()
                return
            }
            reader.search([], index: -1, jump: false)
            reader.takeFocus()
        }
    }
    func search(jump: Bool = true, keep: Bool = false, origin: ReaderCore.Anchor? = nil,
                refining: Bool = false, preferredOffset: Int? = nil) {
        if !jump || !refining || query.isEmpty { previewAnchor = nil }
        searchJob?.cancel()
        searchJob = nil
        queuedSteps = 0
        hits = []
        searching = false
        if let stream {
            searchStream(stream, jump: jump, keep: keep, refining: refining)
            return
        }
        reader.search([], index: -1, jump: false)
        if !keep && doc != nil {
            active.matchAnchor = nil
            active.match = 0
        }
        guard find, lineInput == nil, let doc, !query.isEmpty, let coordinates = reader.coordinates else { return }
        var checkpoint: ReaderCore.Anchor?
        if keep, let saved = active.matchAnchor, saved.url == doc.source.url,
            saved.query == query, saved.exact == exact
        {
            checkpoint = saved.anchor
        }
        let previous = origin ?? checkpoint
        let q = query
        let language = library.language
        let exact = exact
        let op = BlockOperation()
        let revision = doc.revision
        let earlyHit = jump && doc.source.size >= 262144
        searchNavigation = reader.navigationVersion
        searching = true
        searchJob = op
        op.addExecutionBlock { [weak self, weak op] in
            guard let op, !op.isCancelled else { return }
            let results = coordinates.matches(
                query: q, language: language, exactCase: exact,
                first: { [weak self, weak op] range in
                    guard earlyHit, op?.isCancelled == false else { return }
                    // Small queries normally finish before this timer. On a long scan,
                    // reveal the first hit without waiting for the final count.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.012) { [weak self, weak op] in
                        guard let self, let op, self.searchJob === op, !op.isCancelled,
                            self.doc?.revision == revision, self.searching,
                            self.searchNavigation == self.reader.navigationVersion
                        else { return }
                        self.hits = [range]
                        self.match = 0
                        self.displayMatches(navigate: true, preview: refining)
                        self.searchNavigation = self.reader.navigationVersion
                    }
                },
                cancelled: { op.isCancelled })
            #if LEAF_BENCH
                Bench.shared.race?.searchFinished(doc.headings.first?.title, results.count)
            #endif
            guard !op.isCancelled else { return }
            let recovered = preferredOffset.flatMap { results.nearest(to: $0) }
                ?? previous.flatMap { coordinates.nearestMatch(to: $0, in: results) }
            guard !op.isCancelled else { return }
            DispatchQueue.main.async { [weak self, weak op] in
                guard let self, let op, self.searchJob === op, !op.isCancelled, self.doc?.revision == revision else {
                    return
                }
                let revealed = !self.hits.isEmpty
                let moved = self.searchNavigation != self.reader.navigationVersion
                self.searchJob = nil
                self.searching = false
                self.hits = results
                if moved, let anchor = self.active.place?.anchor {
                    self.match = coordinates.nearestMatch(to: anchor, in: results) ?? 0
                } else {
                    self.match = recovered ?? 0
                }
                self.active.matchAnchor = nil
                let steps = moved ? 0 : self.queuedSteps
                self.queuedSteps = 0
                if steps != 0 && !results.isEmpty {
                    self.match = ((self.match + steps) % results.count + results.count) % results.count
                }
                self.active.match = self.match
                let navigate = (jump && !revealed && !moved) || steps != 0
                self.displayMatches(navigate: navigate, preview: refining && steps == 0)
                #if LEAF_BENCH
                    Bench.shared.workflow?.counted()
                #endif
            }
        }
        pendingSearch = Desk.searchQueue.schedule(op, after: 0.045)
    }
    private func displayMatches(navigate: Bool, preview: Bool) {
        // Keep one return point for successive edits, including early results
        // of long scans. A new reading position starts a separate trip.
        let move = navigate && !hits.isEmpty
        if move && (!preview || previewAnchor == nil || previewAnchor != active.place?.anchor) {
            recordSearchOrigin()
        }
        reader.search(hits, index: match, jump: move)
        if move && preview { previewAnchor = active.place?.anchor }
    }
    private(set) var usedResults = false
    var showingResults: Bool { find && lineInput == nil && active.findResults && displayedURL != nil }

    func toggleResults() {
        guard displayedURL != nil, lineInput == nil else { return }
        if !find { showFind(true) }
        objectWillChange.send()
        usedResults = true
        active.findResults.toggle()
    }

    func toggleSidebar() {
        if showingResults {
            active.findResults = false
            sidebar = false
        } else {
            sidebar.toggle()
        }
    }

    @discardableResult
    func selectNumber(_ input: String, version: UInt) -> Bool {
        guard showingResults, jump == nil, resultsVersion == version, resultsReady else { return false }
        guard input.utf8.count <= 64,
            let value = Int(input.trimmingCharacters(in: .whitespacesAndNewlines)),
            value > 0, value <= resultCount
        else {
            notify(L("请输入 1 到 \(resultCount) 之间的序号", "Enter a result number from 1 to \(resultCount)"), tone: .warning)
            return false
        }
        selectResult(value - 1, version: version)
        return true
    }

    func selectResult(_ index: Int, version: UInt) {
        guard showingResults, jump == nil, resultsVersion == version,
            (0..<resultCount).contains(index), resultsReady else { return }
        if stream != nil { queuedSteps = 0 }
        next(index - match)
    }

    func next(_ n: Int) {
        guard displayedURL != nil, lineInput == nil else { return }
        searchOrder.used(.document)
        previewAnchor = nil
        if let stream {
            stream.restoredIndex = nil
            stream.preferredHit = nil
            if searching && !(0..<resultCount).contains(match + n + queuedSteps) {
                queuedSteps += n
                pendingSearch?.submitNow()
                return
            }
            guard resultCount > 0 else { showFind(true); return }
            let target = (match + (n + queuedSteps) % resultCount + resultCount) % resultCount
            queuedSteps = 0
            recordSearchOrigin()
            match = target
            active.match = target
            stream.viewer?.show(stream.matches, index: match, jump: true)
            return
        }
        if searching {
            if searchNavigation != reader.navigationVersion {
                queuedSteps = 0
                searchNavigation = reader.navigationVersion
            }
            queuedSteps += n
            pendingSearch?.submitNow()
            return
        }
        guard !hits.isEmpty else {
            showFind(true)
            if searching {
                queuedSteps = n
                pendingSearch?.submitNow()
            }
            return
        }
        let target = (match + n % hits.count + hits.count) % hits.count
        if target == match && alreadyAt(hits[target].location) {
            reader.search(hits, index: target, jump: true)
            return
        }
        recordSearchOrigin()
        match = target
        active.match = match
        reader.search(hits, index: match, jump: true)
    }
    private func recordSearchOrigin() {
        if let last = active.back.last, let here = active.place,
            last.ref.url == here.ref.url, last.source == here.source, last.folds == here.folds,
            last.anchor == here.anchor
        {
            if !active.forward.isEmpty {
                if jump?.scope == .history { jump?.dismiss(restore: false) }
                active.forward.removeAll()
                objectWillChange.send()
            }
            return
        }
        record()
    }
    func record() {
        previewAnchor = nil
        guard let p = active.place else { return }
        if jump?.scope == .history { jump?.dismiss(restore: false) }
        active.back.append(p)
        active.forward = []
        if active.back.count > 100 { active.back.removeFirst() }
        objectWillChange.send()
    }
    func history(_ back: Bool, steps: Int = 1) {
        guard let here = active.place, steps > 0,
            steps <= (back ? active.back.count : active.forward.count) else { return }
        if jump?.scope == .history { jump?.dismiss(restore: false) }
        previewAnchor = nil
        // Move intermediate places to the opposite stack without opening
        // files, changing permissions, or starting a search for any of them.
        var next = here
        for _ in 0..<steps {
            if back {
                active.forward.append(next)
                next = active.back.removeLast()
            } else {
                active.back.append(next)
                next = active.forward.removeLast()
            }
        }
        go(to: next, from: here)
    }
    func readFromStart() {
        guard let here = active.place else { return }
        record()
        let start = Place(ref: here.ref)
        if doc == nil {
            // The requested file may still be loading. Keep the in-flight read.
            active.follow = false
            target = nil
            active.savedSelection = nil
            active.headerSelection = nil
            active.place = start
            if stream != nil { load(reparse: true) }
        } else {
            go(to: start, from: here)
        }
    }
    private func go(to next: Place, from here: Place) {
        if notice?.findTerm != nil { notice = nil }
        // Returning to an earlier location is explicit navigation. Following
        // the tail on the next commit would immediately undo it.
        if next.ref.url == here.ref.url { pauseFollowing() } else { active.follow = false }
        library.remember(here)
        active.place = next
        if next.ref.url != here.ref.url {
            active.resetImageAccess()
            updateTabNames()
        }
        if next.ref.url == here.ref.url, let doc {
            if here.source != next.source {
                prepareModeChange()
                marks.changedDocument()
                lastMode = next.source
                reader.show(
                    doc, source: next.source, style: lastStyle ?? library.style, anchor: next.anchor,
                    folds: next.folds, restore: true, preserveBreaks: parsedBreaks)
                if finishModeChange() { return }
                search(jump: false, origin: next.anchor)
            } else {
                let pos = reader.restoreHistory(next.anchor, folds: next.folds)
                // Only a finished search covers the whole current snapshot.
                // An early hit must never be mistaken for the full result set.
                if searching {
                    search(jump: false, origin: next.anchor)
                } else if let index = hits.nearest(to: pos) {
                    match = index
                    active.match = index
                    reader.search(hits, index: index, jump: false)
                }
            }
        } else {
            activate(active, force: true)
        }
        objectWillChange.send()
    }
    func navigate(_ slug: String, recording: Bool = false) {
        if let p = doc?.fragmentPosition(slug) {
            if notice?.findTerm != nil { notice = nil }
            let destination = source && !slug.isEmpty ? reader.sourceLocation(p) : p
            // Repeated presses on an API permalink can flash the location
            // again without filling Back or invalidating Forward.
            if recording && alreadyAt(destination) {
                reader.jump(to: destination)
                return
            }
            if recording { record() }
            reader.jump(to: destination)
        } else {
            // Never start a search or replace an existing one on a broken
            // link. Only offer short, printable targets as a recovery action.
            let name = slug.utf8.count <= 480 ? (slug.removingPercentEncoding ?? slug) : ""
            guard !name.isEmpty, name.utf8.count <= 160, name.count <= 48,
                name.rangeOfCharacter(from: .controlCharacters) == nil,
                name.rangeOfCharacter(from: .newlines) == nil,
                !name.trimmingCharacters(in: .whitespaces).isEmpty
            else {
                notify(L("未找到链接指向的位置", "Link target not found"), tone: .warning)
                return
            }
            notify(L("未找到链接目标「\(name)」", "Link target “\(name)” not found"), tone: .warning, findTerm: name)
        }
    }
    func findMissingTarget(_ message: Notice) {
        guard notice?.id == message.id, editorWait == nil, let term = message.findTerm, doc != nil,
            jump == nil, window?.attachedSheet == nil,
            (window?.firstResponder as? NSTextView)?.hasMarkedText() != true else { return }
        notice = nil
        previewAnchor = nil
        find = true
        active.find = true
        active.usedFind = true
        focusRequest += 1
        setQuery(term)
    }
    func link(_ link: String) {
        guard let url = active.url else { return }
        let resolved: URL
        switch Paths.linkDestination(link, relativeTo: url) {
        case .invalid:
            return linkWarning(L("不支持此链接", "Unsupported link"), address: link)
        case .remoteFile:
            return linkWarning(L("无法直接打开远程文件链接", "Remote file links can’t be opened directly"), address: link)
        case .blocked:
            return linkWarning(L("已出于安全考虑拦截此链接", "Link blocked for safety"), address: link)
        case .system(let target):
            return openExternal(target, address: link, confirm: false)
        case .confirm(let target):
            return openExternal(target, address: link, confirm: true)
        case .reveal(let file):
            return openAttachment(file, address: link)
        case .document(let file):
            resolved = file
        }
        let fragment = Paths.fragment(link)
        if Paths.same(resolved, url) {
            navigate(fragment ?? "", recording: true)
            return
        }
        record()
        if let here = active.place { library.remember(here) }
        active.follow = false
        active.place = Place(ref: Reference(resolved))
        updateTabNames()
        active.resetImageAccess()
        activate(active, force: true, fragment: fragment)
    }
    func showImageSites(_ site: RemoteImageSite? = nil) {
        guard doc != nil else { return }
        focusedImageSite = site
        imagePanel = true
    }
    func setImageAccess(_ sites: Set<RemoteImageSite>, for revision: UUID) {
        guard doc?.revision == revision else { return }
        objectWillChange.send()
        active.imageSites = sites
        render()
    }
    func notify(
        _ value: String, tone: Notice.Tone = .info, editorAction: Notice.EditorAction? = nil,
        findTerm: String? = nil, linkAddress: String? = nil
    ) {
        let next = Notice(text: value, tone: tone, editorAction: editorAction, findTerm: findTerm, linkAddress: linkAddress,
                          atTop: tone == .success && reader.selectionNearBottom)
        notice = next
        hide?.cancel()
        if let window, window.isKeyWindow {
            NSAccessibility.post(
                element: window, notification: .announcementRequested,
                userInfo: [.announcement: value, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
        }
        guard editorAction == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            guard self?.notice?.id == next.id else { return }
            self?.notice = nil
        }
        hide = work
        DispatchQueue.main.asyncAfter(deadline: .now() + next.duration, execute: work)
    }
    func copied(_ ok: Bool, kind: ReadingView.CopyKind) {
        notify(ok ? kind.confirmation : L("无法复制", "Copy failed"), tone: ok ? .success : .warning)
    }
    func finishCopy() {
        if streamCopyPercent != nil { streamCopyPercent = nil }
        copying = false
        applyIfReady()
    }
    func copy(_ text: String, kind: ReadingView.CopyKind = .text) {
        if text.utf8.count > 262144 {
            Transfer.shared.start(self, kind: kind) { text }
            return
        }
        Transfer.shared.cancel()
        let p = Transfer.shared.pasteboard
        p.clearContents()
        copied(p.setString(text, forType: .string), kind: kind)
    }
}

extension Desk {
    private static let streamLane = WorkLane(limit: 2, qos: .utility)

    func disableOutlineCache() {
        guard let stream, let job = stream.indexJob else { return }
        job.cancel()
        stream.index = StreamOutline()
        startStreamOutline(stream)
    }

    private func startStreamOutline(_ document: StreamDocument) {
        let op = BlockOperation()
        let cache = library.remembersReading ? StreamDocument.cacheDirectory : nil
        document.indexJob = op
        refreshOutline()
        op.addExecutionBlock { [weak self, weak op, input = document.input, lease = active.lease] in
            guard let op else { return }
            defer { withExtendedLifetime(lease) {} }
            do {
                try StreamOutline.scan(input.url, stamp: input.stamp, cache: cache, cancelled: { op.isCancelled }) { batch in
                    DispatchQueue.main.async { [weak self] in
                        guard let self, let stream = self.stream, stream.indexJob === op, !op.isCancelled else { return }
                        stream.index.append(batch)
                        self.refreshOutline(keepRows: true)
                        self.updateStreamHeading()
                    }
                }
                DispatchQueue.main.async { [weak self] in
                    guard let self, let stream = self.stream, stream.indexJob === op else { return }
                    stream.indexJob = nil
                    self.objectWillChange.send()
                }
            } catch {
                DispatchQueue.main.async { [weak self] in
                    guard let self, let stream = self.stream, stream.indexJob === op, !op.isCancelled else { return }
                    stream.indexJob = nil
                    stream.index = StreamOutline()
                    self.refreshOutline()
                    self.notify(L("无法读取文件", "Cannot read file"), tone: .warning)
                }
            }
        }
        Self.streamLane.submit(op)
    }

    private func updateStreamHeading() {
        guard let stream, let byte = stream.viewer?.visibleByte, let first = headings.first else { return }
        let current = first.block <= byte ? headings.floorIndex(byte) { $0.block } : nil
        headingIndex = current
        if displayedHeading != current { displayedHeading = current }
    }

    private func searchStream(_ document: StreamDocument, jump: Bool, keep: Bool, refining: Bool) {
        document.matches = StreamMatches()
        if jump || keep { document.preferredHit = nil }
        document.percent = 0
        document.viewer?.show(nil, index: -1, jump: false)
        guard find, !query.isEmpty else { return }
        let initial = active.place?.anchor
        document.restoredIndex = keep ? active.match : nil
        let op = BlockOperation()
        searchJob = op
        searching = true
        match = 0
        op.addExecutionBlock { [weak self, weak op, input = document.input, query, exact, lease = active.lease] in
            guard let op else { return }
            defer { withExtendedLifetime(lease) {} }
            do {
                try input.search(query, exact: exact, op: op) { batch, percent in
                    DispatchQueue.main.async { [weak self] in
                        guard let self, let stream = self.stream, self.searchJob === op, !op.isCancelled else { return }
                        let first = stream.matches.count == 0
                        stream.matches.append(batch)
                        stream.percent = percent
                        self.objectWillChange.send()
                        guard self.resultCount > 0 else { return }
                        if let index = stream.restoredIndex, index < self.resultCount || percent == 100 {
                            self.match = min(index, self.resultCount - 1)
                            self.active.match = self.match
                            stream.restoredIndex = nil
                            stream.viewer?.show(stream.matches, index: self.match, jump: false)
                        }
                        if percent == 100, let target = stream.preferredHit,
                           let index = stream.matches.nearest(page: target.page, offset: target.offset) {
                            self.match = index
                            self.active.match = index
                            stream.preferredHit = nil
                            stream.viewer?.show(stream.matches, index: index, jump: false)
                        }
                        if self.queuedSteps != 0, percent == 100 || (0..<self.resultCount).contains(self.match + self.queuedSteps) {
                            let steps = self.queuedSteps
                            self.queuedSteps = 0
                            if percent == 100 { self.searching = false }
                            self.next(steps)
                        } else if first && jump && initial == self.active.place?.anchor {
                            if !refining || self.previewAnchor == nil || self.previewAnchor != initial { self.recordSearchOrigin() }
                            self.active.match = 0
                            stream.viewer?.show(stream.matches, index: 0, jump: true)
                            if refining { self.previewAnchor = self.active.place?.anchor }
                        }
                    }
                }
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.searchJob === op else { return }
                    self.searching = false
                    self.searchJob = nil
                }
            } catch {
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.searchJob === op, !op.isCancelled else { return }
                    self.searchJob = nil
                    self.searching = false
                    self.stream?.matches = StreamMatches()
                    self.stream?.viewer?.show(nil, index: -1, jump: false)
                    self.notify(L("无法读取文件", "Cannot read file"), tone: .warning)
                }
            }
        }
        pendingSearch = Self.streamLane.schedule(op, after: 0.15)
    }
}
