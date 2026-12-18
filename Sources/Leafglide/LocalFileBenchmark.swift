#if LEAF_BENCH
    import AppKit
    import ReaderCore
    import ReaderRendering

    /// The file comes only from a Launch Services open event. No paths, queries,
    /// text, selections, or screenshots are written to the measurement log.
    final class LocalFileBenchmark {
        private weak var previousBody: NSString?
        private weak var previousReader: ReadingView?
        private weak var previousTab: Tab?
        let desk: Desk
        private func memory(_ stage: String) {
            var info = malloc_statistics_t()
            malloc_zone_statistics(nil, &info)
            row[stage + "Heap"] = Double(info.size_in_use) / 1_048_576
            row[stage + "Objects"] = Double(info.blocks_in_use)
            row[stage + "Allocated"] = Double(info.size_allocated) / 1_048_576
            row[stage + "Live"] = Double(
                [previousBody != nil, previousReader != nil, previousTab != nil].filter { $0 }.count)
        }
        var row = [String: Double]()
        var began = 0.0
        var steps = 0
        var painted = false
        let stress = ProcessInfo.processInfo.environment["LEAF_STRESS"]
        var work = [Double]()
        let paced = ProcessInfo.processInfo.environment["LEAF_PACED"] == "1"
        // Replay every distance in ScrollBenchmark when no display link is
        // available. This measures CPU work only, never screen refresh.
        let replay: Int = {
            switch ProcessInfo.processInfo.environment["LEAF_SCROLL_REPLAY"] {
            case "60": return 60
            case "120": return 120
            default: return 0
            }
        }()
        var replayStart: Double?
        var distance: CGFloat = 0
        let profile = ProcessInfo.processInfo.environment["LEAF_PROFILE"] == "1"
        var frames = [[Double]]()
        var delays = [Double]()
        var lastScheduled: CFTimeInterval?
        let rounds = min(20, max(1, Int(ProcessInfo.processInfo.environment["LEAF_REPEAT"] ?? "") ?? 1))
        var iteration = 0
        init(_ desk: Desk) { self.desk = desk }

        func later(_ delay: Double, _ task: @escaping () -> Void) {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: task)
        }
        func start() {
            if let stress, !stress.contains("/"),
                let url = Bundle.main.url(forResource: stress, withExtension: "md")
            {
                app.incoming = [url]
            }
            later(ProcessInfo.processInfo.environment["LEAF_HOLD"] == "1" ? 115 : Double(20 + 8 * rounds)) {
                self.finish(false)
            }
            waitForFile()
        }
        private func waitForFile() {
            guard let url = app.incoming.first else {
                later(0.03, waitForFile)
                return
            }
            guard url.isFileURL, ["md", "markdown", "mdown", "mkd"].contains(url.pathExtension.lowercased())
            else {
                finish(false)
                return
            }
            row["baseline"] = Bench.memory()
            memory("baseline")
            began = CACurrentMediaTime()
            Bench.shared.workerPeak = 0
            desk.open(Reference(url))
        }
        func present() {
            desk.window?.displayIfNeeded()
            CATransaction.flush()
        }
        func ready() {
            guard !painted, let doc = desk.doc else { return }
            painted = true
            previousBody = doc.body
            previousReader = desk.reader
            previousTab = desk.active
            present()
            row["openMs"] = (CACurrentMediaTime() - began) * 1000
            row["parserPeak"] = Bench.shared.workerPeak
            row["first"] = Bench.memory()
            memory("first")
            row["openPeak"] = Bench.memory(peak: true)
            row["bytes"] = Double(doc.source.size)
            row["blocks"] = Double(doc.blocks.count)
            row["headings"] = Double(doc.headings.count)
            row["tableRows"] = Double(
                doc.blocks.reduce(0) { sum, b in
                    if case .table(let grid) = b.kind { return sum + grid.rows.count }
                    return sum
                })
            later(stress == nil ? 1.0 : (stress == "S07" ? 1.5 : 0.5)) {
                self.row["after1"] = Bench.memory()
                self.row["pending"] = Double(self.desk.reader.mediaState.pending)
                self.row["images"] = Double(self.desk.reader.mediaState.graphs)
                self.row["formulas"] = Double(self.desk.reader.mediaState.formulas)
                if let rate = Int(ProcessInfo.processInfo.environment["LEAF_LOCAL_HZ"] ?? ""),
                    rate == 60 || rate == 120
                {
                    ScrollBenchmark(desk: self.desk, name: "Local", rate: rate).start()
                    return
                }
                self.scroll()
            }
        }
        private func scroll() {
            if let due = lastScheduled, profile {
                delays.append(max(0, CACurrentMediaTime() - due) * 1000)
            }
            let view = desk.reader
            let built = view.tileTime
            let detached = view.detachTime
            let added = view.tileCount
            let runs = view.runCount
            let slides = view.slidesCreated
            let start = CACurrentMediaTime()
            let clip = view.scrollView.contentView
            if replay == 0 {
                clip.scroll(to: NSPoint(x: 0, y: clip.bounds.minY + 92))
            } else {
                if replayStart == nil { replayStart = start }
                let t = Double(min(steps + 1, 8 * replay - steps - 1)) / Double(replay)
                let y = (t < 2 ? 1200 * t : 2400 + (t - 2) * 3600).rounded()
                clip.scroll(to: NSPoint(x: 0, y: max(0, clip.bounds.minY + y - distance)))
                distance = y
            }
            view.scrollView.reflectScrolledClipView(clip)
            let moved = CACurrentMediaTime()
            desk.window?.displayIfNeeded()
            let drawn = CACurrentMediaTime()
            CATransaction.flush()
            let end = CACurrentMediaTime()
            let total = (end - start) * 1000
            row["maxScrollMs"] = max(row["maxScrollMs"] ?? 0, total)
            work.append(total)
            if profile {
                frames.append([
                    total, (moved - start) * 1000, (drawn - moved) * 1000, (end - drawn) * 1000,
                    (view.tileTime - built) * 1000, (view.detachTime - detached) * 1000,
                    Double(view.tileCount - added), Double(view.runCount - runs),
                    Double(view.slidesCreated - slides), Double(view.liveRuns),
                ])
            }
            steps += 1
            if replay > 0, let replayStart {
                row["furthest"] = max(row["furthest"] ?? 0, Double(clip.bounds.minY))
                if !view.visiblePiecesMounted { row["gaps", default: 0] += 1 }
                if steps < replay * 8 {
                    let due = replayStart + Double(steps) / Double(replay)
                    lastScheduled = due
                    later(max(0, due - CACurrentMediaTime()), scroll)
                    return
                }
                row["replay"] = Double(replay)
                row["replayMs"] = (end - replayStart) * 1000
            } else if steps < 48 {
                if profile { lastScheduled = CACurrentMediaTime() + 0.01 }
                later(0.01, scroll)
                return
            }
            row["p95ScrollMs"] = work.sorted()[Int(ceil(Double(work.count) * 0.95)) - 1]
            row["reusedText"] = Double(view.reusedText)
            row["headerMs"] = view.headerMs
            row["headerCount"] = Double(view.headerCount)
            row["headerUses"] = Double(view.headerUses)
            row["pressure"] = view.underPressure ? 1 : 0
            row["reusedRows"] = Double(view.reusedRows)
            row["scroll"] = Bench.memory()
            row["offset"] = Double(clip.bounds.minY)
            desk.showFind(true)
            began = CACurrentMediaTime()
            desk.query = "0"
            later(0.01, found)
        }
        private func found() {
            if desk.searching {
                later(0.005, found)
                return
            }
            present()
            row["findMs"] = (CACurrentMediaTime() - began) * 1000
            row["findPeak"] = Bench.memory(peak: true)
            row["findMiB"] = Bench.memory()
            row["hits"] = Double(desk.hits.count)
            if let hit = desk.hits.last { desk.reader.jump(to: hit.location, flash: false) }
            guard stress != nil else {
                completeNavigation()
                return
            }
            pauseAfter("lastHit", middle)
        }
        // Keep the original rapid sequence by default. The paired trial
        // yields to the main run loop between otherwise identical actions.
        private func pauseAfter(_ stage: String, _ next: @escaping () -> Void) {
            if profile {
                memory(stage + "Active")
                row[stage + "Footprint"] = Bench.memory()
                row[stage + "Views"] = Double(desk.reader.liveRuns)
            }
            guard paced else {
                next()
                return
            }
            present()
            row[stage + "Immediate"] = Bench.memory()
            later(0.2) {
                self.row[stage + "Settled"] = Bench.memory()
                self.memory(stage + "Settled")
                next()
            }
        }
        private func middle() {
            guard let doc = desk.doc else {
                finish(false)
                return
            }
            let mid = CACurrentMediaTime()
            desk.reader.jump(to: doc.body.length / 2, flash: false)
            present()
            row["middleMs"] = (CACurrentMediaTime() - mid) * 1000
            row["middlePeak"] = Bench.memory(peak: true)
            row["middleMiB"] = Bench.memory()
            pauseAfter("middle", source)
        }
        private func source() {
            desk.showFind(false)
            let start = CACurrentMediaTime()
            desk.toggleMode()
            present()
            row["sourceMs"] = (CACurrentMediaTime() - start) * 1000
            row["sourcePeak"] = Bench.memory(peak: true)
            row["sourceMiB"] = Bench.memory()
            pauseAfter("source", backToReading)
        }
        private func backToReading() {
            let back = CACurrentMediaTime()
            desk.toggleMode()
            present()
            row["backMs"] = (CACurrentMediaTime() - back) * 1000
            row["backPeak"] = Bench.memory(peak: true)
            row["backMiB"] = Bench.memory()
            pauseAfter("back", endMarker)
        }
        private func endMarker() {
            guard let doc = desk.doc else {
                finish(false)
                return
            }
            let end = CACurrentMediaTime()
            let mark = Search.matches(in: doc.body, query: "GLIDE-END")
            row["marker"] = Double(mark.count)
            if let pos = mark.last { desk.reader.jump(to: pos.location, flash: false) }
            present()
            row["endSearchAndJumpMs"] = (CACurrentMediaTime() - end) * 1000
            row["endSearchAndJumpPeak"] = Bench.memory(peak: true)
            row["endSearchAndJumpMiB"] = Bench.memory()
            pauseAfter("marker", completeNavigation)
        }
        private func completeNavigation() {
            desk.reader.bottom()
            present()
            row["end"] = desk.reader.visibleAnchor?.progress ?? -1
            row["search"] = Bench.memory()
            desk.showFind(false)
            let duration = ProcessInfo.processInfo.environment["LEAF_HOLD"] == "1" ? 30.0 : 0.5
            later(duration) {
                self.row["reading"] = Bench.memory()
                self.memory("reading")
                self.desk.active.place?.anchor = nil
                let closeStart = CACurrentMediaTime()
                self.desk.close(self.desk.active)
                self.row["closeMs"] = (CACurrentMediaTime() - closeStart) * 1000
                self.later(1.0) {
                    self.row["closed1"] = Bench.memory()
                    self.memory("closed1")
                    self.row["closed1Elapsed"] = CACurrentMediaTime() - closeStart
                    if duration == 30 {
                        self.later(29) {
                            self.row["closed30"] = Bench.memory()
                            self.memory("closed30")
                            self.row["closed30Elapsed"] = CACurrentMediaTime() - closeStart
                            self.later(30) {
                                self.row["closed60"] = Bench.memory()
                                self.memory("closed60")
                                self.row["closed60Elapsed"] = CACurrentMediaTime() - closeStart
                                self.finish(true)
                            }
                        }
                    } else {
                        self.finish(true)
                    }
                }
            }
        }
        var done = false
        private func finish(_ ok: Bool) {
            if done { return }
            done = true
            row["peak"] = Bench.memory(peak: true)
            row["ok"] = ok ? 1 : 0
            var output: [String: Any] = row
            if profile {
                output["frames"] = frames
                output["delays"] = delays
            }
            print("LOCAL " + String(decoding: try! JSONSerialization.data(withJSONObject: output), as: UTF8.self))
            fflush(stdout)
            iteration += 1
            if iteration < rounds && ok {
                row = [:]
                work = []
                frames = []
                delays = []
                replayStart = nil
                distance = 0
                lastScheduled = nil
                steps = 0
                painted = false
                done = false
                later(0.1, waitForFile)
            } else {
                NSApp.terminate(nil)
            }
        }
    }
#endif
