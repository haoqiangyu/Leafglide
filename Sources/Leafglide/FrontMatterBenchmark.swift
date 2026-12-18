#if LEAF_BENCH
    import AppKit
    import ReaderCore
    import ReaderRendering

    @MainActor struct FrontMatterBenchmark {
        let desk: Desk

        func pane(in view: NSView) -> ReadingView? {
            if view.identifier?.rawValue == "Leafglide.frontMatter" { return (view as? ReaderScroller)?.reader }
            for child in view.subviews {
                if let found = pane(in: child) { return found }
            }
            return nil
        }

        func run(_ mode: String) async {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".md")
            do {
                let value: String
                switch mode {
                case "many": value = "title: needle\n" + String(repeating: "a: x\n", count: 13000)
                case "wide": value = "title: needle" + String(repeating: "甲🧭", count: 21500)
                case "broken": value = "title: \"needle"
                case "flow": value = "tags: [\n  needle,\n  beta\n]"
                default: throw ModeBenchmark.Issue.count
                }
                let header = "---\n" + value + "\n---\n"
                let content =
                    header + "\n# After\n\n" + String(repeating: "本文内容 ", count: 95000) + "\n\nGLIDE-END"
                try Data(content.utf8).write(to: url)
                let driver = ModeBenchmark(desk: desk)
                var r = [String: Double]()
                func elapsed(_ t: Double) -> Double { (CACurrentMediaTime() - t) * 1000 }
                let start = CACurrentMediaTime()
                desk.open(Reference(url))
                try await driver.wait { desk.doc?.source.url == url }
                guard let doc = desk.doc, let window = desk.window else { throw ModeBenchmark.Issue.hit }
                r["openMs"] = elapsed(start)
                r["bytes"] = Double(doc.source.size)
                r["header"] = Double(header.utf16.count)
                r["workerPeak"] = Bench.shared.workerPeak
                r["initial"] = Bench.memory()
                r["folded"] = doc.metadata == header ? 1 : 0
                if let raw = doc.metadata {
                    desk.copy(raw)
                    guard Transfer.shared.pasteboard.string(forType: .string) == header else {
                        throw ModeBenchmark.Issue.hit
                    }
                    for index in 0..<3 {
                        for flag in [true, false] {
                            let t = CACurrentMediaTime()
                            desk.meta = flag
                            try await Task.sleep(nanoseconds: 8_000_000)
                            window.layoutIfNeeded()
                            window.displayIfNeeded()
                            CATransaction.flush()
                            let key = (flag ? "expand" : "collapse") + String(index)
                            r[key] = elapsed(t)
                            r[key + "Live"] = Bench.memory()
                            try await Task.sleep(nanoseconds: 75_000_000)
                            if flag, index == 0, let root = window.contentView,
                                let view = pane(in: root)
                            {
                                view.selectAll(true)
                                guard view.selectedText.utf8.elementsEqual(raw.utf8), view.scrollView.visibleRect.height > 0
                                else { throw ModeBenchmark.Issue.hit }
                                let target = NSRange(location: raw.utf16.count - 4, length: 3)
                                let tick = CACurrentMediaTime()
                                view.jump(to: target.location, flash: false)
                                view.selectForContinuity(target)
                                guard view.selectedText == "---" else { throw ModeBenchmark.Issue.hit }
                                try await Task.sleep(nanoseconds: 16_000_000)
                                window.displayIfNeeded()
                                r["endVisible"] = view.pointVisible(target.location) ? 1 : 0
                                r["endMs"] = elapsed(tick)
                                r["endLive"] = Bench.memory()
                                r["height"] = Double(view.documentView?.frame.height ?? 0)
                                r["width"] = view.frame.width
                            }
                        }
                    }
                }
                r["bodyCopy"] = doc.copy().contains("needle") ? 1 : 0
                desk.showFind(true)
                desk.query = "needle"
                for phase in ["body", "source", "back"] {
                    if phase != "body" { desk.toggleMode() }
                    try await driver.wait { !desk.searching }
                    r[phase] = Double(desk.hits.count)
                }
                desk.showFind(false)
                desk.close(desk.active)
                try await Task.sleep(nanoseconds: 120_000_000)
                r["closed"] = Bench.memory()
                r["peak"] = Bench.memory(peak: true)
                try FileManager.default.removeItem(at: url)
                print(
                    "FRONT", mode, String(decoding: try JSONSerialization.data(withJSONObject: r), as: UTF8.self))
                fflush(stdout)
                NSApp.terminate(nil)
            } catch {
                try? FileManager.default.removeItem(at: url)
                print("FRONT_ERROR", mode, error)
                fflush(stdout)
                exit(2)
            }
        }
    }
#endif
