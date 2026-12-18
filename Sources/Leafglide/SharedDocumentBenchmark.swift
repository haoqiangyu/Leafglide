#if LEAF_BENCH
    import AppKit
    import ReaderCore
    import ReaderRendering

    // Each window has its own watcher, file access scope, navigation and selection.
    @MainActor final class SharedDocumentBenchmark {
        let desks: [Desk]
        private let bodies = NSHashTable<NSString>(options: [.weakMemory, .objectPointerPersonality])
        private let readers = NSHashTable<ReadingView>.weakObjects()
        private var snapshots = [[String: Any]]()
        init(_ first: Desk) { desks = [first, app.make(), app.make(), app.make()] }

        private func fail(_ message: String) -> Never {
            print("SHARED_ERROR", message)
            fflush(stdout)
            exit(3)
        }
        private func until(_ stage: String, _ ready: () -> Bool) async throws {
            let start = CACurrentMediaTime()
            while !ready() {
                if CACurrentMediaTime() - start > 20 { fail(stage) }
                try await Task.sleep(nanoseconds: 4_000_000)
            }
        }
        private func collect(_ phase: String, _ start: Double) {
            for d in desks { d.window?.displayIfNeeded() }
            CATransaction.flush()
            let ms = (CACurrentMediaTime() - start) * 1000
            let active = desks.compactMap(\.doc)
            let unique = Set(active.map { ObjectIdentifier($0.body) })
            let revisions = Set(active.map(\.revision))
            for d in desks where d.doc != nil {
                bodies.add(d.doc!.body)
                readers.add(d.reader)
                guard d.reader.usesTextKit2, d.error.isEmpty else { fail("render") }
            }
            guard revisions.count == active.count else { fail("revision collision") }
            var heap = malloc_statistics_t()
            malloc_zone_statistics(nil, &heap)
            let row: [String: Any] = [
                "phase": phase, "ms": ms, "windows": active.count, "bodies": unique.count,
                "revisions": revisions.count, "tracked": bodies.allObjects.count,
                "readers": readers.allObjects.count,
                "reads": desks.reduce(0) { $0 + $1.readCount }, "parses": desks.reduce(0) { $0 + $1.parseCount },
                "footprint": Bench.memory(), "peak": Bench.memory(peak: true),
                "heap": Double(heap.size_in_use) / 1_048_576,
                "workerPeak": Bench.shared.workerPeak, "cached": SnapshotCache.shared.totalCost,
            ]
            snapshots.append(row)
        }
        private func loaded(_ phase: String, _ start: Double) async throws {
            try await until(phase) {
                self.desks.allSatisfy {
                    $0.doc != nil && $0.parseJob == nil && $0.reader.visibleAnchor != nil
                        && $0.reader.window != nil
                }
            }
            collect(phase, start)
        }
        private func cycle(_ url: URL) async throws {
            let opened = CACurrentMediaTime()
            for d in desks { d.open(Reference(url)) }
            try await loaded("open", opened)
            let offsets = desks.enumerated().map { i, d in (i + 1) * d.doc!.body.length / 5 }
            for (i, d) in desks.enumerated() {
                d.reader.jump(to: offsets[i], flash: false)
            }
            let positions = desks.map { $0.reader.visibleAnchor!.progress }
            guard Set(positions).count == 4 else { fail("independent anchors") }
            let selection = desks[0]
            selection.reader.selectAll(true)
            let query = desks[1]
            query.showFind(true)
            query.query = "GLIDE-END"
            try await until("search") { !query.searching && query.hits.count == 1 }
            guard desks[0].busy, !desks[1].busy, !desks[2].busy, !desks[3].busy,
                desks[2].hits.isEmpty, desks[3].reader.visibleAnchor?.progress == positions[3]
            else { fail("selection/search bleed") }
            query.showFind(false)
            selection.reader.escapeForCheck()
            for (i, d) in desks.enumerated() { d.reader.jump(to: offsets[i], flash: false) }
            let anchors = desks.map { $0.reader.visibleAnchor! }
            let revisions = desks.map { $0.doc!.revision }
            let refresh = CACurrentMediaTime()
            for d in desks { d.load(manual: true) }
            try await loaded("refresh", refresh)
            for (i, d) in desks.enumerated() {
                guard let doc = d.doc, let current = d.reader.visibleAnchor, doc.revision != revisions[i],
                    doc.restore(current) == doc.restore(anchors[i])
                else { fail("position after refresh") }
            }
            let close = CACurrentMediaTime()
            for d in desks.dropFirst() { d.close(d.active) }
            try await Task.sleep(nanoseconds: 300_000_000)
            collect("one", close)
            guard selection.doc?.body.length ?? 0 > 0, selection.reader.visibleAnchor != nil else {
                fail("surviving window")
            }
            let end = CACurrentMediaTime()
            selection.close(selection.active)
            try await Task.sleep(nanoseconds: 1_000_000_000)
            collect("closed", end)
            guard readers.allObjects.isEmpty, bodies.allObjects.isEmpty, SnapshotCache.shared.count == 0 else {
                fail("retained")
            }
        }
        func run(_ name: String, _ rounds: Int) async {
            do {
                guard let url = Bundle.main.url(forResource: name, withExtension: "md"), (1...30).contains(rounds)
                else { fail("input") }
                for d in desks {
                    d.window?.setFrame(NSRect(x: 80, y: 80, width: 1200, height: 800), display: true)
                }
                try await Task.sleep(nanoseconds: 100_000_000)
                collect("empty", CACurrentMediaTime())
                for _ in 0..<rounds { try await cycle(url) }
                print(
                    "SHARED",
                    String(decoding: try JSONSerialization.data(withJSONObject: snapshots), as: UTF8.self))
                fflush(stdout)
                NSApp.terminate(nil)
            } catch { fail("measurement") }
        }
    }
#endif
