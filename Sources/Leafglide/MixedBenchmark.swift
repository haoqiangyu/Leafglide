#if LEAF_BENCH
    import AppKit
    import ReaderCore
    import ReaderRendering

    extension ViewportBenchmark {
        @MainActor func mixed() async {
            guard let doc = desk.doc, let window = desk.window,
                case .table(let grid) = doc.blocks[0].kind, grid.align.count == 80
            else { exit(2) }
            let view = desk.reader
            let short = ProcessInfo.processInfo.environment["LEAF_SHORT"] != nil
            let row = grid.rows[grid.rows.count / 2]
            let reads = desk.readCount
            let parses = desk.parseCount
            let formulas = doc.blocks[0].spans.filter {
                if case .math = $0.style { return true }
                return false
            }.count
            var events = [[String: Any]]()
            func sample(_ kind: String, _ index: Int, _ perform: () -> Void) {
                let start = CACurrentMediaTime()
                let old = view.runCount
                perform()
                window.contentView?.layoutSubtreeIfNeeded()
                window.displayIfNeeded()
                CATransaction.flush()
                let duration = (CACurrentMediaTime() - start) * 1000
                events.append([
                    "kind": kind, "index": index, "ms": duration, "live": view.liveRuns,
                    "added": view.runCount - old, "row": view.rowMetrics(at: row[40].location),
                    "footprint": Bench.memory(), "peak": Bench.memory(peak: true),
                ])
            }
            func check(_ target: NSRange) {
                let i = events.count - 1
                events[i]["visible"] = view.pointVisible(target.location)
                events[i]["copy"] = view.selectedText == doc.copy(target)
                events[i]["hit"] = view.reflowHit(target)
            }
            sample("jump", 40) { view.jump(to: row[40].location, y: 160, flash: false) }
            view.selectForReflow(row[40])
            check(row[40])
            let half = short ? 4 : 40
            for n in 0...half * 2 {
                var measurement = [Double]()
                sample("pan", n) { measurement = view.sweep(to: Double(min(n, 2 * half - n)) / Double(half)) }
                events[events.count - 1]["horizontal"] = measurement
                try? await Task.sleep(nanoseconds: 8_000_000)
            }
            for col in [79, 40] {
                if short && col == 40 { break }
                let target = row[col]
                sample("jump", col) { view.jump(to: target.location, y: 160, flash: false) }
                view.selectForReflow(target)
                check(target)
                for size in short ? [23, 16] : [17, 20, 23, 26, 28, 24, 20, 16, 12, 16] {
                    sample("resize", size) {
                        desk.library.options.size = Double(size)
                        desk.render()
                    }
                    check(target)
                    try? await Task.sleep(nanoseconds: 10_000_000)
                }
            }
            view.selectAll(true)
            let result: [String: Any] = [
                "name": name, "rows": grid.rows.count, "formulas": formulas, "steps": events,
                "all": view.selectedText == doc.copy(), "textKit": view.usesTextKit2,
                "reads": desk.readCount - reads, "parses": desk.parseCount - parses,
                "peak": Bench.memory(peak: true),
            ]
            print("MIXED " + String(decoding: try! JSONSerialization.data(withJSONObject: result), as: UTF8.self))
            fflush(stdout)
            NSApp.terminate(nil)
        }
    }
#endif
