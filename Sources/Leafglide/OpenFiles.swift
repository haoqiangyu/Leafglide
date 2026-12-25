import AppKit
import ReaderCore
import os

struct DropFailures {
    let unreadable: Int
    let timedOut: Int
    var unsupported = 0
}

/// A single operation prepares metadata only, never the contents of inactive tabs.
/// File identities belong to this request, not to a long-lived inode cache.
final class OpenBatch: Operation, @unchecked Sendable {
    static let queue: OperationQueue = {
        let q = OperationQueue()
        q.name = "app.leafglide.open"
        q.qualityOfService = .userInitiated
        q.maxConcurrentOperationCount = 1
        return q
    }()
    let urls: [URL]
    private let existing: [URL]
    private(set) var files = [Reference]()
    private(set) var selected: Int?
    private(set) var folder: Reference?
    private(set) var multipleFolders = false
    // Only drag and drop admits unfiltered file providers. Keep explicit
    // Launch Services requests independent from the window's picker policy.
    private(set) var dropFailures: DropFailures?
    private(set) var identities = [URL: Paths.FileID]()
    init(_ urls: [URL], existing: [URL], dropFailures: DropFailures?) {
        self.dropFailures = dropFailures
        self.urls = urls
        self.existing = existing
    }
    override func main() {
        for url in existing {
            if isCancelled { return }
            identities[url] = Paths.FileID(url)
        }
        var unique = [URL]()
        var known = [Paths.FileID: Int]()
        var named = [URL: Int]()
        for url in urls {
            if isCancelled { return }
            autoreleasepool {
                if let index = named[url] {
                    selected = index
                    return
                }
                let access = Scope(url)
                defer { withExtendedLifetime(access) {} }
                if (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                    if let previous = folder {
                        if Paths.same(previous.url, url) { return }
                        multipleFolders = true
                    }
                    folder = Reference(url)
                    return
                }
                if dropFailures != nil && !DocumentPicker.accepts(url) {
                    dropFailures?.unsupported += 1
                    return
                }
                let id = Paths.FileID(url)
                if let id, let index = known[id] {
                    selected = index
                    named[url] = index
                    return
                }
                // Preserve first-seen tab order and last-requested focus
                // without handing thousands of duplicates to the main thread.
                let index = unique.count
                selected = index
                unique.append(url)
                named[url] = index
                if let id {
                    known[id] = index
                    identities[url] = id
                }
            }
        }
        prepareReferences(unique)
    }

    private func prepareReferences(_ urls: [URL]) {
        guard !urls.isEmpty && !isCancelled else { return }
        // Resolve duplicate paths and hard links before preparing bookmarks.
        // Each worker has an independent lease and a private result array.
        let workers = min(4, 1 + (urls.count - 1) / 16)
        func prepare(_ range: Range<Int>) -> [Reference] {
            var result = [Reference]()
            result.reserveCapacity(range.count)
            for i in range {
                if isCancelled { return [] }
                autoreleasepool {
                    let url = urls[i]
                    let lease = Scope(url)
                    withExtendedLifetime(lease) { result.append(Reference(url)) }
                }
            }
            return result
        }
        if workers == 1 {
            files = prepare(urls.indices)
            return
        }
        let groups = OSAllocatedUnfairLock(initialState: Array(repeating: [Reference](), count: workers))
        DispatchQueue.concurrentPerform(iterations: workers) { part in
            let slice = prepare((urls.count * part / workers)..<(urls.count * (part + 1) / workers))
            groups.withLock { $0[part] = slice }
        }
        if !isCancelled { files = groups.withLock { $0.flatMap { $0 } } }
    }
}

extension App {
    // Decide before adding any tabs. A mixed selection stays together and
    // cancelling the sheet leaves both the file tree and the tabs untouched.
    private func chooseFolderWindow(_ folder: Reference, in desk: Desk, completion: @escaping (Desk?) -> Void) {
        if desk.startup { desk.start() }
        let ticket = UUID()
        desk.openingIntent = ticket
        if let destination = desk.library.options.folderWindow {
            completion(destination == .new ? make() : desk)
            return
        }
        guard let window = desk.window else { completion(nil); return }
        let alert = NSAlert()
        alert.messageText = L("在哪里打开此文件夹？", "Where should this folder open?")
        alert.informativeText = folder.url.path
        let empty = desk.folder.ref == nil && !desk.tabs.contains { $0.url != nil }
        let choices: [FolderWindow] = empty ? [.current, .new] : [.new, .current]
        for choice in choices { alert.addButton(withTitle: choice.title) }
        alert.addButton(withTitle: L("取消", "Cancel")).keyEquivalent = "\u{1b}"
        alert.showsSuppressionButton = true
        alert.suppressionButton?.title = L("记住我的选择", "Remember my choice")
        alert.beginSheetModal(for: window) { [weak desk] response in
            guard let desk, self.desks.contains(where: { $0 === desk }), desk.openingIntent == ticket,
                response == .alertFirstButtonReturn || response == .alertSecondButtonReturn
            else { completion(nil); return }
            let choice = choices[response == .alertFirstButtonReturn ? 0 : 1]
            if alert.suppressionButton?.state == .on { desk.library.options.folderWindow = choice }
            completion(choice == .new ? self.make() : desk)
        }
    }

