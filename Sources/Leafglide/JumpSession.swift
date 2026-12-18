import ReaderCore
import SwiftUI

extension Desk {
    func openJump() {
        if doc != nil { presentNavigation(.headings) }
    }
    func openTabSearch() {
        if tabs.count > 1 { presentNavigation(.tabs) }
    }
    func openRecentSearch() {
        if !library.recent.isEmpty { presentNavigation(.recent) }
    }
    var hasJumpHistory: Bool { active.place != nil && (!active.back.isEmpty || !active.forward.isEmpty) }
    func openJumpHistory(_ filter: JumpSession.HistoryFilter = .all) {
        guard hasJumpHistory, (window?.firstResponder as? NSTextView)?.hasMarkedText() != true else { return }
        presentNavigation(.history)
        jump?.filterHistory(filter)
    }
    private func presentNavigation(_ scope: JumpSession.Scope) {
        guard (window?.firstResponder as? NSTextView)?.hasMarkedText() != true else { return }
        if let jump, jump.scope == scope { return jump.focus() }
        let next = JumpSession(self, scope: scope)
        jump?.retire()
        settings = false
        jump = next
    }
}

final class JumpSession: ObservableObject {
    private static let lane = WorkLane(limit: 1)
    private weak var desk: Desk?
    private var revision: UUID?
    enum Scope { case headings, tabs, recent, history }
    let scope: Scope
    var switchingTabs: Bool { scope == .tabs }
    // Store no bookmark or document data. Resolve the current reference only
    // on explicit activation, after checking that the URL is still listed.
    private var recentURLs = [URL]()
    private var parents = [URL: String]()
    private(set) var listVersion = 0
    private var rows = [TabLabel]()
    private var history = [HistoryDestination]()
    private var historyVersion: UInt = 0
    enum HistoryFilter: CaseIterable { case all, back, forward }
    private(set) var historyFilter: HistoryFilter = .all
    var showsDirections: Bool {
        scope == .history && history.first?.back == true && history.last?.back == false
    }
    var pageSize: Int { showsDirections ? 6 : 7 }
    func filterHistory(_ filter: HistoryFilter) {
        guard scope == .history, showsDirections, historyFilter != filter,
            (field?.currentEditor() as? NSTextView)?.hasMarkedText() != true else { return }
        historyFilter = filter
        result = nil
        resolve(query, target: nil)
    }
    private var locations: [HistoryDestination] {
        guard historyFilter != .all else { return history }
        return history.filter { $0.back == (historyFilter == .back) }
    }
    private let tab: UUID
    let origin: NavigationFocus?
    private var job: BlockOperation?
    weak var field: JumpField?
    weak var table: JumpTable?
    var searching: Bool { job != nil }
    enum Movement {
        case first, last, shift(Int)
        func apply(to index: Int, count: Int) -> Int {
            guard count > 0 else { return 0 }
            switch self {
            case .first: return 0
            case .last: return count - 1
            case .shift(let delta): return min(count - 1, max(0, index + delta))
            }
        }
    }
    private var pendingMoves = [Movement]()
    private var pendingChoice = false
    private(set) var query = ""
    // A different query or revision can yield the same row count and
    // indices. A cell rendered for the previous publication is still stale.
    @Published private(set) var result: JumpQuery? = .all {
        didSet {
            listVersion &+= 1
            if result == nil { highlights = HeadingHighlights() }
        }
    }
    private(set) var highlights = HeadingHighlights()
    var selection = 0
    var current: Desk? {
        guard let desk, desk.jump === self, desk.active.id == tab,
            scope != .headings || desk.doc?.revision == revision
        else {
            return nil
        }
        return desk
    }
    // An empty observable value keeps the window's native scroll container
    // attached without keeping any dismissed session alive.
    static let inactive = JumpSession()
    private init() {
        scope = .headings
        tab = UUID()
        origin = nil
    }

