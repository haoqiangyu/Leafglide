import ReaderCore
import ReaderMarks
import ReaderRendering
import SwiftUI

enum FolderWindow: String, Codable {
    case current, new

    var title: String {
        switch self {
        case .current: return L("当前窗口", "Current window")
        case .new: return L("新窗口", "New window")
        }
    }
}

struct Options: Codable, Equatable {
    // Absent in older preferences. A nil destination asks on every open.
    var folderWindow: FolderWindow?
    var size = 16.0, spacing = 1.6, width = 800.0
    // Older archives stored 800 even when the user never chose a width.
    // Keep explicit custom widths and remember the last one across toggles.
    var fitWidth: Bool?
    var fullWidth: Bool {
        get { fitWidth ?? (width == 800 || width == 0) }
        set {
            if width == 0 { width = 800 }
            fitWidth = newValue
        }
    }
    var theme = 0, language = 0
    var font = ""
    private var folderTextFiles: Bool?
    var includeTXT: Bool {
        get { folderTextFiles ?? false }
        set { folderTextFiles = newValue }
    }
    var wrap = false, preserve = false, hidden = false
    // Preferences saved before the selection toolbar have no value here.
    private var selectionTools: Bool?
    var showSelectionToolbar: Bool {
        get { selectionTools ?? true }
        set { selectionTools = newValue }
    }
    // Existing preferences only have the HTTPS switch. No old value can
    // opt a user into cleartext traffic. Per-document grants are never saved.
    private var remote: Bool?
    private var savedImagePolicy: RemoteImagePolicy?
    var imagePolicy: RemoteImagePolicy {
        get { savedImagePolicy ?? RemoteImagePolicy(mode: remote == true ? .allHTTPS : .manual) }
        set { savedImagePolicy = newValue; remote = nil }
    }
}
// Keep bookmarks in the recent list and open sessions only. The reading
// history needs no access grants and never stores a second copy of an anchor.
private struct ReadingRecord: Codable {
    var path: String
    var source: Bool
    var folds: Set<Int>
    var percent: Int?
}
struct Session: Codable {
    var places: [Place]
    var active: Int
    var folder: Reference?
    var sidebar: Bool
    // Blank tabs have no URL. Preserve just the selected start page so
    // reopening a window does not implicitly open a background document.
    var startPage: Int? = nil
}
enum LaunchMode: String, Codable {
    case resume, start, noHistory
}
private struct Archive: Codable {
    var schema = 1
    var launchMode: LaunchMode?
    var editor: ExternalEditor?
    var recent = [Reference]()
    var folders: [RecentFolder]? = []

    // v1 only associated files with a folder in restored windows. Don't
    // guess a project for other files based solely on their parent directory.
    mutating func migrateFolders() {
        guard folders == nil else { return }
        folders = []
        var members = Set<String>()
        for window in windows where (folders?.count ?? 0) < 30 {
            guard let root = window.folder else { continue }
            var history = RecentFolder(root)
            guard folders?.contains(where: { $0.id == history.id }) == false else { continue }
            history.snapshot(window.places, active: window.startPage == nil ? window.active : nil)
            let paths = Set(history.tabs.map { Paths.displayPath($0.ref.url) })
            history.note(recent.reversed().filter { paths.contains(Paths.displayPath($0.url)) })
            members.formUnion(paths)
            folders?.append(history)
        }
        recent.removeAll { members.contains(Paths.displayPath($0.url)) }
    }

    var permissions = [Reference]()
    var positions = [String: ReaderCore.Anchor]()
    var windows = [Session]()
    // Newest first. Older v1 archives contain just the positions dictionary.
    var reading: [ReadingRecord]? = []
    static let capacity = 300

    mutating func applyLaunchMode() {
        if (launchMode ?? .resume) != .resume { windows = [] }
        if launchMode == .noHistory {
            recent = []
            folders = []
            reading = []
            positions = [:]
        }
    }

    // A bookmark can return /private/var/... for a file opened as /var/...
    // Standardize the lookup key only. Keep the actual URL and grant intact.
    static func key(_ url: URL) -> String {
        url.standardizedFileURL.path
    }

