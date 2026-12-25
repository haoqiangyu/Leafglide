import ReaderCore
import SwiftUI

extension Tab {
    var hasJumpHistory: Bool { place != nil && (!back.isEmpty || !forward.isEmpty) }
}

extension Desk {
    func openGlobalSearch() {
        if canSearchGlobally { presentNavigation(.global) }
    }
    func openTabSearch() {
        if tabs.count > 1 { presentNavigation(.tabs) }
    }
    func openRecentSearch() {
        if library.hasRecentFiles { presentNavigation(.recent) }
    }
    func openJumpHistory(_ filter: JumpSession.HistoryFilter = .all) {
        guard active.hasJumpHistory, (window?.firstResponder as? NSTextView)?.hasMarkedText() != true else { return }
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

enum NavigationMovement {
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

final class JumpSession: ObservableObject {
    private static let lane = WorkLane(limit: 1)
    private weak var desk: Desk?
    enum Scope { case tabs, recent, history, global }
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
    private var pendingMoves = [NavigationMovement]()
    private var pendingChoice = false
    @Published private(set) var exact = false
    private(set) var query = ""
    // A different query or revision can yield the same row count and
    // indices. A cell rendered for the previous publication is still stale.
    @Published private(set) var result: JumpQuery? = .all {
        didSet { listVersion &+= 1 }
    }
    var selection = 0
    var current: Desk? {
        guard let desk, desk.jump === self, desk.active.id == tab else { return nil }
        return desk
    }
    // An empty observable value keeps the window's native scroll container
    // attached without keeping any dismissed session alive.
    static let inactive = JumpSession()
    private init() {
        scope = .tabs
        tab = UUID()
        origin = nil
    }

    init(_ desk: Desk, scope: Scope) {
        self.desk = desk
        tab = desk.active.id
        self.scope = scope
        switch scope {
        case .global: break
        case .history:
            history = HistoryDestination.list(desk.active, document: desk.doc)
            filteredHistory = history
            historyVersion = desk.active.historyVersion
        case .recent:
            recentURLs = desk.library.searchableFiles.map(\.url)
            parents = Paths.tabParents(recentURLs)
        case .tabs:
            rows = desk.tabLabels
            selection = rows.firstIndex { $0.id == desk.active.id } ?? 0
        }
        origin = desk.jump?.origin ?? NavigationFocus(desk)
    }
    var count: Int {
        switch result {
        case .all:
            switch scope {
            case .global: return 0
            case .history: return filteredHistory.count
            case .recent: return recentURLs.count
            case .tabs: return rows.count
            }
        case .matches(let indices): return indices.count
        default: return 0
        }
    }
    var status: String {
        if result == nil { return L("正在查找…", "Searching…") }
        if scope == .history { return L("没有匹配的跳转位置", "No matching locations") }
        return switchingTabs ? L("没有匹配的标签页", "No matching tabs")
            : L("没有匹配的最近文件", "No matching recent files")
    }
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
        if scope == .global { desk?.folder.matches.reset() }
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
        let urls = desk.library.searchableFiles.map(\.url)
        guard urls != recentURLs else { return }
        let selected = searching ? nil : recentResult(selection)?.url
        recentURLs = urls
        parents = Paths.tabParents(urls)
        result = nil
        if urls.isEmpty { return dismiss() }
        // Discard any in-flight Return on reorder, rename or removal.
        resolve(query, target: selected.flatMap { urls.firstIndex(of: $0) })
    }
    func refreshHistory(_ doc: Snapshot) {
        guard scope == .history, let desk = current else { return }
        guard historyVersion == desk.active.historyVersion else { return dismiss() }
        let index = searching ? nil : resultIndex(selection)
        history = HistoryDestination.list(desk.active, document: doc)
        result = nil
        resolve(query, target: index)
    }
    func toggleCase() {
        guard (field?.currentEditor() as? NSTextView)?.hasMarkedText() != true else { return }
        update(query, exact: !exact)
    }
    func update(_ input: String, exact: Bool? = nil) {
        guard current != nil, query != input || (exact ?? self.exact) != self.exact else { return }
        if let exact { self.exact = exact }
        if scope == .global {
            query = input
            refreshGlobalSearch()
        } else {
            resolve(input, target: nil)
        }
    }
    func refreshGlobalSearch() {
        guard scope == .global, let desk = current else { return }
        desk.folder.matches.search(in: desk, text: query, matchCase: exact)
    }
    private func resolve(_ input: String, target: Int?) {
        guard current != nil else { return }
        query = input
        job?.cancel()
        job = nil
        pendingChoice = false
        pendingMoves = []
        selection = 0
        if scope == .history { filteredHistory = locations }
        if input.isEmpty {
            switch scope {
            case .global: return
            case .history, .recent: selection = target ?? 0
            case .tabs: selection = rows.firstIndex { $0.id == tab } ?? 0
            }
            result = .all
            return
        }
        let searchHistory = scope == .history
        let locations = filteredHistory
        let urls: [URL?] = scope == .recent ? recentURLs : rows.map(\.url)
        let start = L("起始页", "Start")
        let op = BlockOperation()
        job = op
        // Keep fast searches from tearing down and rebuilding the list between keystrokes.
        // The old rows are inert until the current operation publishes its indices.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.09) { [weak self, weak op] in
            guard let self, let op, self.job === op, self.current != nil else { return }
            self.result = nil
        }
        op.addExecutionBlock { [weak op, weak self, exact] in
            guard let op, !op.isCancelled else { return }
            let match: JumpQuery
            do {
                if searchHistory {
                    match = try HistoryDestination.search(input, rows: locations, exact: exact) { op.isCancelled }
                } else {
                    match = try JumpQuery.resolveTabs(input, urls: urls, start: start, exact: exact) { op.isCancelled }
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
    func navigate(_ movement: NavigationMovement) {
        guard current != nil, !pendingChoice else { return }
        if scope == .global {
            current?.folder.matches.navigate(movement)
            return
        }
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
        if scope == .global { return desk.submitFolderMatch() }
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
            guard let entry = recentResult(selection) else { return }
            dismiss(restore: true)
            if let ref = desk.library.recent.first(where: { $0.url == entry.url }) {
                app.recent(ref, in: desk)
            } else if let folder = desk.library.recentFolders.first(where: { $0.visits.contains { $0.url == entry.url } }) {
                app.recentFolder(folder.root.url, in: desk, selecting: entry.url)
            }
            return
        }
        guard let row = tabResult(selection), let dest = desk.tabs.first(where: { $0.id == row.label.id })
        else { return }
        dismiss(restore: dest === desk.active)
        desk.activate(dest)
    }
}