    func open(
        _ input: [URL], in desk: Desk, foreground: Bool = true, dropFailures: DropFailures? = nil,
        completion: (() -> Void)? = nil
    ) {
        let urls = input.filter(\.isFileURL)
        if urls.isEmpty || (urls.count == 1 && foreground && dropFailures == nil) {
            if let url = urls.first { open(url, in: desk) }
            completion?()
            return
        }
        let job = OpenBatch(urls, existing: desks.flatMap { $0.tabs.compactMap(\.url) }, dropFailures: dropFailures)
        let ticket = UUID()
        if foreground { desk.openingIntent = ticket }
        desk.openings.append(job)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak desk, weak job] in
            guard let desk, let job, desk.openings.contains(where: { $0 === job }), !job.isCancelled else {
                return
            }
            desk.preparing = true
        }
        job.completionBlock = { [weak desk, weak job] in
            DispatchQueue.main.async {
                guard let desk, let job else { completion?(); return }
                desk.openings.removeAll { $0 === job }
                if desk.openings.isEmpty && desk.drops.isEmpty { desk.preparing = false }
                guard !job.isCancelled, self.desks.contains(where: { $0 === desk }) else { completion?(); return }
                let focus = foreground && ticket == desk.openingIntent
                if focus, let folder = job.folder {
                    self.chooseFolderWindow(folder, in: desk) { target in
                        if let target { self.commit(job, in: target, focus: true) }
                        completion?()
                    }
                } else {
                    self.commit(job, in: desk, focus: focus)
                    completion?()
                }
            }
        }
        OpenBatch.queue.addOperation(job)
    }

    private func commit(_ job: OpenBatch, in desk: Desk, focus: Bool) {
        // Restore before matching so an explicitly selected file wins and
        // a dormant restored tab is reused instead of opening another copy.
        if focus, let folder = job.folder { desk.openFolder(folder, focus: job.selected == nil) }
        typealias Destination = (desk: Desk, tab: Tab)
        var named = [URL: Destination]()
        var identified = [Paths.FileID: Destination]()
        // Prefer a deliberate local duplicate over another window's copy.
        let owners = focus && job.folder != nil ? [desk] : [desk] + desks.filter { $0 !== desk }
        for owner in owners {
            for tab in owner.tabs {
                guard let url = tab.url else { continue }
                let path = url.standardizedFileURL
                if named[path] == nil { named[path] = (owner, tab) }
                if let id = job.identities[url], identified[id] == nil { identified[id] = (owner, tab) }
            }
        }
        var additions = [Tab]()
        var last: Destination?
        var background = [Reference]()
        for (index, ref) in job.files.enumerated() {
            let path = ref.url.standardizedFileURL
            let id = job.identities[ref.url]
            if let known = named[path] ?? id.flatMap({ identified[$0] }) {
                if known.tab.url == ref.url && ref.bookmark != nil { known.tab.place?.ref = ref }
                if index == job.selected { last = known }
                else if id != nil, let opened = known.tab.place?.ref { background.append(opened) }
            } else {
                let tab = Tab(opening: ref)
                if let root = desk.folder.ref?.url, RecentFolder.contains(ref.url, in: root) {
                    tab.place?.inFolder = true
                }
                additions.append(tab)
                named[path] = (desk, tab)
                if let id { identified[id] = (desk, tab) }
                if index == job.selected { last = (desk, tab) }
                else if id != nil { background.append(ref) }
            }
        }
        if !additions.isEmpty {
            var updated = desk.tabs
            if focus, last?.desk === desk, desk.active.url == nil {
                updated.removeAll { $0 === desk.active }
            }
            updated.append(contentsOf: additions)
            desk.tabs = updated
        }
        // The foreground document joins after a successful load. Other
        // files are already open as tabs but may never need a full parse.
        if focus { desk.library.note(background, in: desk.folder.ref?.url) }
        if focus, let last, let index = job.selected {
            // A drag may complete while the reader is already using another
            // window. Never change that window's document out from under them.
            if last.desk === desk || current === desk {
                if last.desk !== desk { last.desk.window?.makeKeyAndOrderFront(nil) }
                last.desk.open(job.files[index], matching: last.tab)
            }
        }
        // Tab activation clears transient notices, so report skipped items last.
        if focus { desk.reportSkipped(job.dropFailures, multipleFolders: job.multipleFolders) }
        desk.library.save()
    }

    func open(_ url: URL, in desk: Desk) {
        guard url.isFileURL else { return }
        let lease = Scope(url)
        defer { withExtendedLifetime(lease) {} }
        if (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
            let folder = Reference(url)
            chooseFolderWindow(folder, in: desk) { target in
                withExtendedLifetime(lease) { target?.openFolder(folder) }
            }
        } else {
            route(Reference(url), in: desk)
        }
    }

    func recentFolder(_ url: URL, in desk: Desk, selecting file: URL? = nil) {
        guard var entry = desk.library.recentFolders.first(where: { $0.root.url == url }) else { return }
        var resolved = entry.root
        let lease = resolved.access()
        guard (try? resolved.url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else {
            desk.notify(L("无法读取文件夹", "Cannot read folder"), tone: .warning)
            return
        }
        let index = entry.visits.firstIndex { $0.url == file }
        entry.renew(resolved)
        let requested = index.map { entry.visits[$0].url }
        func resume(_ target: Desk?) {
            guard let target, let current = desk.library.recentFolders.first(where: { $0.root.url == url }) else { return }
            withExtendedLifetime(lease) { target.openFolder(current.root, selecting: requested) }
        }
        if let owner = ([desk] + desks).first(where: { $0.folder.ref.map { Paths.displayPath($0.url) } == entry.id }) {
            owner.window?.makeKeyAndOrderFront(nil)
            resume(owner)
        } else {
            chooseFolderWindow(resolved, in: desk, completion: resume)
        }
    }

    func recent(_ reference: Reference, in desk: Desk, restoring: ClosedTab? = nil, fromStart: Bool = false) {
        var ref = reference
        let lease = ref.access()
        defer { withExtendedLifetime(lease) {} }
        if ref.url != reference.url {
            desk.library.moved(reference.url, to: ref)
        }
        route(ref, in: desk, previous: reference.url, restoring: restoring, fromStart: fromStart)
    }

    private func route(
        _ ref: Reference, in desk: Desk, previous: URL? = nil, restoring: ClosedTab? = nil,
        fromStart: Bool = false
    ) {
        os_signpost(.event, log: trace, name: "open_received")
        desk.openingIntent = UUID()
        let owners = [desk] + desks.filter { $0 !== desk }
        let id = Paths.FileID(ref.url)
        let path = ref.url.standardizedFileURL
        for owner in owners {
            if let tab = owner.tabs.first(where: { $0.url == ref.url || (previous != nil && $0.url == previous) })
                ?? owner.tabs.first(where: { tab in
                    guard let url = tab.url else { return false }
                    return url.standardizedFileURL == path
                        || (id != nil && Paths.FileID(url) == id)
                })
            {
                if owner !== desk { owner.window?.makeKeyAndOrderFront(nil) }
                owner.open(ref, matching: tab)
                if fromStart { owner.readFromStart() }
                return
            }
        }
        if let restoring {
            restoring.restore(ref, in: desk)
        } else {
            desk.open(ref, matching: nil)
            if fromStart { desk.readFromStart() }
        }
    }
}

