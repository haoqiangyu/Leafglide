#if LEAF_BENCH
    import AppKit
    import ReaderCore
    import ReaderRendering

    struct ViewportBenchmark {
        let desk: Desk
        let name: String

        @MainActor func zoom() async {
            guard let doc = desk.doc, let window = desk.window else { exit(2) }
            let view = desk.reader
            let reads = desk.readCount
            let parses = desk.parseCount
            var targets = [NSRange]()
            if name == "C06" || name == "S13" || name == "W01" {
                guard case .table(let grid) = doc.blocks[0].kind else { exit(2) }
                let middle = grid.rows[grid.rows.count / 2]
                targets = [middle[middle.count / 2], middle[middle.count - 1]]
            } else {
                targets = [Search.matches(in: doc.body, query: "GLIDE-END")[0]]
            }
            var samples = [[Double]]()
            for (group, target) in targets.enumerated() {
                view.jump(to: target.location, y: 180, flash: false)
                view.selectForReflow(target)
                let expected = doc.copy(target)
                guard view.pointVisible(target.location), view.selectedText == expected else {
                    print("ZOOM_ERROR initial", name, group)
                    fflush(stdout)
                    exit(2)
                }
                for i in 0..<48 {
                    let runs = view.runCount
                    let slides = view.slidesCreated
                    let start = CACurrentMediaTime()
                    var options = desk.library.options
                    let step = i % 24
                    options.size = Double(16 + min(step + 1, 23 - step))
                    if i >= 24 {
                        options.spacing = step % 2 == 0 ? 1.9 : 1.6
                        options.width = step % 4 == 0 ? 620 : 800
                        options.theme = step % 4 < 2 ? 2 : 1
                    }
                    desk.library.options = options
                    desk.render()
                    window.contentView?.layoutSubtreeIfNeeded()
                    window.displayIfNeeded()
                    CATransaction.flush()
                    let ms = (CACurrentMediaTime() - start) * 1000
                    samples.append([
                        Double(group), ms, view.pointVisible(target.location) ? 1 : 0,
                        view.selectedText == expected ? 1 : 0, view.reflowHit(target) ? 1 : 0,
                        Double(view.liveRuns), Double(view.runCount - runs), Double(view.slidesCreated - slides),
                    ])
                    try? await Task.sleep(nanoseconds: 10_000_000)
                }
            }
            let result: [String: Any] = [
                "name": name, "samples": samples, "peakMiB": Bench.memory(peak: true),
                "textKit2": view.usesTextKit2, "reads": desk.readCount - reads,
                "parses": desk.parseCount - parses,
            ]
            print("ZOOM " + String(decoding: try! JSONSerialization.data(withJSONObject: result), as: UTF8.self))
            fflush(stdout)
            NSApp.terminate(nil)
        }

        @MainActor func run() async {
            if ProcessInfo.processInfo.environment["LEAF_VIEWPORT"] == "mixed" {
                await mixed()
                return
            }
            if ProcessInfo.processInfo.environment["LEAF_VIEWPORT"] == "zoom" {
                await zoom()
                return
            }
            guard let doc = desk.doc, let window = desk.window else { exit(2) }
            let view = desk.reader
            var samples = [[Double]]()
            var missing = [Int]()
            func present() {
                window.contentView?.layoutSubtreeIfNeeded()
                window.displayIfNeeded()
                CATransaction.flush()
            }
            let target = Search.matches(in: doc.body, query: "GLIDE-END")
            precondition(target.count == 1)
            let mark = target[0].location
            view.search(target, index: 0, jump: true)
            present()
            let found = view.pointVisible(mark)
            if name == "S13" || name == "C06" || name == "W01" {
                let block = doc.blocks.first {
                    if case .table = $0.kind { return true }
                    return false
                }!
                view.jump(to: block.range.location + block.range.length / 2, flash: false)
                present()
                for n in 0..<81 {
                    let t = CACurrentMediaTime()
                    let info = view.sweep(to: Double(min(n, 80 - n)) / 40)
                    present()
                    let ms = (CACurrentMediaTime() - t) * 1000
                    precondition(info.count == 4)
                    samples.append([0, ms] + info)
                    try? await Task.sleep(nanoseconds: 10_000_000)
                }
                view.jump(to: mark, flash: false)
                present()
            }
            for n in 0..<60 {
                let t = CACurrentMediaTime()
                let phase: Double
                if n < 40 {
                    phase = 1
                    let width = CGFloat(1200 - min(n + 1, 39 - n) * 23)
                    var rect = window.frame
                    rect.size.width = width
                    window.setFrame(rect, display: true)
                } else {
                    phase = 2
                    if name == "C04" {
                        desk.library.options.wrap.toggle()
                    } else {
                        desk.library.options.size = Double(16 + min(n - 39, 59 - n))
                    }
                    desk.render()
                }
                present()
                let ms = (CACurrentMediaTime() - t) * 1000
                let visible = view.pointVisible(mark)
                if !visible { missing.append(n) }
                samples.append([
                    phase, ms, view.scrollView.bounds.width, window.frame.width, visible ? 1 : 0, Double(view.liveRuns),
                ])
                try? await Task.sleep(nanoseconds: 10_000_000)
            }
            view.selectAll(true)
            let copied = view.selectedText == doc.copy()
            let result: [String: Any] = [
                "name": name, "samples": samples, "copied": copied, "found": found,
                "lostAt": missing, "peakMiB": Bench.memory(peak: true), "textKit2": view.usesTextKit2,
            ]
            print(
                "VIEWPORT " + String(decoding: try! JSONSerialization.data(withJSONObject: result), as: UTF8.self)
            )
            fflush(stdout)
            NSApp.terminate(nil)
        }
    }
#endif