    init(_ desk: Desk, scope: Scope) {
        self.desk = desk
        tab = desk.active.id
        self.scope = scope
        switch scope {
        case .history:
            history = HistoryDestination.list(desk.active, document: desk.doc)
            filteredHistory = history
            historyVersion = desk.active.historyVersion
        case .recent:
            recentURLs = desk.library.recent.map(\.url)
            parents = Paths.tabParents(recentURLs)
        case .tabs:
            rows = desk.tabLabels
            selection = rows.firstIndex { $0.id == desk.active.id } ?? 0
        case .headings:
            revision = desk.doc?.revision
            selection = desk.headingIndex ?? 0
        }
        origin = desk.jump?.origin ?? NavigationFocus(desk)
    }
    var count: Int {
        switch result {
        case .all:
            switch scope {
            case .history: return filteredHistory.count
            case .recent: return recentURLs.count
            case .tabs: return rows.count
            case .headings: return current?.doc?.headings.count ?? 0
            }
        case .matches(let indices): return indices.count
        case .line: return 1
        default: return 0
        }
    }
    var status: String {
        if scope != .headings {
            if result == nil { return L("正在查找…", "Searching…") }
            if scope == .history { return L("没有匹配的跳转位置", "No matching locations") }
            return switchingTabs ? L("没有匹配的标签页", "No matching tabs")
                : L("没有匹配的最近文件", "No matching recent files")
        }
        guard let doc = current?.doc else { return "" }
        switch result {
        case .none: return L("正在查找…", "Searching…")
        case .invalidLine:
            return L(
                "请输入 1 至 \(doc.source.lineBytes.count) 的行号",
                "Enter a line from 1 to \(doc.source.lineBytes.count)")
        case .all where doc.headings.isEmpty:
            return L("没有标题，可输入 :行号 跳转到源码", "No headings. Enter :line to go to source.")
        default: return L("没有匹配的标题", "No matching headings")
        }
    }
    func headingIndex(_ row: Int) -> Int? { scope == .headings ? resultIndex(row) : nil }
    private var filteredHistory = [HistoryDestination]()
    func historyResult(_ row: Int) -> HistoryDestination? {
        guard scope == .history, let i = resultIndex(row), filteredHistory.indices.contains(i) else { return nil }
        return filteredHistory[i]
    }
    func recentResult(_ row: Int) -> (url: URL, parent: String?)? {
        guard scope == .recent, let i = resultIndex(row), recentURLs.indices.contains(i) else { return nil }
        let url = recentURLs[i]
        return (url, parents[url])
    }
    func tabResult(_ row: Int) -> (label: TabLabel, position: Int)? {
        guard switchingTabs, let i = resultIndex(row), rows.indices.contains(i) else { return nil }
        return (rows[i], i + 1)
    }
    private func resultIndex(_ row: Int) -> Int? {
        guard row >= 0, row < count else { return nil }
        switch result {
        case .all: return row
        case .matches(let indices): return indices[row]
        default: return nil
        }
    }
    func focus() {
        guard let field, let window = field.window, current != nil else { return }
        window.makeFirstResponder(field)
        field.selectText(nil)
    }
    func dismiss(restore: Bool = true) {
        guard let desk, desk.jump === self else { return }
        retire()
        desk.jump = nil
        if restore && desk.active.id == tab && origin?.restore(in: desk) == true { return }
        desk.reader.takeFocus()
    }
    fileprivate func retire() {
        job?.cancel()
        job = nil
        // A disappearing view may outlive the overlay. Release all search
        // data immediately, including large hit lists and recent file paths.
        pendingChoice = false
        pendingMoves = []
        query = ""
        recentURLs = []
        parents = [:]
        rows = []
        history = []
        filteredHistory = []
        result = nil
    }
    var selectedHeadingID: String? {
        guard !searching, let i = headingIndex(selection), let doc = current?.doc else { return nil }
        return doc.headings[i].id
    }
    // Keep the native editor (including marked text) alive on an external
    // save. No pending Return or result index may cross the revision boundary.
    func refreshTabs() {
        guard switchingTabs, let desk = current else { return }
        guard desk.tabs.count > 1 else { return dismiss() }
        // A close or rename invalidates pending Return and every old row index.
        result = nil
        rows = desk.tabLabels
        resolve(query, target: nil)
    }
    func refreshRecent() {
        guard scope == .recent, let desk = current else { return }
        let urls = desk.library.recent.map(\.url)
        guard urls != recentURLs else { return }
        let selected = searching ? nil : recentResult(selection)?.url
        recentURLs = urls
        parents = Paths.tabParents(urls)
        result = nil
        if urls.isEmpty { return dismiss() }
        // Discard any in-flight Return on reorder, rename or removal.
        resolve(query, target: selected.flatMap { urls.firstIndex(of: $0) })
    }
    func refresh(_ doc: Snapshot, headingIndex: Int?) {
        if scope == .history, let desk = current {
            guard historyVersion == desk.active.historyVersion else { return dismiss() }
            let index = searching ? nil : resultIndex(selection)
            history = HistoryDestination.list(desk.active, document: doc)
            result = nil
            resolve(query, target: index)
            return
        }
        guard scope == .headings else { return }
        result = nil
        revision = doc.revision
        resolve(query, target: headingIndex)
    }
    func update(_ input: String) {
        if query != input { resolve(input, target: nil) }
    }
    private func resolve(_ input: String, target: Int?) {
        guard let d = current else { return }
        query = input
        job?.cancel()
        job = nil
        pendingChoice = false
        pendingMoves = []
        selection = 0
        if scope == .history { filteredHistory = locations }
        if input.isEmpty {
            highlights = HeadingHighlights()
            switch scope {
            case .history, .recent: selection = target ?? 0
            case .tabs: selection = rows.firstIndex { $0.id == tab } ?? 0
            case .headings: selection = target ?? d.headingIndex ?? 0
            }
            result = .all
            return
        }
        // Workers receive only labels, URLs or headings, never the open
        // tabs, rendered views, document body or line index.
        let searchFiles = scope != .headings
        let locations = filteredHistory
        let urls: [URL?] = scope == .recent ? recentURLs : rows.map(\.url)
        let start = L("起始页", "Start")
        let headings = searchFiles ? [] : (d.doc?.headings ?? [])
        let lines = searchFiles ? 0 : (d.doc?.source.lineBytes.count ?? 0)
        let op = BlockOperation()
        job = op
        // Keep fast searches from tearing down and rebuilding the list between keystrokes.
        // The old rows are inert until the current operation publishes its indices.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.09) { [weak self, weak op] in
            guard let self, let op, self.job === op, self.current != nil else { return }
            self.result = nil
        }
        op.addExecutionBlock { [weak op, weak self] in
            guard let op, !op.isCancelled else { return }
            let match: JumpQuery
            let ranges: HeadingHighlights
            do {
                if !locations.isEmpty {
                    match = try HistoryDestination.search(input, rows: locations) { op.isCancelled }
                    ranges = HeadingHighlights()
                } else if searchFiles {
                    match = try JumpQuery.resolveTabs(input, urls: urls, start: start) { op.isCancelled }
                    ranges = HeadingHighlights()
                } else {
                    (match, ranges) = try HeadingHighlights.resolve(input, headings: headings, lines: lines) { op.isCancelled }
                }
            } catch { return }
            DispatchQueue.main.async { [weak op, weak self] in
                guard let self, let op, self.job === op, self.current != nil else { return }
                self.job = nil
                if let target, case .matches(let indices) = match, !indices.isEmpty {
                    if self.scope == .recent {
                        // Results are ranked by name, then by path, not sorted by index.
                        self.selection = indices.firstIndex(of: target) ?? 0
                    } else {
                        let row = indices.floorIndex(target)
                        self.selection = indices[row] == target ? row : 0
                    }
                } else if case .all = match {
                    self.selection = target ?? 0
                } else {
                    self.selection = 0
                }
                self.highlights = ranges
                self.result = match
                for movement in self.pendingMoves {
                    self.selection = movement.apply(to: self.selection, count: self.count)
                }
                self.pendingMoves = []
                if self.pendingChoice { self.choose() }
            }
        }
        Self.lane.submit(op)
    }
    func navigate(_ movement: Movement) {
        guard current != nil, !pendingChoice else { return }
        if searching {
            // Clamp each key against the incoming list, never the old rows.
            // Home and End supersede all earlier movement.
            switch movement {
            case .first, .last: pendingMoves.removeAll(keepingCapacity: true)
            case .shift: break
            }
            pendingMoves.append(movement)
        } else {
            move(movement.apply(to: selection, count: count))
        }
    }
    func move(_ index: Int) {
        guard !searching, count > 0 else { return }
        selection = min(count - 1, max(0, index))
        table?.reveal(selection)
    }
    func choose() {
        guard let desk = current else { return }
        if job != nil {
            pendingChoice = true
            return
        }
        pendingChoice = false
        if scope == .history {
            guard historyVersion == desk.active.historyVersion else { return dismiss() }
            guard let target = historyResult(selection) else { return }
            dismiss(restore: false)
            desk.history(target.back, steps: target.steps)
            return
        }
        if scope == .recent {
            guard let entry = recentResult(selection),
                let ref = desk.library.recent.first(where: { $0.url == entry.url }) else { return }
            dismiss(restore: true)
            app.recent(ref, in: desk)
            return
        }
        if switchingTabs {
            guard let row = tabResult(selection), let dest = desk.tabs.first(where: { $0.id == row.label.id })
            else { return }
            dismiss(restore: dest === desk.active)
            desk.activate(dest)
            return
        }
        guard let doc = desk.doc else { return }
        if case .line(let number) = result, doc.source.lineOffsets.indices.contains(number) {
            dismiss(restore: false)
            if !desk.source || !desk.alreadyAt(doc.source.lineOffsets[number], headingStart: true) { desk.record() }
            if !desk.source { desk.toggleMode() }
            // Entering source may commit an external save held behind a selection.
            guard let fresh = desk.doc, fresh.source.lineOffsets.indices.contains(number) else {
                desk.notify(L("文档已更改，找不到该行", "The document changed and that line is no longer available"))
                return
            }
            desk.reader.jump(to: fresh.source.lineOffsets[number])
            desk.reader.takeFocus()
        } else if let index = headingIndex(selection) {
            dismiss(restore: false)
            desk.visit(doc.headings[index])
        }
    }
}
