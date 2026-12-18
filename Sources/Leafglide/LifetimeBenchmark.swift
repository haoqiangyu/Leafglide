#if LEAF_BENCH
    import AppKit
    import ReaderCore
    import ReaderRendering

    @MainActor final class LifetimeBenchmark {
        let desk: Desk
        private let readers = NSHashTable<ReadingView>.weakObjects()
        private let tabs = NSHashTable<Tab>.weakObjects()
        private let revisions = NSHashTable<NSObject>.weakObjects()
        private var rows = [[String: Any]]()
        init(_ desk: Desk) { self.desk = desk }

        private func until(_ stage: String, _ predicate: () -> Bool) async throws {
            let start = CACurrentMediaTime()
            while !predicate() {
                guard CACurrentMediaTime() - start < 12 else {
                    print("LIFETIME_ERROR", stage, desk.error)
                    fflush(stdout)
                    exit(3)
                }
                try await Task.sleep(nanoseconds: 5_000_000)
            }
        }
        private func show(_ d: Desk, _ url: URL, wait: Bool = true) async throws {
            d.open(Reference(url))
            try await until("mounted") {
                d.doc.map { Paths.same($0.source.url, url) } == true && d.reader.visibleAnchor != nil
            }
            if wait { try await until("ready") { d.reader.mediaState.pending == 0 } }
            d.window?.displayIfNeeded()
            CATransaction.flush()
            precondition(d.reader.usesTextKit2 && d.error.isEmpty)
        }
        private func collect(_ stage: String, elapsed: Double = 0, extra: [String: Any] = [:]) {
            var heap = malloc_statistics_t()
            malloc_zone_statistics(nil, &heap)
            var record: [String: Any] = [
                "stage": stage, "ms": elapsed, "service": MediaProbe.serviceLive, "busy": MediaProbe.isBusy,
                "graphs": desk.reader.mediaState.graphs, "cached": ReadingView.cachedMedia,
                "footprint": Bench.memory(), "peak": Bench.memory(peak: true), "pool": ReadingView.recycledCount,
                "heap": Double(heap.size_in_use) / 1_048_576, "tabs": tabs.allObjects.count,
                "readers": readers.allObjects.count, "models": revisions.allObjects.count,
                "snapshots": SnapshotCache.shared.count,
            ]
            record.merge(extra) { _, v in v }
            rows.append(record)
        }
        private func cycle(_ name: String) async throws {
            let url = Bundle.main.url(forResource: name, withExtension: "md")!
            let t = CACurrentMediaTime()
            Bench.shared.workerPeak = 0
            try await show(desk, url)
            let open = (CACurrentMediaTime() - t) * 1000
            let state = desk.reader.mediaState
            if ["S07", "C12-N", "S08"].contains(name) { precondition(state.graphs > 0) }
            if name == "S06" { precondition(state.formulas > 0 || ReadingView.cachedMedia > 0) }
            let live = Bench.memory()
            readers.add(desk.reader)
            tabs.add(desk.active)
            revisions.add(desk.doc!.lifetime)
            desk.close(desk.active)
            try await Task.sleep(nanoseconds: 120_000_000)
            collect(
                name, elapsed: open,
                extra: [
                    "live": live, "images": state.graphs, "math": state.formulas,
                    "workerPeak": Bench.shared.workerPeak,
                ])
        }
        private func loop() async throws {
            let names = [
                "C01", "C02", "C03", "C04", "C05", "C06", "C07", "S01", "S02", "S03",
                "S04", "S06", "S07", "C12-N", "S08", "S09", "S11", "S13", "S15", "S16",
            ]
            for i in 0..<5 {
                for name in names { try await cycle(name) }
                print("LAP", i + 1, Bench.memory(), readers.allObjects.count, revisions.allObjects.count)
                fflush(stdout)
            }
            try await Task.sleep(nanoseconds: 1_000_000_000)
            collect("closed1")
            try await Task.sleep(nanoseconds: 29_000_000_000)
            collect("closed30")
            try await Task.sleep(nanoseconds: 30_000_000_000)
            collect("closed60")
        }
        private func exercise(_ test: String) async throws {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            func file(_ name: String, _ code: String) throws -> URL {
                let url = folder.appendingPathComponent(name + ".md")
                try Data(("```mermaid\nflowchart LR\n" + code + "\n```\n").utf8).write(to: url)
                return url
            }
            let a = try file("first", "First --> Open")
            let b = try file("second", "Second --> Read")
            MediaProbe.begin()
            switch test {
            case "errors":
                let broken = try file("broken", "A0 [ [")
                try await show(desk, broken)
                for x in ["A1 [ [", "A2 [ [", "Valid --> Later"] {
                    let raw = "```mermaid\nflowchart LR\n" + x + "\n```"
                    desk.commit(try MarkdownAdapter.parse(Source(Data(raw.utf8), url: broken)))
                    try await until("invalid") { !MediaProbe.isBusy && self.desk.reader.mediaState.pending == 0 }
                }
                collect("paused")
                try await show(desk, b)
                collect("healthyTab")
                desk.close(desk.active)
                try await until("back") { self.desk.doc?.source.url == broken && !MediaProbe.isBusy }
                collect("back")
                let peer = app.make()
                peer.window?.setFrame(desk.window!.frame, display: true)
                let same = try file("healthy", "Valid --> Later")
                try await show(peer, same)
                collect("healthyWindow", extra: ["peerGraphs": peer.reader.mediaState.graphs])
                peer.close(peer.active)
                desk.close(desk.active)
                try await show(desk, a)
                collect("healthyNew")
            case "flight":
                MediaProbe.stallNext = true
                try await show(desk, a, wait: false)
                try await until("started") { !MediaProbe.stallNext }
                collect("started")
                desk.close(desk.active)
                collect("closed")
                let t = CACurrentMediaTime()
                try await show(desk, b)
                collect("next", elapsed: (CACurrentMediaTime() - t) * 1000)
                try await Task.sleep(nanoseconds: 4_000_000_000)
                collect("late")
            case "peer":
                let other = app.make()
                MediaProbe.stallNext = true
                try await show(desk, a, wait: false)
                try await until("started") { !MediaProbe.stallNext }
                try await show(other, b, wait: false)
                collect("shared")
                desk.close(desk.active)
                collect("oneClosed")
                try await until("peer") { !MediaProbe.isBusy && other.reader.mediaState.pending == 0 }
                collect("peer", extra: ["peerGraphs": other.reader.mediaState.graphs])
                other.close(other.active)
                collect("bothClosed")
            case "shared":
                let peer = app.make()
                peer.window?.setFrame(desk.window!.frame, display: true)
                MediaProbe.delayNext = true
                try await show(desk, a, wait: false)
                try await until("delay") { !MediaProbe.delayNext }
                try await show(peer, a, wait: false)
                collect("listening")
                desk.close(desk.active)
                collect("remaining")
                try await until("shared") { !MediaProbe.isBusy && peer.reader.mediaState.pending == 0 }
                collect("delivered", extra: ["peerGraphs": peer.reader.mediaState.graphs])
                peer.close(peer.active)
                try await Task.sleep(nanoseconds: 1_000_000_000)
                collect("released")
            case "rapid":
                try await show(desk, a)
                collect("ready")
                desk.close(desk.active)
                try await Task.sleep(nanoseconds: 100_000_000)
                let t = CACurrentMediaTime()
                try await show(desk, b)
                collect("next", elapsed: (CACurrentMediaTime() - t) * 1000)
                try await Task.sleep(nanoseconds: 1_000_000_000)
                collect("notReleased")
                desk.close(desk.active)
                try await Task.sleep(nanoseconds: 1_000_000_000)
                collect("released")
            case "close":
                try await show(desk, a)
                collect("ready")
                desk.close(desk.active)
                collect("closed")
                try await Task.sleep(nanoseconds: 1_000_000_000)
                collect("closed1")
                try await Task.sleep(nanoseconds: 3_000_000_000)
                collect("closed4")
            default: fatalError()
            }
        }
        func run(_ test: String) async {
            do {
                if test == "loop" { try await loop() } else { try await exercise(test) }
                let result: [String: Any] = ["events": rows, "jobs": MediaProbe.jobs]
                print(
                    "LIFETIME", test,
                    String(decoding: try JSONSerialization.data(withJSONObject: result), as: UTF8.self))
                fflush(stdout)
                NSApp.terminate(nil)
            } catch {
                print("LIFETIME_ERROR", error)
                exit(2)
            }
        }
    }
#endif