    mutating func restoreOrder() {
        var seen = Set<String>()
        var order = [ReadingRecord]()
        for item in reading ?? [] where order.count < Self.capacity {
            if positions[item.path] != nil && seen.insert(item.path).inserted { order.append(item) }
        }
        if order.count < min(Self.capacity, positions.count) {
            let legacy = recent.map { $0.url.path } + positions.keys.sorted()
            for path in legacy where order.count < Self.capacity {
                if positions[path] != nil && seen.insert(path).inserted {
                    order.append(ReadingRecord(path: path, source: false, folds: [], percent: nil))
                }
            }
        }
        var normalized = [String: ReaderCore.Anchor]()
        reading = order.compactMap { item in
            guard let anchor = positions[item.path] else { return nil }
            var record = item
            record.path = Self.key(URL(fileURLWithPath: item.path, isDirectory: false))
            guard normalized[record.path] == nil else { return nil }
            normalized[record.path] = anchor
            return record
        }
        positions = normalized
    }
}

final class Library: ObservableObject {
    static let shared = Library()
    private let file: URL
    lazy var markStore: MarkStore = {
        #if LEAF_BENCH
        return MarkStore(file: file.deletingPathExtension().appendingPathExtension("marks.sqlite"))
        #else
        return MarkStore(file: file.deletingLastPathComponent().appendingPathComponent("marks-v1.sqlite"))
        #endif
    }()
    var confirmedPrivateMarks = false
    private var canSave = true
    private var data: Archive
    private var saving: DispatchWorkItem?
    private var saveDeadline = DispatchTime.now()
    private let writes = DispatchQueue(label: "app.leafglide.session", qos: .utility)
    enum PreferenceSave { case ready, saving, failed }
    @Published private(set) var launchSave = PreferenceSave.ready
    @Published private(set) var editorSave = PreferenceSave.ready
    var canSavePreferences: Bool { canSave }
    var launchMode: LaunchMode { data.launchMode ?? .resume }
    var remembersReading: Bool { launchMode != .noHistory }
    var restoring: [Session] { data.windows }
    private(set) var recentRevision: UInt64 = 0
    var recent: [Reference] { data.recent }
    var recentFolders: [RecentFolder] { data.folders ?? [] }
    var hasRecent: Bool { !recent.isEmpty || !recentFolders.isEmpty }
    var hasRecentFiles: Bool { !recent.isEmpty || recentFolders.contains { !$0.visits.isEmpty } }
    // The file picker searches both sections. A matching standalone entry
    // takes priority when the same document has also been opened on its own.
    var searchableFiles: [Reference] {
        var seen = Set(recent.map { Paths.displayPath($0.url) })
        return recent + recentFolders.flatMap(\.visits).filter { seen.insert(Paths.displayPath($0.url)).inserted }
    }
    func recentFile(at url: URL) -> Reference? {
        if let ref = recent.first(where: { $0.url == url }) { return ref }
        return recentFolders.lazy.flatMap(\.visits).first { $0.url == url }
    }
    var editor: ExternalEditor? {
        get { data.editor }
        set {
            objectWillChange.send()
            data.editor = newValue
            editorVersion = UUID()
            editorChoice = nil
            menuUpdate?()
            persistEditor()
        }
    }
    func persistEditor() {
        guard canSave else { editorSave = .failed; return }
        editorSave = .saving
        flush(wait: false)
    }
    private(set) var editorVersion = UUID()
    // A selection is provisional until the application has opened successfully.
    // Do not persist this token or let it displace the last working editor.
    var editorChoice: UUID?
    var editorTitle: String {
        guard let name = editor?.name else { return L("用编辑器打开…", "Open in editor…") }
        return L("用 \(name) 打开", "Open in \(name)")
    }
    var grants = [Scope]()
    var menuUpdate: (() -> Void)?
    @Published var options: Options {
        didSet {
            if let bytes = try? JSONEncoder().encode(options) {
                UserDefaults.standard.set(bytes, forKey: "reading")
            }
            if options.language != oldValue.language { menuUpdate?() }
        }
    }
    var language: ReaderLanguage { ReaderLanguage(rawValue: options.language) ?? .system }
    var chinese: Bool { language == .chinese }
    var compactSettings: Bool { chinese || language == .english || language.code == "zh-Hant" }
    // SwiftUI may keep an existing row mounted across theme switches.
    // Resolve the accent when painted, even if no row data has changed.
    private static let readingAccent = Color(nsColor: NSColor(name: nil) { appearance in
        var style = ReadingStyle()
        style.dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return style.greenAccent
    })
    var tint: Color { Self.readingAccent }
    var dark: Bool {
        options.theme == 2
            || (options.theme == 0 && NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua)
    }
    var style: ReadingStyle {
        var s = ReadingStyle()
        s.size = options.size
        s.spacing = options.spacing
        s.width = options.fullWidth ? 0 : options.width
        s.font = options.font
        s.wrap = options.wrap
        s.dark = dark
        s.language = language
        s.imagePolicy = options.imagePolicy
        return s
    }
    init() {
        let path = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Leafglide", isDirectory: true)
        try? FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
        var name = "session-v1.json"
        #if LEAF_BENCH
            if let id = UUID(uuidString: ProcessInfo.processInfo.environment["LEAF_SESSION"] ?? "") {
                name = "benchmark-" + id.uuidString + ".json"
            } else {
                canSave = false
            }
        #endif
        file = path.appendingPathComponent(name)
        data = Archive()
        if canSave && FileManager.default.fileExists(atPath: file.path) {
            do {
                let restored = try JSONDecoder().decode(Archive.self, from: Data(contentsOf: file))
                if restored.schema == 1 {
                    data = restored
                    data.migrateFolders()
                    data.applyLaunchMode()
                    data.restoreOrder()
                } else {
                    // A downgrade must not overwrite a newer installation's state.
                    canSave = false
                }
            } catch {
                // Keep the original until a recovery copy has been written.
                let backup = path.appendingPathComponent("session-recovery-\(UUID().uuidString).json")
                do { try FileManager.default.copyItem(at: file, to: backup) } catch { canSave = false }
            }
        }
        options =
            (try? JSONDecoder().decode(
                Options.self, from: UserDefaults.standard.data(forKey: "reading") ?? Data())) ?? Options()
        for i in data.permissions.indices { grants.append(data.permissions[i].access()) }
    }
    func allow(_ url: URL) {
        // Re-selecting a directory renews a stale or previously denied grant.
        let lease = Scope(url)
        if let i = grants.firstIndex(where: { $0.url == url }) {
            grants.remove(at: i)
            data.permissions.remove(at: i)
        }
        grants.append(lease)
        data.permissions.append(Reference(url))
        if grants.count > 30 {
            grants.removeFirst()
            data.permissions.removeFirst()
        }
        save(preferences: true)
    }
    func revoke() {
        // The file tree holds a separate scope and is saved with the window.
        // Release it too so relaunching cannot silently re-open a forgotten folder.
        for desk in app.desks {
            desk.forgetClosed()
            desk.openingIntent = UUID()
            guard desk.folder.ref != nil else { continue }
            desk.closeFolder()
        }
        data.folders = []
        recentChanged()
        grants = []
        data.permissions = []
        ReadingView.clearCaches()
        SnapshotCache.shared.clear()
        flush(wait: false)
        objectWillChange.send()
    }
    private func recentChanged() {
        recentRevision &+= 1
        for desk in app.desks { desk.jump?.refreshRecent() }
        objectWillChange.send()
        menuUpdate?()
    }
    func moved(_ old: URL, to ref: Reference) {
        if old != ref.url {
            do {
                try markStore.move(old, to: ref.url)
                for desk in app.desks { desk.marks.moved(old, to: ref.url) }
            } catch { app.current?.marks.failed() }
        }
        let previous = Archive.key(old), path = Archive.key(ref.url)
        if previous != path, let anchor = data.positions.removeValue(forKey: previous) {
            data.positions[path] = anchor
            data.reading?.removeAll { $0.path == path }
            if let i = data.reading?.firstIndex(where: { $0.path == previous }) {
                data.reading?[i].path = path
            }
        }
        for i in recentFolders.indices { data.folders?[i].move(old, to: ref) }
        // Do not restore a recent entry that was explicitly cleared.
        if data.recent.contains(where: { $0.url == old }) {
            if old != ref.url { data.recent.removeAll { $0.url == ref.url } }
            if let i = data.recent.firstIndex(where: { $0.url == old }) { data.recent[i] = ref }
        }
        recentChanged()
        save()
    }

