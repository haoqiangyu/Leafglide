#if LEAF_BENCH
    import AppKit
    import ReaderCore
    import ReaderRendering

    /// Stop real workers after computing their results. Release them only
    /// after the next document has appeared. No external requests or files.
    final class InterleaveBenchmark {
        private let desk: Desk
        private let count: Int
        private let lock = NSCondition()
        private var held = Set<String>()
        private var open = false
        private var peakDepth = [Int](repeating: 0, count: 5)
        private let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        init(_ desk: Desk, count: Int) {
            self.desk = desk
            self.count = count
        }
        private func hold(_ id: String) {
            lock.lock()
            defer { lock.unlock() }
            guard !open && held.insert(id).inserted else { return }
            let deadline = Date().addingTimeInterval(8)
            while !open {
                if !lock.wait(until: deadline) { fail("worker timeout \(id)") }
            }
        }
        private func release() {
            lock.lock()
            open = true
            lock.broadcast()
            lock.unlock()
        }
        private func reset() {
            lock.lock()
            held.removeAll()
            open = false
            lock.unlock()
        }
        private func fail(_ reason: String) -> Never {
            print("INTERLEAVE FAILED", reason)
            fflush(stdout)
            exit(3)
        }
        func searchFinished(_ title: String?, _ hits: Int) {
            guard let title, title == "A" || title == "B" else { return }
            if hits != (title == "A" ? 3 : 2) { fail("wrong source count \(title) \(hits)") }
            hold("search" + title)
        }
        private func measure() -> [Int] {
            let depths = [Desk.parseQueue.count, Desk.searchQueue.count] + ReadingView.queuedWork
            peakDepth = zip(peakDepth, depths).map(max)
            return depths
        }
        @MainActor private func until(_ stage: String, _ ready: () -> Bool) async throws {
            let start = CACurrentMediaTime()
            while true {
                _ = measure()
                if ready() { return }
                if CACurrentMediaTime() - start > 4 {
                    fail("\(stage), depths \(measure()), held \(lock.withLock { held.sorted() }), \(desk.error)")
                }
                try await Task.sleep(nanoseconds: 2_000_000)
            }
        }
        private func file(_ name: String) -> URL { folder.appendingPathComponent(name + ".md") }
        private func makeInputs() throws {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for name in ["A", "B"] {
                let png = Bundle.main.url(forResource: "good", withExtension: "png")!
                try FileManager.default.copyItem(at: png, to: folder.appendingPathComponent(name + ".png"))
                let copies = name == "A" ? 3 : 2
                let text =
                    "# \(name)\n\n```swift\nlet old\(name) = 21\n```\n\n"
                    + String(repeating: "marker ", count: copies) + "\n\n![photo](\(name).png)\n"
                try Data(text.utf8).write(to: file(name))
            }
            let latest = "# C\n\n```swift\nlet finalValue = 49\n```\n\nmarker\n"
            try Data(latest.utf8).write(to: file("C"))
        }
        @MainActor func run(_ mode: String) async {
            do {
                try makeInputs()
                defer { try? FileManager.default.removeItem(at: folder) }
                switch mode {
                case "pressure": try await pressure()
                case "race": try await race()
                case "supersede": try await supersede()
                case "drag": try await dragAndSave()
                case "ax-window": try await accessibilityWindow()
                case "accessibility": try await accessibility()
                case "sweep": try await sweep()
                case "edits": try await edits()
                case "transfer": try await transfer()
                case "history": try await history()
                default: fail("unknown mode")
                }
            } catch { fail("fixture or task failure") }
            NSApp.terminate(nil)
        }
        @MainActor private func pressure() async throws {
            let board = Transfer.shared.pasteboard
            defer { board.releaseGlobally() }
            let large = Bundle.main.url(forResource: "C03", withExtension: "md")!
            let path = file("pressure")
            try FileManager.default.copyItem(at: large, to: path)
            let peer = app.make()
            let tabs = app.make()
            let cache = SnapshotCache.shared
            func event(_ level: DispatchSource.MemoryPressureEvent) {
                cache.pressureForCheck(level)
                ReadingView.pressureForCheck(level)
            }
            func empty() -> Bool {
                cache.count == 0 && ReadingView.cachedMedia == 0 && ReadingView.recycledCount == 0
            }
            func openTab(_ name: String) async throws {
                let url = file(name)
                tabs.open(Reference(url))
                try await until("tab " + name) { tabs.doc?.source.url == url && tabs.reader.visibleAnchor != nil }
            }
            desk.open(Reference(path))
            peer.open(Reference(path))
            try await until("same document") {
                self.desk.reader.visibleAnchor != nil && peer.reader.visibleAnchor != nil
            }
            guard let original = desk.doc, let other = peer.doc, original.body === other.body,
                original.revision != other.revision
            else { fail("identity") }
            try await openTab("A")
            try await until("warm media") { ReadingView.cachedMedia > 0 }
            try await openTab("C")
            let warm = [cache.totalCost, ReadingView.cachedMedia, ReadingView.recycledCount]
            guard warm[0] > 0, warm[1] > 0 else { fail("cache warmup") }
            reset()
            ReadingView.interceptDelivery(
                image: { url, decoded in
                    if url.lastPathComponent == "B.png" && decoded { self.hold("bitmap") }
                }, highlight: { _ in })
            try await openTab("B")
            desk.reader.selectAll(true)
            Transfer.shared.start(desk) {
                self.hold("copy")
                return original.source.text
            }
            try await until("held results") { self.lock.withLock { self.held.count == 2 } }
            let saved = original.source.text + "\n\n## Pressure revision\n"
            try Data(saved.utf8).write(to: path, options: .atomic)
            try await until("new revision staged") {
                self.desk.staged != nil && peer.doc?.revision != other.revision
            }
            guard desk.staged?.body === peer.doc?.body, desk.staged?.revision != peer.doc?.revision,
                peer.doc?.source.text == saved, desk.doc?.revision == original.revision,
                desk.busy, desk.pending, desk.copying, !peer.busy,
                desk.parseCount + peer.parseCount == 2
            else { fail("revision isolation") }
            let staged = desk.staged!.revision
            event(.warning)
            guard empty() else { fail("warning") }
            release()
            try await until("late completions") {
                !self.desk.copying && ReadingView.queuedWork.allSatisfy { $0 == 0 }
            }
            guard empty(), desk.busy, desk.staged?.revision == staged,
                board.string(forType: .string) == original.source.text
            else { fail("stale delivery") }
            event(.critical)
            try await openTab("C")
            try await openTab("A")
            try await until("critical load") { ReadingView.queuedWork.allSatisfy { $0 == 0 } }
            guard empty(), desk.busy, peer.doc?.source.text == saved else { fail("refilled under pressure") }
            desk.reader.escapeForCheck()
            try await until("applied") { self.desk.doc?.revision == staged && !self.desk.pending }
            event(.normal)
            try await openTab("C")
            try await openTab("B")
            try await until("resumed") { ReadingView.cachedMedia > 0 && cache.count > 0 }
            let resumed = [cache.totalCost, ReadingView.cachedMedia, ReadingView.recycledCount]
            let before = tabs.parseCount
            tabs.library.options.preserve.toggle()
            try await until("line break option") {
                tabs.parsedBreaks == tabs.library.options.preserve && tabs.parseJob == nil
                    && peer.parsedBreaks == tabs.library.options.preserve && peer.parseJob == nil
                    && self.desk.parsedBreaks == tabs.library.options.preserve && self.desk.parseJob == nil
            }
            guard tabs.parseCount == before + 1, desk.parseCount + peer.parseCount == 3,
                peer.doc?.body === desk.doc?.body, peer.doc?.revision != desk.doc?.revision
            else { fail("parse policy") }
            tabs.library.options.preserve.toggle()
            try await until("restored") {
                self.desk.parsedBreaks == self.desk.library.options.preserve
                    && peer.parsedBreaks == peer.library.options.preserve && Desk.parseQueue.count == 0
            }
            let result = ["warm": warm, "resumed": resumed, "parses": [desk.parseCount + peer.parseCount]]
            print("PRESSURE", String(decoding: try JSONSerialization.data(withJSONObject: result), as: UTF8.self))
            fflush(stdout)
        }
        @MainActor private func transfer() async throws {
            let board = Transfer.shared.pasteboard
            defer { board.releaseGlobally() }
            let large = Bundle.main.url(forResource: "C03", withExtension: "md")!
            desk.open(Reference(large))
            try await until("open for transfer") { self.desk.doc != nil }
            let expected = desk.doc!.source.text
            let start = CACurrentMediaTime()
            desk.copy(expected)
            guard desk.copying else { fail("synchronous original copy") }
            try await until("raw copy") { !self.desk.copying }
            let raw = (CACurrentMediaTime() - start) * 1000
            guard board.string(forType: .string) == expected else { fail("raw contents") }
            let prior = board.changeCount
            // Hold the serializer so cancellation happens during a real copy.
            for scenario in ["cancel", "supersede", "another", "close"] {
                reset()
                var text = expected
                text.append(scenario)
                Transfer.shared.start(desk) {
                    self.hold(scenario)
                    return text
                }
                try await until("serializer started") { self.lock.withLock { self.held.contains(scenario) } }
                switch scenario {
                case "cancel": Transfer.shared.cancel(for: desk)
                case "supersede": desk.copy("new selection")
                case "another":
                    board.clearContents()
                    _ = board.setString("other app", forType: .string)
                default: desk.open(Reference(file("C")))
                }
                release()
                try await until("copy stopped") { !self.desk.copying && Transfer.shared.pendingCount == 0 }
                switch scenario {
                case "cancel":
                    guard board.changeCount == prior else { fail("cancelled copy changed pasteboard") }
                case "supersede":
                    guard board.string(forType: .string) == "new selection" else { fail("lost newer copy") }
                default:
                    guard board.string(forType: .string) == "other app" else { fail("overwrote pasteboard") }
                }
            }
            try await until("C after transfer") { self.desk.doc?.source.url == self.file("C") }
            guard desk.toast.isEmpty else { fail("stale toast") }
            print("TRANSFER", expected.utf8.count, raw, 4)
            fflush(stdout)
        }
        @MainActor private func supersede() async throws {
            let fm = FileManager.default
            let path = file("external")
            let large = Bundle.main.url(forResource: "C03", withExtension: "md")!
            func replace() throws {
                let other = file("replacement")
                try fm.copyItem(at: large, to: other)
                guard rename(other.path, path.path) == 0 else { fail("replace") }
            }
            let first = "# Original"
            let latest = "# Newest"
            let firstData = Data(first.utf8)
            try firstData.write(to: path)
            desk.open(Reference(path))
            try await until("original") { self.desk.doc?.source.text == first }
            let original = desk.doc!.revision
            desk.reader.selectAll(true)
            try replace()
            try await until("stage large") { self.desk.pending }
            let staged = desk.staged!.revision
            let start = desk.parseCount
            let initial = Bench.memory()
            var samples = [Double]()
            for i in 0..<10 {
                let n = desk.readCount
                try replace()
                try await until("duplicate \(i)") {
                    self.desk.readCount > n && self.desk.parseJob == nil && self.desk.pending
                }
                guard desk.busy, desk.doc?.revision == original, desk.staged?.revision == staged,
                    desk.parseCount == start
                else { fail("reparsed staged version") }
                samples.append(Bench.memory())
            }
            try firstData.write(to: path, options: .atomic)
            let reads = desk.readCount
            try await until("reverted") { self.desk.readCount > reads && self.desk.parseJob == nil }
            guard !desk.pending, desk.staged == nil, desk.parseCount == start, desk.busy else { fail("revert") }
            desk.reader.escapeForCheck()
            guard desk.doc?.revision == original else { fail("stale commit on escape") }

            // The newer write lands after the worker starts the large parse.
            try replace()
            try await until("worker started") { self.desk.parseCount > start }
            guard desk.parseJob != nil else { fail("already parsed") }
            try Data(latest.utf8).write(to: path, options: .atomic)
            try await until("superseded") {
                if self.desk.doc?.revision != original && self.desk.doc?.source.text != latest {
                    self.fail("stale flash")
                }
                return self.desk.doc?.source.text == latest
            }

            // Start a read behind another job and write again before it can read.
            let gate = DispatchSemaphore(value: 0)
            let wait = BlockOperation { _ = gate.wait(timeout: .now() + 4) }
            Desk.parseQueue.submit(wait)
            let count = desk.parseCount
            try firstData.write(to: path, options: .atomic)
            try await until("queued") { self.desk.parseJob != nil }
            try Data("# Coalesced".utf8).write(to: path, options: .atomic)
            try await until("queued again") { self.desk.reloadAgain }
            gate.signal()
            try await until("coalesced commit") { self.desk.doc?.source.text == "# Coalesced" }
            guard desk.parseCount == count + 1 else { fail("duplicate parse") }

            desk.record()
            let next = file("changed-name")
            guard rename(path.path, next.path) == 0 else { fail("rename") }
            try await until("rename") { self.desk.doc?.source.url.lastPathComponent == next.lastPathComponent }
            guard desk.active.back.last?.ref.url == desk.active.url,
                desk.library.recent.first?.url == desk.active.url,
                !desk.library.recent.contains(where: { $0.url == path })
            else { fail("renamed history") }
            let long = String(repeating: "text\n\n", count: 500)
            try Data(long.utf8).write(to: next, options: .atomic)
            try await until("save after rename") { self.desk.doc?.source.text == long }
            desk.active.follow = true
            desk.reader.bottom()
            try Data((long + "NEW END").utf8).write(to: next)
            try await until("follow") { self.desk.reader.mountedText.contains("NEW END") }
            guard desk.reader.pointVisible(desk.doc!.body.length - 1) else { fail("did not follow") }
            desk.reader.homeForCheck()
            guard !desk.active.follow else { fail("follow still enabled") }
            try Data((long + "OTHER END").utf8).write(to: next, options: .atomic)
            try await until("stay") { self.desk.doc?.source.text.hasSuffix("OTHER END") == true }
            guard desk.reader.pointVisible(0), !desk.reader.pointVisible(desk.doc!.body.length - 1) else {
                fail("jump after home")
            }
            desk.reader.selectAll(true)
            try firstData.write(to: next, options: .atomic)
            try await until("manual staged") { self.desk.pending }
            desk.load(manual: true)
            try await until("manual applied") { self.desk.doc?.source.text == first }
            guard !desk.busy, !desk.pending, desk.error.isEmpty else { fail("manual state") }
            desk.close(desk.active)
            try await Task.sleep(nanoseconds: 1_000_000_000)
            let info: [String: Any] = [
                "duplicateMiB": samples, "initialMiB": initial, "closed1MiB": Bench.memory(),
                "peakMiB": Bench.memory(peak: true), "workerPeakMiB": Bench.shared.workerPeak,
                "duplicateParses": 0, "queuedParses": 1, "reverted": true, "renamed": true,
                "superseded": true, "followed": true, "paused": true, "manual": true,
            ]
            print("SUPERSEDE", String(decoding: try JSONSerialization.data(withJSONObject: info), as: UTF8.self))
            fflush(stdout)
        }
        // A separate AX client owns this process and sends one command at a
        // time over its private pipe. No synthetic input to the active desktop.
        @MainActor private func accessibilityWindow() async throws {
            guard let name = ProcessInfo.processInfo.environment["LEAF_AX_CASE"],
                let url = Bundle.main.url(forResource: name, withExtension: "md")
            else { fail("missing input") }
            desk.open(Reference(url))
            try await until("AX window") {
                self.desk.doc != nil && self.desk.reader.visibleAnchor != nil && self.desk.reader.window != nil
            }
            while let command = await Task.detached(priority: .utility, operation: { readLine() }).value {
                switch command {
                case "source": desk.toggleMode()
                case "next":
                    let next = file("C")
                    desk.open(Reference(next))
                    try await until("switch") {
                        self.desk.doc?.source.url == next && self.desk.reader.window != nil
                    }
                case "inspect": break
                default: return
                }
                desk.reader.takeFocus()
                desk.window?.displayIfNeeded()
                try await Task.sleep(nanoseconds: 250_000_000)
                let tree = desk.reader.checkAXTree()
                print(
                    "TREE_RESULT",
                    String(decoding: try JSONSerialization.data(withJSONObject: tree), as: UTF8.self))
                fflush(stdout)
            }
            desk.close(desk.active)
        }

        @MainActor private func accessibility() async throws {
            guard let name = ProcessInfo.processInfo.environment["LEAF_AX_CASE"],
                let url = Bundle.main.url(forResource: name, withExtension: "md")
            else { fail("missing input") }
            desk.open(Reference(url))
            try await until("AX ready") {
                self.desk.doc != nil && self.desk.reader.visibleAnchor != nil && self.desk.reader.window != nil
            }
            weak var body: NSString?
            body = desk.doc?.body
            weak var view: ReadingView?
            view = desk.reader
            weak var tab: Tab?
            tab = desk.active
            guard var r = autoreleasepool(invoking: { desk.reader.checkAccessibility { Bench.memory() } }) else {
                fail("AX navigation")
            }
            desk.close(desk.active)
            try await Task.sleep(nanoseconds: 1_000_000_000)
            r["peak"] = Bench.memory(peak: true)
            r["closed1"] = Bench.memory()
            r["released"] = body == nil && view == nil && tab == nil
            print("AX", String(decoding: try JSONSerialization.data(withJSONObject: r), as: UTF8.self))
            fflush(stdout)
        }

        @MainActor private func sweep() async throws {
            guard let name = ProcessInfo.processInfo.environment["LEAF_SWEEP"],
                let url = Bundle.main.url(forResource: name, withExtension: "md")
            else { fail("sweep fixture") }
            desk.open(Reference(url))
            try await until("open") {
                self.desk.doc != nil && self.desk.reader.visibleAnchor != nil && self.desk.reader.window != nil
            }
            weak var body: NSString?
            body = desk.doc?.body
            weak var reader: ReadingView?
            reader = desk.reader
            weak var tab: Tab?
            tab = desk.active
            var row = desk.reader.sweep()
            guard row["ok"] as? Bool == true else { fail("sweep selection") }
            row["mainMiB"] = Bench.memory()
            desk.reader.escapeForCheck()
            desk.close(desk.active)
            try await Task.sleep(nanoseconds: 1_000_000_000)
            row["peak"] = Bench.memory(peak: true)
            func memory(_ name: String) {
                var stats = malloc_statistics_t()
                malloc_zone_statistics(nil, &stats)
                row[name] = Bench.memory()
                row[name + "Heap"] = Double(stats.size_in_use) / 1_048_576
                row[name + "Live"] = [body != nil, reader != nil, tab != nil].filter { $0 }.count
            }
            memory("closed1")
            if ProcessInfo.processInfo.environment["LEAF_SWEEP_HOLD"] == "1" {
                for t in [10, 30, 60] {
                    let interval = t == 10 ? 9 : t == 30 ? 20 : 30
                    try await Task.sleep(nanoseconds: UInt64(interval) * 1_000_000_000)
                    memory("closed" + String(t))
                }
            }
            print("SWEEP", String(decoding: try JSONSerialization.data(withJSONObject: row), as: UTF8.self))
            fflush(stdout)
        }

        @MainActor private func dragAndSave() async throws {
            let path = file("selection")
            let source = Bundle.main.url(forResource: "C03", withExtension: "md")!
            try FileManager.default.copyItem(at: source, to: path)
            desk.open(Reference(path))
            try await until("open") {
                self.desk.doc != nil && self.desk.reader.visibleAnchor != nil && self.desk.reader.window != nil
            }
            let doc = desk.doc!
            let board = Transfer.shared.pasteboard
            defer { board.releaseGlobally() }
            let origin = CACurrentMediaTime()
            let staged = ProcessInfo.processInfo.environment["LEAF_DRAG_PENDING"] == "1"
            let writes = Task.detached(priority: .utility) {
                var saved = [Double]()
                for n in 0...100 {
                    let when = origin + (n == 0 ? 0.45 : (staged ? 6.2 : 1.25) + Double(n - 1) * 0.1)
                    let delay = when - CACurrentMediaTime()
                    if delay > 0 { try await Task.sleep(nanoseconds: UInt64(delay * 1e9)) }
                    try Data("# Revision \(n)".utf8).write(to: path, options: n.isMultiple(of: 2) ? .atomic : [])
                    saved.append(CACurrentMediaTime() - origin)
                }
                return saved
            }
            var rows = [[String: Any]]()
            var back: Int?
            var first: Int?
            var stagedDuringDrag = 0
            for direction in 0..<2 {
                if staged && direction == 1 {
                    try await until("waiting for pending revision") { self.desk.pending }
                }
                let start = CACurrentMediaTime() - origin
                // Dispatching a whole synchronous gesture from a main-queue
                // task prevents file notifications on the same queue. Enter
                // via the run loop, as when AppKit delivers mouseDown.
                var row: [String: Any] = await withCheckedContinuation { continuation in
                    let track: @MainActor @Sendable () -> Void = {
                        let result = self.desk.reader.holdDrag(backFrom: back) {
                            guard self.desk.doc?.revision == doc.revision, self.desk.busy else {
                                self.fail("lost selection")
                            }
                            if self.desk.pending { stagedDuringDrag += 1 }
                        }
                        continuation.resume(returning: result)
                    }
                    RunLoop.main.perform(inModes: [.default]) { MainActor.assumeIsolated { track() } }
                }
                row["interval"] = [start, CACurrentMediaTime() - origin]
                guard let a = row["from"] as? Int, let b = row["to"] as? Int else { fail("event tracking") }
                if direction == 0 {
                    first = a
                    back = b
                } else if first != b || back != a {
                    fail("asymmetric drag")
                }
                let r = NSRange(location: min(a, b), length: abs(a - b))
                let exact = doc.body.substring(with: r)
                desk.reader.bottom()
                guard desk.reader.visibleAnchor!.progress > 0.95 else { fail("not offscreen") }
                desk.reader.copyForCheck()
                try await until("selection copy") { !self.desk.copying }
                guard let actual = board.string(forType: .string), actual.utf8.elementsEqual(exact.utf8),
                    self.desk.doc?.revision == doc.revision, self.desk.busy
                else { fail("clipboard mismatch") }
                row["bytes"] = actual.utf8.count
                row["mainMiB"] = Bench.memory()
                rows.append(row)
                print("DRAGGED", direction, a, b, r.length)
                fflush(stdout)
            }
            let saved = try await writes.value
            try await until("last staged") { self.desk.staged?.source.text == "# Revision 100" }
            guard desk.doc?.revision == doc.revision, desk.busy, desk.pending else { fail("premature update") }
            desk.reader.escapeForCheck()
            guard !desk.busy, !desk.pending, desk.doc?.source.text == "# Revision 100" else {
                fail("stale release")
            }
            desk.close(desk.active)
            try await Task.sleep(nanoseconds: 1_000_000_000)
            let report: [String: Any] = [
                "rows": rows, "saved": saved, "stagedSteps": stagedDuringDrag,
                "writes": 101, "latest": true, "peak": Bench.memory(peak: true), "reads": desk.readCount,
            ]
            print("DRAG", String(decoding: try JSONSerialization.data(withJSONObject: report), as: UTF8.self))
            fflush(stdout)
        }

        @MainActor private func edits() async throws {
            let url = file("edits")
            let original = "# Original\n\n" + String(repeating: "one 读 🪴\n\n", count: 42000)
            let originalData = Data(original.utf8)
            try originalData.write(to: url)
            desk.open(Reference(url))
            try await until("original") { self.desk.doc?.source.text == original }
            let doc = desk.doc!
            let board = Transfer.shared.pasteboard
            defer { board.releaseGlobally() }
            desk.reader.selectAll(true)
            guard desk.busy else { fail("no active selection") }
            func write(_ value: String, _ atomic: Bool = true) throws {
                try Data(value.utf8).write(to: url, options: atomic ? .atomic : [])
            }
            func checkOriginal() {
                guard desk.doc?.revision == doc.revision, desk.busy else { fail("lost selection") }
            }
            try write("# First edit")
            try await until("first staged") { self.desk.staged?.source.text == "# First edit" }
            checkOriginal()
            try write("# Second edit", false)
            try await until("second staged") { self.desk.staged?.source.text == "# Second edit" }
            checkOriginal()
            let expectedCopy = doc.copy()
            desk.reader.copyForCheck()
            guard desk.copying else { fail("not using large transfer, length \(expectedCopy.utf16.count)") }
            try await until("copy") { !self.desk.copying }
            guard board.string(forType: .string) == expectedCopy else { fail("mixed revision") }
            checkOriginal()
            try FileManager.default.removeItem(at: url)
            try await until("deleted") { !self.desk.error.isEmpty }
            guard !desk.pending, desk.staged == nil else { fail("stale action after deletion") }
            checkOriginal()
            try write("# Restored")
            try await until("restored") { self.desk.staged?.source.text == "# Restored" }
            checkOriginal()
            desk.reader.escapeForCheck()
            guard desk.doc?.source.text == "# Restored", !desk.busy, !desk.pending, desk.error.isEmpty
            else { fail("selection release") }
            let previous = desk.doc!.revision
            try write("", false)
            try await until("transient empty") { self.desk.isConfirmingEmpty }
            guard desk.doc?.revision == previous, Desk.parseQueue.count <= 1 else { fail("premature empty") }
            let small = app.make()
            let start = CACurrentMediaTime()
            small.open(Reference(file("C")))
            try await until("parallel open") { small.doc?.source.url == self.file("C") }
            let elapsed = (CACurrentMediaTime() - start) * 1000
            guard desk.isConfirmingEmpty, elapsed < 500 else { fail("parser blocked") }
            small.window?.performClose(nil)
            try write("# Refilled", false)
            try await until("refill") {
                guard self.desk.doc?.source.size != 0 else { self.fail("empty flashed") }
                return self.desk.doc?.source.text == "# Refilled"
            }
            let emptyStart = CACurrentMediaTime()
            try write("", false)
            try await until("confirmed empty") { self.desk.doc?.source.size == 0 }
            let emptyTime = (CACurrentMediaTime() - emptyStart) * 1000
            guard desk.error.isEmpty, !desk.isConfirmingEmpty else { fail("empty status") }
            try write("# After empty")
            try await until("after empty") { self.desk.doc?.source.text == "# After empty" }
            let same = desk.doc!.revision
            try write("# After empty")
            try await Task.sleep(nanoseconds: 430_000_000)
            guard desk.doc?.revision == same else { fail("unnecessary reparse") }
            let startWrites = CACurrentMediaTime()
            let writes = 100
            for i in 1...writes {
                try write("# Save \(i)", i.isMultiple(of: 2))
                let remaining = startWrites + Double(i) * 0.1 - CACurrentMediaTime()
                if remaining > 0 { try await Task.sleep(nanoseconds: UInt64(remaining * 1e9)) }
                guard desk.error.isEmpty, desk.doc?.source.size != 0 else { fail("lost readable document") }
            }
            try await until("last save") { self.desk.doc?.source.text == "# Save \(writes)" }
            let total = CACurrentMediaTime() - startWrites
            let stable = desk.doc!.revision
            try await Task.sleep(nanoseconds: 400_000_000)
            guard desk.doc?.revision == stable, desk.doc?.source.text == "# Save \(writes)"
            else { fail("out of order") }
            print("EDITS", expectedCopy.utf16.count, elapsed, emptyTime, writes, total)
            fflush(stdout)
            desk.close(desk.active)
        }
        @MainActor private func history() async throws {
            let n = 10
            let body = String(repeating: "普通段落 filler\n\n", count: 64)
            func name(_ i: Int) -> String { "章节 \(i)" }
            for i in 0...n {
                let text =
                    "# 开始 \(i)\n\n" + body + "## 重复\n\n" + body
                    + "## 重复\n\n目标 \(i)\n\n" + body
                try Data(text.utf8).write(to: file(name(i)))
            }
            var anchors = [ReaderCore.Anchor]()
            var error = 0
            var maxY = 0.0
            func settled(_ i: Int) async throws {
                try await until("navigate \(i)") { self.desk.doc?.source.url == self.file(name(i)) }
                desk.window?.displayIfNeeded()
                try await Task.sleep(nanoseconds: 35_000_000)
                guard desk.reader.mountedText.contains("目标 \(i)"),
                    desk.doc?.headings.last?.id == "重复-1", desk.tabs.count == 1,
                    desk.section == "重复-1", desk.reader.visibleAnchor?.headings.first == "重复-1",
                    let doc = desk.doc, let target = doc.headings.last,
                    desk.reader.pointVisible(doc.blocks[target.block].range.location)
                else { fail("missed heading \(i)") }
                let anchor = desk.reader.visibleAnchor!
                if i == anchors.count {
                    anchors.append(anchor)
                } else {
                    let delta = abs(doc.restore(anchor) - doc.restore(anchors[i]))
                    error = max(error, delta)
                    maxY = max(maxY, abs(anchor.y - anchors[i].y))
                    if delta != 0 || maxY > 24 { fail("unstable history \(i), \(delta), \(maxY)") }
                }
            }
            desk.open(Reference(file(name(0))))
            try await until("first") { self.desk.doc != nil }
            desk.reader.goToHeading(desk.doc!.headings.last!.block)
            try await settled(0)
            for i in 1...n {
                let link = "\(name(i)).md#重复-1".addingPercentEncoding(
                    withAllowedCharacters: .urlFragmentAllowed.union(CharacterSet(charactersIn: "#")))!
                desk.link(link)
                try await settled(i)
            }
            for i in (0..<n).reversed() {
                desk.history(true)
                try await settled(i)
            }
            for i in 1...n {
                desk.history(false)
                try await settled(i)
            }
            guard desk.active.back.count == n, desk.active.forward.isEmpty else { fail("history depth") }
            print("HISTORY", n, error, maxY)
            fflush(stdout)
            desk.close(desk.active)
        }
        @MainActor private func race() async throws {
            ReadingView.interceptDelivery(
                image: { url, decoded in
                    guard decoded else { self.fail("image did not decode") }
                    self.hold("image" + url.deletingPathExtension().lastPathComponent)
                },
                highlight: { code in
                    for name in ["A", "B"] where code.contains("old" + name) { self.hold("syntax" + name) }
                })
            MarkdownAdapter.willParse = { url in
                if url.lastPathComponent == "C03.md" {
                    self.lock.withLock { _ = self.held.insert("parser") }
                }
            }
            let slow = Bundle.main.url(forResource: "C03", withExtension: "md")!
            for round in 1...count {
                reset()
                for name in ["A", "B"] {
                    desk.open(Reference(file(name)))
                    try await until("open " + name) { self.desk.doc?.source.url == self.file(name) }
                    desk.showFind(true)
                    desk.query = "marker"
                    try await until("holding " + name) {
                        self.lock.withLock {
                            ["search", "syntax", "image"].allSatisfy { self.held.contains($0 + name) }
                        }
                    }
                }
                desk.open(Reference(slow))
                try await until("parser") { self.lock.withLock { self.held.contains("parser") } }
                let start = CACurrentMediaTime()
                desk.open(Reference(file("C")))
                try await until("C") { self.desk.doc?.source.url == self.file("C") }
                desk.window?.displayIfNeeded()
                CATransaction.flush()
                let ms = (CACurrentMediaTime() - start) * 1000
                let revision = desk.doc!.revision
                desk.showFind(true)
                desk.query = "marker"
                // Allow the real debounce interval to elapse while both search
                // lanes are still occupied by the cancelled documents.
                try await until("C queued") { self.measure()[1] == 3 }
                guard desk.hits.isEmpty, desk.reader.mediaState.graphs == 0, desk.reader.mediaState.pending == 0,
                    desk.reader.mountedText.contains("finalValue"), desk.error.isEmpty
                else { fail("C stale at first paint") }
                release()
                try await until("drain") {
                    !self.desk.searching && self.measure().allSatisfy { $0 == 0 }
                }
                try await Task.sleep(nanoseconds: 25_000_000)
                guard desk.doc?.revision == revision, desk.active.url == file("C"),
                    desk.query == "marker", desk.hits.count == 1, desk.match == 0,
                    desk.doc!.body.substring(with: desk.hits[0]) == "marker",
                    desk.reader.hasKeywordColor, !desk.reader.mountedText.contains("old"),
                    desk.reader.mediaState.graphs == 0, desk.reader.mediaState.pending == 0,
                    desk.error.isEmpty, desk.toast.isEmpty, ms < 1000
                else { fail("stale completion or starvation") }
                for tab in desk.tabs where tab !== desk.active { desk.close(tab) }
                desk.close(desk.active)
                try await Task.sleep(nanoseconds: 15_000_000)
                print("INTERLEAVE", round, ms, Bench.memory(), peakDepth.map(String.init).joined(separator: ","))
                fflush(stdout)
            }
        }
    }
#endif
