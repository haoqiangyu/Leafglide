#if LEAF_BENCH
    import AppKit
    import ReaderCore
    import ReaderRendering
    import SwiftUI

    final class TabMark: NSView {
        static let live = NSHashTable<TabMark>.weakObjects()
        var id: UUID?
    }
    struct TabMarker: NSViewRepresentable {
        let id: UUID
        func makeNSView(context: Context) -> TabMark {
            let mark = TabMark()
            TabMark.live.add(mark)
            return mark
        }
        func updateNSView(_ mark: TabMark, context: Context) { mark.id = id }
    }

    @MainActor final class OpenBenchmark {
        private var result = [String: Any]()
        private var waiting: String?
        private var peakGap = 0.0
        private var last = CACurrentMediaTime()

        private func ready(_ desk: Desk, _ url: URL) -> Bool {
            desk.active.url.map { Paths.same($0, url) } == true
                && desk.doc.map { Paths.same($0.source.url, url) } == true
                && !desk.loading && desk.error.isEmpty && desk.reader.usesTextKit2
        }
        private func until(_ stage: String, _ test: () -> Bool) async throws {
            waiting = stage
            let start = CACurrentMediaTime()
            while !test() {
                if CACurrentMediaTime() - start > 8 {
                    print("OPEN_DIAGNOSTIC", stage, result)
                    throw Failure.unstable
                }
                try await Task.sleep(nanoseconds: 4_000_000)
                tick()
            }
            waiting = nil
        }
        private func tick() {
            let now = CACurrentMediaTime()
            peakGap = max(peakGap, (now - last) * 1000)
            last = now
        }
        private func visible(_ tab: Tab) -> Bool {
            TabMark.live.allObjects.contains {
                $0.window != nil && $0.id == tab.id && $0.visibleRect.width >= min(50, $0.bounds.width)
                    && $0.visibleRect.height > 0
            }
        }

        private var began = 0.0
        func launch() {
            result["initial"] = Bench.memory()
            began = CACurrentMediaTime()
            last = began
            app.finishOpening()
            tick()
        }
        private func batch(_ walk: Bool) async throws {
            let count = Int(ProcessInfo.processInfo.environment["LEAF_OPEN_COUNT"] ?? "") ?? 0
            try await until("delivery") {
                app.ready && app.openEvents.reduce(0) { $0 + $1.count } >= count
            }
            let requested = app.openEvents.flatMap { $0 }
            guard let end = requested.last, let desk = app.current else { throw Failure.missing }
            result["count"] = requested.count
            result["events"] = app.openEvents.map(\.count)
            result["submit"] = app.submitTime
            let start = began
            tick()
            try await until("batch") { self.ready(desk, end) }
            desk.window?.displayIfNeeded()
            CATransaction.flush()
            tick()
            result["time"] = (last - start) * 1000
            result["gap"] = peakGap
            result["reads"] = desk.readCount
            result["initialWorker"] = Bench.shared.workerPeak
            result["tabs"] = desk.tabs.count
            result["order"] = desk.tabs.compactMap(\.url) == requested
            result["leases"] = desk.tabs.filter { $0.lease != nil }.count
            result["access"] = desk.tabs.filter { $0.place?.ref.bookmark != nil }.count
            result["last"] = desk.active === desk.tabs.last
            result["live"] = Bench.memory()
            try await Task.sleep(nanoseconds: 180_000_000)
            result["peak"] = Bench.memory(peak: true)
            result["visibleLast"] = visible(desk.active)
            result["mountedTabs"] = TabMark.live.allObjects.count
            let menu = desk.tabMenu()
            result["titles"] = Set(menu.items.map(\.title)).count
            result["checked"] = menu.items.filter { $0.state == .on }.count
            let first = desk.tabs[0]
            menu.performActionForItem(at: 0)
            try await until("first") { self.ready(desk, requested.first!) }
            try await Task.sleep(nanoseconds: 80_000_000)
            result["visibleFirst"] = visible(desk.active)
            result["firstReads"] = desk.readCount
            let startRepeat = CACurrentMediaTime()
            app.open(requested.first!)
            result["repeat"] = (CACurrentMediaTime() - startRepeat) * 1000
            result["unchanged"] = desk.active === first && desk.tabs.count == requested.count
            result["repeatReads"] = desk.readCount
            result["cache"] = SnapshotCache.shared.count
            let pinned = desk.sidebar
            let files = desk.files
            desk.newTab()
            result["blank"] = desk.active.url == nil
            guard desk.sidebarAvailable, desk.sidebar == pinned, desk.files,
                app.enabled("side", in: desk) else { throw Failure.unstable }
            desk.close(desk.active)
            guard desk.files == files, desk.sidebar == pinned else { throw Failure.unstable }
            result["activeIndex"] = desk.tabs.firstIndex(where: { $0 === desk.active }) ?? -1
            result["afterReads"] = desk.readCount
            result["afterMatches"] = desk.active.url.map { Paths.same($0, end) } ?? false
            try await until("afterClose") { self.ready(desk, end) }
            result["backToLast"] = desk.active === desk.tabs.last
            if walk {
                var visited = 0
                var maxCached = 0
                var maxLeased = 0
                var missing = [Int]()
                var workerPeaks = [Double]()
                var footprints = [Double]()
                var switchTimes = [Double]()
                var byteCounts = [Int]()
                for i in requested.indices {
                    Bench.shared.workerPeak = 0
                    let startSwitch = CACurrentMediaTime()
                    menu.performActionForItem(at: i)
                    try await until("walk") { self.ready(desk, requested[i]) }
                    switchTimes.append((CACurrentMediaTime() - startSwitch) * 1000)
                    workerPeaks.append(Bench.shared.workerPeak)
                    byteCounts.append(Int(desk.doc!.source.size))
                    try await Task.sleep(nanoseconds: 28_000_000)
                    footprints.append(Bench.memory())
                    if !visible(desk.active) { missing.append(i) }
                    maxCached = max(maxCached, SnapshotCache.shared.count)
                    maxLeased = max(maxLeased, desk.tabs.filter { $0.lease != nil }.count)
                    visited += 1
                }
                result["visited"] = visited
                result["invisible"] = missing
                result["maxCached"] = maxCached
                result["maxLeased"] = maxLeased
                result["recents"] = desk.library.recent.count
                result["visitPeak"] = Bench.memory(peak: true)
                result["workerPeaks"] = workerPeaks
                result["footprints"] = footprints
                result["switchMs"] = switchTimes
                result["fileBytes"] = byteCounts
                // After a sequential scan, time a smaller working set without
                // closing the other tabs. Select by byte count, not file name.
                if requested.count > SnapshotCache.capacity,
                    ProcessInfo.processInfo.environment["LEAF_RETURN_PAIR"] == "1"
                {
                    let pair = byteCounts.indices.sorted { byteCounts[$0] > byteCounts[$1] }.prefix(2)
                    var times = [Double]()
                    var parses = [Int]()
                    var cost = [Int]()
                    var visits = [Int]()
                    for _ in 0..<3 {
                        for i in pair {
                            if Paths.same(desk.active.url!, requested[i]) { continue }
                            let before = desk.parseCount
                            let t = CACurrentMediaTime()
                            menu.performActionForItem(at: i)
                            try await until("pair") { self.ready(desk, requested[i]) && desk.parseJob == nil }
                            desk.window?.displayIfNeeded()
                            CATransaction.flush()
                            times.append((CACurrentMediaTime() - t) * 1000)
                            parses.append(desk.parseCount - before)
                            visits.append(i)
                            try await Task.sleep(nanoseconds: 100_000_000)
                            cost.append(SnapshotCache.shared.totalCost)
                        }
                    }
                    result["pairMs"] = times
                    result["pairParses"] = parses
                    result["pairCost"] = cost
                    result["pairVisited"] = visits
                    result["pairPeak"] = Bench.memory(peak: true)
                }
            }
        }

        private func cycle() async throws {
            let count = Int(ProcessInfo.processInfo.environment["LEAF_OPEN_COUNT"] ?? "") ?? 0
            guard (2...3).contains(count) else { throw Failure.missing }
            try await until("cycle delivery") { app.ready && app.openEvents.reduce(0) { $0 + $1.count } == count }
            let files = app.openEvents.flatMap { $0 }
            guard let desk = app.current else { throw Failure.missing }
            try await until("initial") { self.ready(desk, files.last!) }
            guard desk.tabs.count == count, desk.tabs.compactMap(\.url) == files else { throw Failure.unstable }
            let menu = desk.tabMenu()
            var records = [[String: Double]]()
            var previous = [URL: UUID]()
            var last = DispatchTime.now().uptimeNanoseconds
            var maxGap = 0.0
            let timer = DispatchSource.makeTimerSource(queue: .main)
            timer.schedule(deadline: .now(), repeating: .milliseconds(4))
            func tick() {
                let now = DispatchTime.now().uptimeNanoseconds
                maxGap = max(maxGap, Double(now - last) / 1e6)
                last = now
            }
            timer.setEventHandler { tick() }
            timer.resume()
            defer { timer.cancel() }
            let cache = SnapshotCache.shared
            for round in 0..<6 {
                if round == 4 { cache.pressureForCheck(.warning) }
                if round == 5 { cache.pressureForCheck(.normal) }
                for i in files.indices {
                    try await Task.sleep(nanoseconds: 90_000_000)
                    Bench.shared.workerPeak = 0
                    let parses = desk.parseCount
                    maxGap = 0
                    last = DispatchTime.now().uptimeNanoseconds
                    PipelineClock.begin()
                    menu.performActionForItem(at: i)
                    PipelineClock.mark("action")
                    try await until("cycled") { self.ready(desk, files[i]) && desk.parseJob == nil }
                    desk.window?.displayIfNeeded()
                    CATransaction.flush()
                    PipelineClock.mark("ready")
                    tick()
                    var row = PipelineClock.end()
                    guard let doc = desk.doc, doc.revision != previous[files[i]], desk.reader.visibleAnchor != nil
                    else { throw Failure.unstable }
                    previous[files[i]] = doc.revision
                    row["bytes"] = Double(doc.source.size)
                    row["round"] = Double(round)
                    row["index"] = Double(i)
                    row["gap"] = maxGap
                    row["parses"] = Double(desk.parseCount - parses)
                    row["worker"] = Bench.shared.workerPeak
                    row["live"] = Bench.memory()
                    row["peak"] = Bench.memory(peak: true)
                    row["cost"] = Double(cache.totalCost)
                    row["cache"] = Double(cache.count)
                    records.append(row)
                }
            }
            for tab in desk.tabs { desk.close(tab) }
            try await Task.sleep(nanoseconds: 600_000_000)
            result["cycles"] = records
            result["closed"] = Bench.memory()
            result["remaining"] = cache.totalCost
        }
        private func recent() async throws {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: root) }
            let file = root.appendingPathComponent("报告 30% 中文.md")
            let alias = root.appendingPathComponent("别名 100%.markdown")
            let other = root.appendingPathComponent("另一份.mkd")
            let raw = Data("# Report\n\nParagraph with marker\n".utf8)
            try raw.write(to: file)
            try raw.write(to: other)
            try FileManager.default.linkItem(at: file, to: alias)
            let first = app.current!
            app.open(file)
            try await until("file") { self.ready(first, file) }
            let tab = first.active
            let revision = first.doc?.revision
            first.showFind(true)
            first.query = "marker"
            try await until("find") { !first.searching && first.hits.count == 1 }
            app.open(alias)
            result["aliasTabs"] = first.tabs.count
            result["credential"] = Reference(alias).bookmark != nil
            result["consistent"] =
                first.active.url == first.doc?.source.url && first.active.url == first.window?.representedURL
            result["sameTab"] = first.active === tab
            let second = app.make()
            second.open(Reference(other))
            try await until("second") { self.ready(second, other) }
            let item = NSApp.mainMenu!.items.flatMap { $0.submenu?.items ?? [] }
                .flatMap { $0.submenu?.items ?? [] }
                .first(where: { ($0.representedObject as? Reference)?.url == file })!
            Library.shared.note(Reference(file))
            app.run(item)
            try await until("recent") { app.current === first || self.ready(second, file) }
            result["focused"] = app.current === first
            result["total"] = first.tabs.count + second.tabs.count
            result["preserved"] =
                first.doc?.revision == revision && first.query == "marker" && first.hits.count == 1
            result["reads"] = first.readCount + second.readCount
        }

        private func routeScenarios() async throws {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: root) }
            var urls = [URL]()
            for n in 0..<12 {
                let url = root.appendingPathComponent("样本 \(n) 90%.md")
                try Data("# File \(n)\n\nsample \(n)\n".utf8).write(to: url)
                urls.append(url)
            }
            func provider(_ i: Int, _ delay: Double) -> NSItemProvider {
                let p = NSItemProvider()
                let data = urls[i].dataRepresentation
                p.registerDataRepresentation(forTypeIdentifier: "public.file-url", visibility: .all) { reply in
                    DispatchQueue.global().asyncAfter(deadline: .now() + delay) {
                        reply(data, nil)
                    }
                    return nil
                }
                return p
            }
            let target = app.current!
            app.open(urls[0])
            try await until("initial") { self.ready(target, urls[0]) }
            target.drop([provider(1, 0.25), provider(2, 0.10), provider(3, 0.01)])
            let peer = app.make()
            peer.open(Reference(urls[4]))
            try await until("peer") { self.ready(peer, urls[4]) }
            try await until("drop") {
                target.drops.isEmpty && target.openings.isEmpty && self.ready(target, urls[3])
            }
            guard urls[1...3].allSatisfy({ url in
                target.library.recent.contains(where: { Paths.same($0.url, url) })
            }) else { throw Failure.unstable }
            result["dragOrder"] = target.tabs.compactMap(\.url) == Array(urls[0...3])
            result["dragReady"] = ready(target, urls[3]) && target.doc?.body.contains("File 3") == true
            result["peerKey"] = app.current === peer && ready(peer, urls[4])
            result["targetReads"] = target.readCount
            target.window?.makeKeyAndOrderFront(nil)
            target.drop([provider(5, 0.25)])
            target.activate(target.tabs[0])
            try await until("later") {
                target.drops.isEmpty && target.openings.isEmpty && self.ready(target, urls[0])
            }
            result["late"] = ready(target, urls[0]) && target.tabs.last?.url == urls[5]
            target.drop([provider(6, 0.32)])
            try await until("pending") { target.preparing }
            target.cancelOpening()
            try await Task.sleep(nanoseconds: 360_000_000)
            result["dropCancelled"] = !target.preparing && target.drops.isEmpty && target.tabs.count == 5

            OpenBatch.queue.isSuspended = true
            app.open([urls[7], urls[8]], in: target)
            try await until("pendingBatch") { target.preparing }
            target.cancelOpening()
            OpenBatch.queue.isSuspended = false
            try await until("cancelled") { target.openings.isEmpty }
            result["cancelled"] = !target.preparing && target.tabs.count == 5 && ready(target, urls[0])

            let alias = root.appendingPathComponent("别名.markdown")
            try FileManager.default.linkItem(at: urls[7], to: alias)
            app.open([urls[7], urls[7], alias, urls[8], urls[4]], in: target)
            try await until("duplicate") { target.openings.isEmpty && !peer.loading }
            result["coalesced"] = target.tabs.compactMap(\.url) == [0, 1, 2, 3, 5, 7, 8].map { urls[$0] }
            result["cross"] = app.current === peer && peer.tabs.count == 1 && ready(peer, urls[4])

            let temp = app.make()
            OpenBatch.queue.isSuspended = true
            app.open([urls[9], urls[10]], in: temp)
            temp.window?.close()
            OpenBatch.queue.isSuspended = false
            try await until("closed") { temp.openings.isEmpty }
            result["closed"] = app.desks.count == 2 && temp.readCount == 0 && temp.tabs.count == 1
            let session = Session(
                places: [Place(ref: Reference(urls[3]))], active: 1000, folder: nil, sidebar: true)
            let restored = Desk(session)
            result["invalidIndex"] = restored.active === restored.tabs[0]

            let moving = target.active
            let revision = target.doc?.revision
            guard target.moveTab(moving, to: target, slot: target.tabs.count),
                  target.tabs.last === moving, target.doc?.revision == revision,
                  target.moveTab(moving, to: target, slot: 0), target.tabs.first === moving
            else { throw Failure.unstable }
            target.showFind(true)
            target.query = "sample"
            try await until("before move") { !target.searching && target.hits.count == 1 }
            guard target.moveTab(moving, to: peer, slot: 0) else { throw Failure.unstable }
            try await until("after move") { self.ready(peer, urls[0]) && !peer.searching }
            guard peer.active === moving, peer.tabs.first === moving, peer.session?.active == 0,
                  peer.find, peer.query == "sample", peer.hits.count == 1,
                  !target.canReopen, !target.tabs.contains(where: { $0 === moving }),
                  !target.moveTab(moving, to: peer, slot: 0)
            else { throw Failure.unstable }
        }

        func run(_ mode: String) async {
            do {
                if mode == "cycle" {
                    try await cycle()
                } else if mode == "recent" {
                    try await recent()
                } else if mode == "routing" {
                    try await routeScenarios()
                } else {
                    try await batch(mode == "walk")
                }
                print(
                    "OPEN_RESULT",
                    String(decoding: try JSONSerialization.data(withJSONObject: result), as: UTF8.self))
                fflush(stdout)
                NSApp.terminate(nil)
            } catch {
                print("OPEN_ERROR", waiting ?? mode, app.desks.map { [$0.tabs.count, $0.readCount] })
                fflush(stdout)
                exit(3)
            }
        }
    }
#endif