/// Preserve the drag's source order and receiving window independently of
/// the order in which remote item providers finish transferring their URLs.
@MainActor final class DropRequest {
    let id = UUID()
    private static let batchSize = 16
    private static let limit = 256
    private let providers: [NSItemProvider]
    private var slots: [Scope?]
    private weak var owner: Desk?
    private var next = 0
    private var timedOut = 0
    private var loading = [Int: Progress]()
    private let timeout: TimeInterval
    private var watchdog: DispatchSourceTimer?
    private var update: DispatchWorkItem?
    private(set) var completed = 0
    var count: Int { providers.count }

    init(_ providers: [NSItemProvider], timeout: TimeInterval) {
        self.providers = providers
        slots = Array(repeating: nil, count: providers.count)
        self.timeout = timeout
    }

    func start(in desk: Desk) {
        owner = desk
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.setEventHandler { [weak self] in self?.expirePending() }
        timer.schedule(deadline: .now() + timeout)
        timer.resume()
        watchdog = timer
        pump()
    }

    private func pump() {
        // Limit the number of active transfers, including Progress objects
        // and work in other processes. Keep the original drag order in slots.
        // Submit one batch initially. Each reply allows one more batch,
        // up to the in-flight limit, instead of one blocking submission.
        let end = min(count, next + Self.batchSize)
        while next < end && loading.count < Self.limit {
            let i = next
            next += 1
            loading[i] = providers[i].loadObject(ofClass: URL.self) { [weak self] url, _ in
                let access = url.flatMap { $0.isFileURL ? Scope($0) : nil }
                DispatchQueue.main.async { self?.receive(access, at: i) }
            }
        }
    }

