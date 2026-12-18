#if LEAF_BENCH
    import AppKit
    import ReaderCore

    /// Runs in three independent sandbox launches. Inputs are bundled C01
    /// copies. The session archive uses a fresh UUID in the benchmark container.
    final class SessionBenchmark {
        let stage: String
        var requests = 0
        var step = 0
        var maxCached = 0
        var maxCost = 0
        var anchors = [Int: ReaderCore.Anchor]()
        var expected = 0
        var checking = false
        var largestDelta = 0
        private func require(_ ok: Bool, _ note: String = "", line: Int = #line) {
            if !ok {
                print("FAILED", stage, step, line, note)
                fflush(stdout)
                exit(3)
            }
        }
        init(_ stage: String) {
            self.stage = stage
            precondition(["write", "restore", "open"].contains(stage))
        }
        private func file(_ n: Int) -> URL {
            Bundle.main.url(forResource: "loop-\(n)", withExtension: "md")!
        }
        func start() {
            let saved = Library.shared.restoring
            if stage == "write" {
                require(saved.isEmpty)
            } else {
                require(saved.count == 1 && saved[0].places.count == 10 && saved[0].active == 9)
                for (i, place) in saved[0].places.enumerated() {
                    require(place.ref.url == file(i + 1))
                    anchors[i + 1] = place.anchor!
                }
                require(Set(anchors.values.map { $0.progress }).count == 10)
            }
            expected = stage == "open" ? 3 : stage == "restore" ? 10 : 1
            checking = stage != "write"
            app.restoreWindows(stage == "open" ? [file(3)] : [])
            Bench.shared.desk = app.current!
            if stage == "write" { app.open(file(1)) }
            require(requests == 1)
        }
        func presented(_ desk: Desk) {
            guard let doc = desk.doc else { return }
            require(doc.source.url == file(expected) && desk.active.url == file(expected))
            let index = step
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) {
                guard index == self.step else { return }
                self.verify(desk, doc)
            }
        }
        private func verify(_ desk: Desk, _ doc: Snapshot) {
            let n = expected
            require(requests == step + 1 && desk.tabs.count == (checking ? 10 : n))
            require(desk.tabs.filter { $0.lease != nil }.count == 1)
            if checking {
                let saved = anchors[n]!
                let current = desk.reader.visibleAnchor!
                require(saved.navigation == true && current.navigation == true)
                require(desk.section == doc.headings[n * 3].id)
                let delta = abs(doc.restore(saved) - doc.restore(current))
                largestDelta = max(largestDelta, delta)
                require(current.fingerprint == saved.fingerprint && delta == 0, "anchor \(n) delta \(delta)")
                if stage == "write" {
                    require(desk.query == "tab-\(n)" && desk.exact == n.isMultiple(of: 2))
                    require(desk.active.back.count == 1)
                }
            } else {
                desk.query = "tab-\(n)"
                desk.exact = n.isMultiple(of: 2)
                desk.record()
                desk.reader.goToHeading(doc.headings[n * 3].block)
                anchors[n] = desk.reader.visibleAnchor!
            }
            step += 1
            let cache = SnapshotCache.shared
            maxCached = max(maxCached, cache.count)
            maxCost = max(maxCost, cache.totalCost)
            require(maxCached <= 3 && maxCost <= 48 << 20)
            if stage == "open" {
                if step == 1 {
                    app.open(file(n))
                    require(requests == 1 && desk.tabs.count == 10 && desk.active.url == file(3))
                    expected = 4
                    app.open(file(4))
                    return
                }
                require(requests == 2 && cache.count == 1)
                for tab in desk.tabs where tab !== desk.active { desk.close(tab) }
                require(cache.count == 0)
                desk.close(desk.active)
                require(cache.count == 0)
                try! Library.shared.removeTemporarySession()
                finish()
            } else if n == 10 && step > 10 {
                if stage == "write" {
                    require(maxCached == 3)
                    Library.shared.flush(wait: false)
                    Library.shared.flush()
                    require(Library.shared.restoring.first?.places.count == 10)
                } else {
                    Library.shared.flush()
                }
                finish()
            } else {
                if n == 10 { checking = true }
                expected = n == 10 ? 1 : n + 1
                app.open(file(expected))
            }
        }
        private func finish() {
            print("SESSION", stage, requests, maxCached, maxCost, largestDelta)
            fflush(stdout)
            NSApp.terminate(nil)
        }
    }
#endif