    func captureFolder(_ session: Session?) {
        guard remembersReading, let session, let root = session.folder else { return }
        let key = Paths.displayPath(root.url)
        guard let index = recentFolders.firstIndex(where: { $0.id == key }) else { return }
        data.folders?[index].snapshot(session.places, active: session.startPage == nil ? session.active : nil)
    }

    @discardableResult
    func openedFolder(_ root: Reference, previous: URL) -> RecentFolder? {
        guard remembersReading else { return nil }
        let oldID = Paths.displayPath(previous)
        var entry = recentFolders.first { $0.id == oldID } ?? RecentFolder(root)
        entry.renew(root)
        data.folders?.removeAll { $0.id == oldID || $0.id == entry.id }
        data.folders?.insert(entry, at: 0)
        if recentFolders.count > 30 { data.folders?.removeLast() }
        recentChanged()
        save()
        return entry
    }

    func note(_ ref: Reference) { note([ref]) }

    // A batch can contain thousands of dormant tabs. Publish the bounded
    // list once, without resolving bookmarks or opening their contents.
    func note(_ refs: [Reference], in folder: URL? = nil) {
        guard remembersReading, !refs.isEmpty else { return }
        var loose = refs
        if let folder {
            loose = []
            var children = [Reference]()
            for ref in refs {
                if RecentFolder.contains(ref.url, in: folder) { children.append(ref) }
                else { loose.append(ref) }
            }
            if !children.isEmpty, let i = recentFolders.firstIndex(where: { $0.id == Paths.displayPath(folder) }) {
                var entry = recentFolders[i]
                entry.note(children)
                data.folders?.remove(at: i)
                data.folders?.insert(entry, at: 0)
            }
        }
        var seen = Set<String>()
        var ordered = [Reference]()
        for item in loose.suffix(30).reversed() + data.recent {
            if seen.insert(Paths.displayPath(item.url)).inserted { ordered.append(item) }
            if ordered.count == 30 { break }
        }
        data.recent = ordered
        recentChanged()
        save()
    }
    func remove(_ url: URL? = nil) {
        for desk in app.desks { desk.forgetClosed(url) }
        data.folders?.removeAll { url == nil || $0.root.url == url }
        data.recent.removeAll { url == nil || $0.url == url }
        recentChanged()
        save()
    }
    func place(for ref: Reference) -> Place {
        let path = Archive.key(ref.url)
        guard let anchor = data.positions[path] else { return Place(ref: ref) }
        let record = data.reading?.first { $0.path == path }
        return Place(
            ref: ref, anchor: anchor, folds: record?.folds ?? [], source: record?.source ?? false,
            percent: record?.percent.flatMap { (0...100).contains($0) ? $0 : nil })
    }
    func remember(_ place: Place) {
        guard remembersReading, place.anchor != nil else { return }
        storePosition(place)
        if app.desks.contains(where: { $0.active.url == nil }) { objectWillChange.send() }
        save()
    }
    private func storePosition(_ place: Place) {
        guard let anchor = place.anchor else { return }
        let path = Archive.key(place.ref.url)
        data.positions[path] = anchor
        data.reading?.removeAll { $0.path == path }
        data.reading?.insert(
            ReadingRecord(path: path, source: place.source, folds: place.folds, percent: place.percent), at: 0)
        if let count = data.reading?.count, count > Archive.capacity,
            let oldest = data.reading?.removeLast() {
            data.positions.removeValue(forKey: oldest.path)
        }
    }
    func setLaunchMode(_ mode: LaunchMode) {
        guard launchSave != .saving, mode != launchMode || launchSave == .failed else { return }
        guard canSave else {
            launchSave = .failed
            return
        }
        launchSave = .saving
        data.launchMode = mode
        data.applyLaunchMode()
        if !remembersReading {
            for desk in app.desks {
                desk.forgetClosed()
                desk.disableOutlineCache()
            }
            DispatchQueue.global(qos: .utility).async {
                try? FileManager.default.removeItem(at: StreamDocument.cacheDirectory)
            }
            recentChanged()
        }
        // Serialize this change after any pending archive write. Do not wait
        // for disk I/O on the main thread or report success before replacement.
        flush(wait: false, reportLaunchSave: true)
    }
    func save(preferences: Bool = false) {
        guard canSave, remembersReading || preferences else { return }
        saveDeadline = .now() + .milliseconds(650)
        if saving == nil { armSave() }
    }
    // A cancelled asyncAfter item stays in the queue until its deadline.
    // Let only one pending item check how long the reader has been idle.
    private func armSave() {
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.saving = nil
            if DispatchTime.now() < self.saveDeadline {
                self.armSave()
            } else {
                self.flush(wait: false)
            }
        }
        saving = item
        DispatchQueue.main.asyncAfter(deadline: saveDeadline, execute: item)
    }
    func flush(wait: Bool = true, reportLaunchSave: Bool = false) {
        guard canSave else { return }
        saving?.cancel()
        saving = nil
        let top = app.current
        let ordered = (top.map { [$0] } ?? []) + app.desks.filter { $0 !== top }
        // Folder sessions also survive “Show the start page”. A removed
        // entry is never re-created by a delayed save or by closing a window.
        let sessions = ordered.compactMap { desk -> Session? in
            guard launchMode == .resume || (remembersReading && desk.folder.ref != nil) else { return nil }
            return desk.session
        }
        for session in sessions.reversed() { captureFolder(session) }
        data.windows = launchMode == .resume ? sessions : []
        // On quit, a document may never have been switched away from.
        // Keep it resumable even if the restored tab is closed before
        // activation. The frontmost window wins for independent copies.
        if remembersReading && (wait || launchMode == .start) {
            for desk in ordered.reversed() {
                if let place = desk.active.place, place.ref.url == desk.displayedURL {
                    storePosition(place)
                }
            }
        }
        // Capture the value snapshot on the UI thread. Encode and atomically
        // replace it in order. Termination drains any earlier deferred write.
        // Only report writes containing the latest editor preference. A
        // later history write can also recover a failed preference write.
        let savingEditor = editorSave == .ready ? nil : editorVersion
        let report: @MainActor @Sendable (Bool) -> Void = { [weak self] success in
            if let savingEditor, self?.editorVersion == savingEditor {
                let warn = self?.editorSave != .failed && !success && !reportLaunchSave
                self?.editorSave = success ? .ready : .failed
                if warn {
                    app.current?.notify(L("未能保存编辑器设置，可在「通用」中重试",
                        "Editor preference couldn’t be saved. Retry in General."), tone: .warning)
                }
            }
            guard reportLaunchSave else { return }
            self?.launchSave = success ? .ready : .failed
            if !success {
                app.current?.notify(L("启动设置未能写入，旧记录可能仍在磁盘上",
                    "Startup settings could not be saved. Previous history may still be on disk."), tone: .warning)
            }
        }
        let write: @Sendable () -> Void = { [archive = data, file] in
            let success: Bool
            do {
                try JSONEncoder().encode(archive).write(to: file, options: .atomic)
                success = true
            } catch {
                success = false
                NSLog("Leafglide: session write failed")
            }
            if reportLaunchSave || savingEditor != nil { DispatchQueue.main.async { report(success) } }
        }
        if wait { writes.sync(execute: write) } else { writes.async(execute: write) }
    }
    #if LEAF_BENCH
        func removeTemporarySession() throws {
            guard canSave, file.lastPathComponent.hasPrefix("benchmark-") else { return }
            canSave = false
            saving?.cancel()
            try writes.sync {
                // A short run may finish before its first debounced save.
                if FileManager.default.fileExists(atPath: file.path) {
                    try FileManager.default.removeItem(at: file)
                }
            }
        }
    #endif

}