    private func expirePending() {
        guard let desk = owner else { return }
        // Discard only requests already attempted. A slow first group must
        // never cause the rest of the user's files to be skipped.
        timedOut += loading.count
        completed += loading.count
        for request in loading.values { request.cancel() }
        loading.removeAll(keepingCapacity: true)
        resume(in: desk)
    }

    private func receive(_ access: Scope?, at index: Int) {
        guard let desk = owner, loading.removeValue(forKey: index) != nil else { return }
        slots[index] = access
        completed += 1
        resume(in: desk)
    }

    private func resume(in desk: Desk) {
        if completed == count { return finish(in: desk) }
        // A stalled provider must not indefinitely withhold completed files.
        watchdog?.schedule(deadline: .now() + timeout)
        pump()
        if desk.preparing && update == nil {
            let work = DispatchWorkItem { [weak self] in
                guard let self, let desk = self.owner else { return }
                self.update = nil
                if desk.preparing { desk.objectWillChange.send() }
            }
            update = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: work)
        }
    }

    func cancel() {
        owner = nil
        watchdog?.cancel()
        watchdog = nil
        update?.cancel()
        update = nil
        for request in loading.values { request.cancel() }
        loading.removeAll()
    }

    private func finish(in desk: Desk) {
        guard owner === desk else { return }
        cancel()
        desk.drops.removeAll { $0 === self }
        guard app.desks.contains(where: { $0 === desk }) else { return }
        let scopes = slots.compactMap { $0 }
        let foreground = id == desk.openingIntent
        let failures = DropFailures(unreadable: count - scopes.count - timedOut, timedOut: timedOut)
        if scopes.isEmpty {
            if foreground { desk.reportSkipped(failures, multipleFolders: false) }
        } else {
            app.open(scopes.map(\.url), in: desk, foreground: foreground, dropFailures: failures) {
                withExtendedLifetime(scopes) {}
            }
        }
        if desk.drops.isEmpty && desk.openings.isEmpty { desk.preparing = false }
        else if desk.preparing { desk.objectWillChange.send() }
    }
}

extension Desk {
    fileprivate func reportSkipped(_ failures: DropFailures?, multipleFolders: Bool) {
        var messages = [String]()
        if let failures {
            let missing = failures.unreadable, expired = failures.timedOut, other = failures.unsupported
            if missing > 0 {
                messages.append(L("有 \(missing) 项无法读取，请从访达重新拖入",
                                  missing == 1 ? "Couldn’t read 1 item. Drag it again from Finder."
                                  : "Couldn’t read \(missing) items. Drag them again from Finder."))
            }
            if expired > 0 {
                messages.append(L("\(expired) 项接收超时，请重新拖入",
                                  expired == 1 ? "1 item timed out. Drag it again."
                                  : "\(expired) items timed out. Drag them again."))
            }
            if other > 0 {
                messages.append(L("已跳过 \(other) 项。支持 Markdown、TXT 和文件夹",
                                  other == 1 ? "Skipped 1 item. Drop Markdown, TXT or folders."
                                  : "Skipped \(other) items. Drop Markdown, TXT or folders."))
            }
        }
        if multipleFolders {
            messages.append(L("每个窗口只显示一个文件夹，已打开最后一个", "One folder per window. Opened the last folder."))
        }
        if !messages.isEmpty { notify(messages.joined(separator: "\n"), tone: .warning) }
    }
}

@MainActor extension Desk {
    var receiving: (done: Int, total: Int)? {
        guard !drops.isEmpty else { return nil }
        return (drops.reduce(0) { $0 + $1.completed }, drops.reduce(0) { $0 + $1.count })
    }
    var preparingMessage: String {
        guard let receiving else { return L("正在准备标签…", "Preparing tabs…") }
        return L("正在接收拖入项目", "Receiving items") + "  \(receiving.done) / \(receiving.total)"
    }

    func cancelOpening() {
        for job in openings { job.cancel() }
        for request in drops { request.cancel() }
        drops.removeAll()
        preparing = false
    }

    func drop(_ providers: [NSItemProvider], timeout: TimeInterval = 30) {
        guard !providers.isEmpty else { return }
        let request = DropRequest(providers, timeout: timeout)
        drops.append(request)
        openingIntent = request.id
        request.start(in: self)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self, weak request] in
            guard let self, let request, self.drops.contains(where: { $0 === request }) else { return }
            self.preparing = true
        }
    }
}
