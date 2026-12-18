#if LEAF_BENCH
    import AppKit
    import ReaderCore
    import ReaderRendering

    /// Exercise real tiles and the sandboxed image helper in independent windows.
    final class GalleryBenchmark {
        private let lock = NSLock()
        private var decoded = 0
        private var peakQueue = [0, 0, 0]
        private var readers = NSHashTable<ReadingView>.weakObjects()
        private var images = NSHashTable<NSImage>.weakObjects()
        private var bytes = [Int]()
        private var steps = [[Double]]()
        private var desks = [Desk]()
        private func fail(_ stage: String) -> Never {
            print("GALLERY ERROR", stage, steps.count)
            fflush(stdout)
            exit(4)
        }
        private func record(_ success: Bool) {
            if success { lock.withLock { decoded += 1 } }
        }
        @MainActor private func wait(_ stage: String, _ ready: () -> Bool) async throws {
            let start = CACurrentMediaTime()
            while true {
                let q = ReadingView.queuedWork
                peakQueue = zip(peakQueue, q).map(max)
                if ready() { return }
                if CACurrentMediaTime() - start > 15 { fail(stage) }
                try await Task.sleep(nanoseconds: 4_000_000)
            }
        }
        @MainActor private func collect(_ index: Int, since start: Double) async throws {
            try await wait("settle") {
                self.desks.allSatisfy { $0.doc != nil && $0.parseJob == nil && $0.reader.mediaState.pending == 0 }
                    && ReadingView.queuedWork.suffix(2).allSatisfy { $0 == 0 }
            }
            for desk in desks { desk.window?.displayIfNeeded() }
            CATransaction.flush()
            var count = 0
            var all = Set<ObjectIdentifier>()
            var target = Set<ObjectIdentifier>()
            for desk in desks {
                let figures = desk.reader.mountedFigures
                guard let hero = figures[index], desk.reader.usesTextKit2,
                    desk.reader.figureVisible(index), desk.error.isEmpty
                else {
                    print(
                        "MISSING", index, Array(figures.keys.sorted().prefix(10)), desk.reader.mediaState.pending)
                    fail("target")
                }
                target.insert(ObjectIdentifier(hero))
                count += figures.count
                for image in figures.values {
                    images.add(image)
                    all.insert(ObjectIdentifier(image))
                }
            }
            let ms = (CACurrentMediaTime() - start) * 1000
            let row = [
                Double(index), ms, Double(count), Double(all.count), Double(target.count),
                Double(lock.withLock { decoded }), Bench.memory(), Bench.memory(peak: true),
            ]
            steps.append(row)
            bytes.append(ReadingView.cachedPixelsBytes)
            print("FRAME", row)
            fflush(stdout)
        }
        private func memory() -> [Double] {
            var stats = malloc_statistics_t()
            malloc_zone_statistics(nil, &stats)
            return [
                Bench.memory(), Bench.memory(peak: true), Double(stats.size_in_use) / 1_048_576,
                Double(ReadingView.cachedPixelsBytes) / 1_048_576, Double(readers.allObjects.count),
                Double(images.allObjects.count),
            ]
        }
        @MainActor private func cycles(_ url: URL, count: Int) async throws {
            var results = [[Double]]()
            let initial = memory()
            for i in 0..<count {
                for d in desks {
                    d.open(Reference(url))
                    readers.add(d.reader)
                }
                try await wait("loaded") { self.desks.allSatisfy { $0.doc != nil && $0.parseJob == nil } }
                for offset in [0, 3] {
                    let t = CACurrentMediaTime()
                    let index = 6000 + i * 6 + offset
                    for d in desks { d.reader.jump(to: d.doc!.blocks[index].range.location, flash: false) }
                    try await collect(index, since: t)
                }
                for d in desks { d.close(d.active) }
                try await wait("released") { ReadingView.queuedWork.allSatisfy { $0 == 0 } }
                try await Task.sleep(nanoseconds: 1_000_000_000)
                guard desks.allSatisfy({ $0.doc == nil }), readers.allObjects.isEmpty, images.allObjects.isEmpty,
                    ReadingView.cachedPixelsBytes == 0
                else { fail("retained") }
                results.append(memory())
                print("CLOSED", i, results.last!)
                fflush(stdout)
            }
            try await Task.sleep(nanoseconds: 9_000_000_000)
            let report: [String: Any] = [
                "initial": initial, "closed1": results, "closed10": memory(), "queue": peakQueue,
                "steps": steps, "cacheBytes": bytes,
            ]
            print("CYCLES", String(decoding: try JSONSerialization.data(withJSONObject: report), as: UTF8.self))
            fflush(stdout)
        }

        @MainActor func run(_ desk: Desk, count: Int) async {
            do {
                guard (1...30).contains(count), let url = Bundle.main.url(forResource: "S08", withExtension: "md")
                else { fail("fixture") }
                ReadingView.interceptDelivery(
                    image: { [weak self] _, success in self?.record(success) }, highlight: { _ in })
                desks = [desk, app.make(), app.make(), app.make()]
                for d in desks {
                    d.window?.setFrame(NSRect(x: 80, y: 80, width: 1200, height: 800), display: true)
                }
                try await Task.sleep(nanoseconds: 100_000_000)
                if ProcessInfo.processInfo.environment["LEAF_GALLERY_CYCLES"] == "1" {
                    try await cycles(url, count: count)
                    NSApp.terminate(nil)
                    return
                }
                let initial = Bench.memory()
                let start = CACurrentMediaTime()
                for d in desks {
                    d.open(Reference(url))
                    readers.add(d.reader)
                }
                try await collect(0, since: start)
                guard desks.allSatisfy({ $0.doc!.blocks.count >= 12000 }),
                    Set(desks.map { $0.doc!.revision }).count == 4
                else { fail("shared snapshot") }
                for round in 0..<count {
                    for k in [1, 2, 3, 4, 5, 0] {
                        let index = 6000 + k + 6 * round
                        let t = CACurrentMediaTime()
                        for d in desks {
                            d.reader.jump(to: d.doc!.blocks[index].range.location, flash: false)
                        }
                        try await collect(index, since: t)
                    }
                }
                let t = CACurrentMediaTime()
                for d in desks { d.load(manual: true) }
                try await collect(6000 + 6 * (count - 1), since: t)
                let rapid = CACurrentMediaTime()
                for i in 0..<60 {
                    for d in desks {
                        d.reader.jump(to: d.doc!.blocks[100 + i * 191].range.location, flash: false)
                    }
                    try await Task.sleep(nanoseconds: 5_000_000)
                    peakQueue = zip(peakQueue, ReadingView.queuedWork).map(max)
                }
                try await collect(100 + 59 * 191, since: rapid)
                var widths = [[Int]]()
                if ProcessInfo.processInfo.environment["LEAF_GALLERY_RESIZE"] == "1" {
                    for n in 0..<5 {
                        let started = CACurrentMediaTime()
                        let requested = (0..<4).map { 769 + $0 * 9 + n }
                        for (i, d) in desks.enumerated() {
                            var style = d.library.style
                            style.width = CGFloat(requested[i])
                            d.reader.show(d.doc!, source: false, style: style, anchor: d.reader.visibleAnchor)
                        }
                        try await collect(100 + 59 * 191, since: started)
                        let observed = desks.map { Int($0.reader.figureWidth) }
                        guard observed == requested else { fail("width") }
                        widths.append(observed)
                    }
                }
                for d in desks { d.close(d.active) }
                try await wait("close") { ReadingView.queuedWork.allSatisfy { $0 == 0 } }
                try await Task.sleep(nanoseconds: 1_000_000_000)
                let result: [String: Any] = [
                    "widths": widths, "cacheBytes": bytes, "closedBytes": ReadingView.cachedPixelsBytes,
                    "initial": initial, "rows": steps, "queue": peakQueue, "closed1": Bench.memory(),
                    "liveImages": images.allObjects.count, "liveReaders": readers.allObjects.count,
                    "commits": desks.map(\.readCount), "peak": Bench.memory(peak: true),
                ]
                print(
                    "GALLERY", String(decoding: try JSONSerialization.data(withJSONObject: result), as: UTF8.self)
                )
                fflush(stdout)
                for d in desks.dropFirst() { d.window?.performClose(nil) }
            } catch { fail("test") }
            NSApp.terminate(nil)
        }
    }
#endif