extension ReadingStyle {
    var greenAccent: NSColor {
        dark
            ? NSColor(srgbRed: 0.37, green: 0.86, blue: 0.71, alpha: 1)
            : NSColor(srgbRed: 0.025, green: 0.38, blue: 0.29, alpha: 1)
    }
}
func L(_ zh: String, _ en: ReaderMessage) -> String { Library.shared.language.text(zh, en) }

final class Tab: Identifiable {
    weak var openedFrom: Tab?
    var linkApprovals = Set<LinkApproval>()
    var displayedRevision: UUID? {
        didSet { if oldValue != displayedRevision { linkApprovals.removeAll() } }
    }
    var recentChanges: (url: URL, digest: Data, changes: RevisionChanges)?
    var displayedDigest: Data?
    var hasDisplayed: Bool { displayedRevision != nil }
    var resumeOnAccess = false
    let id = UUID()
    var place: Place?
    var lease: Scope?
    var url: URL? { place?.ref.url }
    var name: String { url?.lastPathComponent ?? L("起始页", "Start") }
    var query = "", exact = false, find = false
    var imageSites = Set<RemoteImageSite>()
    var imageBarHidden = false
    func resetImageAccess() {
        imageSites.removeAll()
        imageBarHidden = false
    }
    var followState: FollowState = .off
    var follow: Bool {
        get { followState.following }
        set { followState = newValue ? .active : .off }
    }
    var findResults = false
    var usedFind = false
    var match = 0
    var matchAnchor: (url: URL, query: String, exact: Bool, anchor: ReaderCore.Anchor)?
    var notes = FootnoteTrail()
    var savedSelection: ReadingSelection?
    var metadataOpen = false
    var headerSelection: ReadingSelection?
    private(set) var historyVersion: UInt = 0
    var back = [Place]() { didSet { historyVersion &+= 1 } }
    var forward = [Place]() { didSet { historyVersion &+= 1 } }
    var folded = Set<String>()
    init(_ place: Place? = nil) { self.place = place }
    init(opening ref: Reference) {
        place = Library.shared.place(for: ref)
        resumeOnAccess = true
    }
}
