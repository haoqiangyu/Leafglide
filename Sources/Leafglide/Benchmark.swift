#if LEAF_BENCH
    import AppKit
    import ReaderCore
    import ReaderRendering
    import Darwin

    /// Compiled only for the independent measurement bundle. By default only bundled fixtures are used. LEAF_LOCAL requires an explicit file open event or a packaged stress fixture.
    final class Bench {
        static let shared = Bench()
        let processStart =
            Double(ProcessInfo.processInfo.environment["LEAF_START"] ?? "") ?? Date.timeIntervalSinceReferenceDate
        let count = Int(ProcessInfo.processInfo.environment["LEAF_ROUNDS"] ?? "") ?? 1
        let names = (ProcessInfo.processInfo.environment["LEAF_FIXTURES"] ?? "C01").split(separator: ",").map(
            String.init)
        var session: SessionBenchmark?
        var windows: WindowBenchmark?
        var workerPeak = 0.0
        var start = 0.0, index = 0
        var views = NSHashTable<NSView>.weakObjects()
        var menus = NSHashTable<NSMenu>.weakObjects()
        var tabs = NSHashTable<Tab>.weakObjects()
        var readers = NSHashTable<ReadingView>.weakObjects()
        var running = false, done = false
        var desk: Desk!
        var refresh: RefreshBenchmark?
        var workflow: WorkflowBenchmark?
        var localFile: LocalFileBenchmark?
        var response: ResponsivenessBenchmark?
        var race: InterleaveBenchmark?
        @MainActor func launch() {
            let compact = ProcessInfo.processInfo.environment["LEAF_SCREEN"] == "compact"
            let dark = ProcessInfo.processInfo.environment["LEAF_SCREEN"] == "dark"
            Library.shared.options = Options(theme: dark ? 2 : 1, language: compact ? 2 : 1)
            if let stage = ProcessInfo.processInfo.environment["LEAF_WINDOWS"],
                UUID(uuidString: ProcessInfo.processInfo.environment["LEAF_SESSION"] ?? "") != nil
            {
                windows = WindowBenchmark(stage)
                windows?.start()
                return
            }
            if let stage = ProcessInfo.processInfo.environment["LEAF_STAGE"],
                UUID(uuidString: ProcessInfo.processInfo.environment["LEAF_SESSION"] ?? "") != nil
            {
                session = SessionBenchmark(stage)
                session?.start()
                return
            }
            if let stage = ProcessInfo.processInfo.environment["LEAF_RECOVERY"],
                UUID(uuidString: ProcessInfo.processInfo.environment["LEAF_SESSION"] ?? "") != nil
            {
                desk = app.make(stage == "clean" ? nil : Library.shared.restoring.first)
                Task { @MainActor in await RecoveryBenchmark(self.desk).run(stage) }
                return
            }
            desk = app.make()
            desk.window?.setFrame(
                NSRect(x: 80, y: 80, width: compact ? 710 : 1200, height: compact ? 510 : 800), display: true)
            if let stage = ProcessInfo.processInfo.environment["LEAF_COMMANDS"] {
                NSApp.activate(ignoringOtherApps: true)
                Task { @MainActor in await CommandBenchmark(self.desk).run(stage) }
            } else if let mode = ProcessInfo.processInfo.environment["LEAF_READONLY"] {
                Task { @MainActor in await ReadOnlyBenchmark(desk: self.desk).run(mode) }
            } else if let mode = ProcessInfo.processInfo.environment["LEAF_STREAM"] {
                Task { @MainActor in
                    await StreamBenchmark(desk: self.desk, name: self.names[0], mode: mode, count: self.count)
                        .run()
                }
            } else if let mode = ProcessInfo.processInfo.environment["LEAF_JUMP"] {
                app.ready = mode != "local"
                NSApp.activate(ignoringOtherApps: true)
                Task { @MainActor in await JumpBenchmark(self.desk, self.names[0]).run(mode) }
            } else if let mode = ProcessInfo.processInfo.environment["LEAF_OPEN_TEST"] {
                NSApp.activate(ignoringOtherApps: true)
                let benchmark = OpenBenchmark()
                if mode == "batch" || mode == "walk" || mode == "cycle" {
                    benchmark.launch()
                } else {
                    app.ready = true
                }
                Task { @MainActor in await benchmark.run(mode) }
            } else if let test = ProcessInfo.processInfo.environment["LEAF_LIFETIME"] {
                Task { @MainActor in await LifetimeBenchmark(desk).run(test) }
            } else if let mode = ProcessInfo.processInfo.environment["LEAF_REVISION"] {
                Task { @MainActor in await RevisionBenchmark(desk: self.desk).run(mode) }
            } else if let mode = ProcessInfo.processInfo.environment["LEAF_FRONT"] {
                Task { @MainActor in await FrontMatterBenchmark(desk: self.desk).run(mode) }
            } else if let mode = ProcessInfo.processInfo.environment["LEAF_INLINE_GALLERY"] {
                Task { @MainActor in await InlineGalleryBenchmark(desk: desk).run(mode) }
            } else if ProcessInfo.processInfo.environment["LEAF_OBJECTS"] == "1" {
                Task { @MainActor in await MediaSearchBenchmark(desk: desk).run() }
            } else if ProcessInfo.processInfo.environment["LEAF_NOTES"] == "1" {
                Task { @MainActor in await FootnoteBenchmark(desk: desk).run() }
            } else if ProcessInfo.processInfo.environment["LEAF_MODES"] == "1" {
                Task { @MainActor in await ModeBenchmark(desk: desk).run() }
            } else if ProcessInfo.processInfo.environment["LEAF_CONTINUITY"] != nil {
                Task { @MainActor in await ContinuityBenchmark(desk).run() }
            } else if ProcessInfo.processInfo.environment["LEAF_FOLDER"] != nil {
                Task { @MainActor in await FolderBenchmark(desk).run() }
            } else if ProcessInfo.processInfo.environment["LEAF_ANCHORS"] != nil {
                Task { @MainActor in await AnchorBenchmark(desk).run() }
            } else if let shared = ProcessInfo.processInfo.environment["LEAF_SHARED"] {
                Task { @MainActor in await SharedDocumentBenchmark(desk).run(shared, count) }
            } else if ProcessInfo.processInfo.environment["LEAF_GALLERY"] != nil {
                Task { @MainActor in await GalleryBenchmark().run(desk, count: count) }
            } else if ProcessInfo.processInfo.environment["LEAF_REFRESH"] != nil {
                let test = RefreshBenchmark(desk, name: names[0], count: count)
                refresh = test
                Task { @MainActor in await test.run() }
            } else if let mode = ProcessInfo.processInfo.environment["LEAF_INTERLEAVE"] {
                let test = InterleaveBenchmark(desk, count: count)
                race = test
                Task { @MainActor in await test.run(mode) }
            } else if ProcessInfo.processInfo.environment["LEAF_RESPONSE"] == "1" {
                response = ResponsivenessBenchmark(desk, name: names[0], count: count)
                response?.start()
            } else if ProcessInfo.processInfo.environment["LEAF_LOCAL"] == "1" {
                localFile = LocalFileBenchmark(desk)
                localFile?.start()
            } else if ProcessInfo.processInfo.environment["LEAF_WORKFLOW"] != nil {
                workflow = try! WorkflowBenchmark(desk: desk, name: names[0], rounds: count)
                workflow?.start()
            } else {
                next()
            }
        }
        func next() {
            if index >= count * names.count {
                done = true
                NSApp.terminate(nil)
                return
            }
            let name = names[index % names.count]
            guard !name.contains("/"), let url = Bundle.main.url(forResource: name, withExtension: "md") else {
                fatalError("Missing fixture")
            }
            start = Date.timeIntervalSinceReferenceDate
            workerPeak = 0
            running = true
            desk.open(Reference(url))
            let round = index
            if ProcessInfo.processInfo.environment["LEAF_IDLE"] != nil
                || ProcessInfo.processInfo.environment["LEAF_MEDIA"] != nil
                || ProcessInfo.processInfo.environment["LEAF_SCROLL"] != nil
                || ProcessInfo.processInfo.environment["LEAF_VIEWPORT"] != nil
                || ProcessInfo.processInfo.environment["LEAF_NAV"] != nil
                || ProcessInfo.processInfo.environment["LEAF_FIND"] != nil
            {
                return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 10) {
                if self.index == round {
                    fputs("Reader timeout\n", stderr)
                    exit(2)
                }
            }
        }
        func rendered(_ desk: Desk, _ engine: Bool) {
            if let windows {
                windows.presented(desk)
                return
            }
            if let session {
                session.presented(desk)
                return
            }
            if let response {
                response.ready()
                return
            }
            if let localFile {
                localFile.ready()
                return
            }
            if let refresh {
                refresh.rendered = desk.doc?.revision
                return
            }
            if let workflow {
                workflow.ready()
                return
            }
            guard running, self.desk === desk, let doc = desk.doc else { return }
            running = false
            let reader = desk.reader
            desk.window?.displayIfNeeded()
            CATransaction.flush()
            let now = Date.timeIntervalSinceReferenceDate
            if ProcessInfo.processInfo.environment["LEAF_FIND"] != nil {
                Task { @MainActor in
                    do { try await SearchBenchmark(desk: desk, name: names[0], rounds: count).run() } catch {
                        exit(5)
                    }
                }
                return
            }
            if ProcessInfo.processInfo.environment["LEAF_NAV"] != nil {
                Task { @MainActor in
                    do { try await NavigationBenchmark(desk: desk, name: names[0], rounds: count).run() } catch {
                        exit(21)
                    }
                }
                return
            }
            if ProcessInfo.processInfo.environment["LEAF_VIEWPORT"] != nil {
                Task { @MainActor in await ViewportBenchmark(desk: desk, name: names[0]).run() }
                return
            }
            if let mode = ProcessInfo.processInfo.environment["LEAF_MEDIA"] {
                let test = try! MediaBenchmark(desk: desk, mode: mode, rounds: count)
                test.start()
                return
            }
            if let value = ProcessInfo.processInfo.environment["LEAF_SCROLL"], let hz = Int(value) {
                ScrollBenchmark(desk: desk, name: names[0], rate: hz).start()
                return
            }
            if ProcessInfo.processInfo.environment["LEAF_IDLE"] != nil {
                DispatchQueue.main.asyncAfter(deadline: .now() + 30) {
                    let start = clock()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 60) {
                        print(
                            "IDLE 60s", Double(clock() - start) / Double(CLOCKS_PER_SEC) / 60 * 100,
                            "percent of one CPU", Self.memory(), "MiB")
                        fflush(stdout)
                        NSApp.terminate(nil)
                    }
                }
                return
            }
            let hits = Search.matches(in: doc.body, query: "GLIDE-END")
            let afterSearch = Date.timeIntervalSinceReferenceDate
            if index < names.count && ProcessInfo.processInfo.environment["LEAF_SCREEN"] != nil {
                capture(desk)
            }
            let jumpStart = Date.timeIntervalSinceReferenceDate
            reader.search(hits, index: 0, jump: true)
            desk.window?.displayIfNeeded()
            let afterJump = Date.timeIntervalSinceReferenceDate
            reader.selectAll(true)
            precondition(reader.selectedText == doc.copy() && engine && reader.usesTextKit2 && hits.count == 1)
            if ProcessInfo.processInfo.environment["LEAF_TRACK"] != nil {
                func track(_ v: NSView) {
                    views.add(v)
                    v.subviews.forEach(track)
                }
                track(reader.scrollView)
                readers.add(reader)
                tabs.add(desk.active)
                if let menu = NSApp.mainMenu { menus.add(menu) }
                print(
                    "TRACK", index, views.allObjects.count, readers.allObjects.count, tabs.allObjects.count,
                    menus.allObjects.count, Self.memory())
                if index % 5 == 0 {
                    print(
                        "HIST",
                        Dictionary(grouping: views.allObjects, by: { String(describing: type(of: $0)) })
                            .mapValues(\.count))
                }
            }
            let footprint = Self.memory()
            let row: [String: Any] = [
                "iteration": index, "fixture": names[index % names.count], "textKit2": engine,
                "coreWindowMs": (now - start) * 1000, "processMs": (now - processStart) * 1000,
                "searchMs": (afterSearch - now) * 1000, "jumpMs": (afterJump - jumpStart) * 1000,
                "footprintMiB": footprint, "parserPeakMiB": workerPeak,
            ]
            print("BENCH " + String(decoding: try! JSONSerialization.data(withJSONObject: row), as: UTF8.self))
            fflush(stdout)
            index += 1
            desk.active.place?.anchor = nil
            desk.close(desk.active)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) { self.next() }
        }
        func capture(_ desk: Desk) {
            guard let v = desk.window?.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds)
            else { return }
            v.cacheDisplay(in: v.bounds, to: rep)
            guard let data = rep.representation(using: .png, properties: [:]) else { return }
            let tag = ProcessInfo.processInfo.environment["LEAF_SCREEN"] ?? "default"
            let dest = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("leaf-\(tag).png")
            try? data.write(to: dest)
            print("SCREEN " + dest.path)
        }
        static func memory(peak: Bool = false) -> Double {
            var stats = task_vm_info_data_t()
            var n = mach_msg_type_number_t(
                MemoryLayout<task_vm_info_data_t>.stride / MemoryLayout<integer_t>.stride)
            let status = withUnsafeMutablePointer(to: &stats) { ptr in
                ptr.withMemoryRebound(to: integer_t.self, capacity: Int(n)) {
                    task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &n)
                }
            }
            guard status == KERN_SUCCESS else { return -1 }
            return (peak ? Double(stats.ledger_phys_footprint_peak) : Double(stats.phys_footprint)) / 1_048_576
        }
    }
#endif
