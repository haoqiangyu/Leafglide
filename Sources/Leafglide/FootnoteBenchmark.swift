#if LEAF_BENCH
    import AppKit
    import ReaderCore
    import ReaderRendering

    @MainActor struct FootnoteBenchmark {
        let desk: Desk
        func run() async {
            do {
                let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                defer { try? FileManager.default.removeItem(at: directory) }
                let driver = ModeBenchmark(desk: desk)
                for collision in [false, true] {
                    let path = directory.appendingPathComponent(collision ? "headings.md" : "repeat.md")
                    var content = collision ? "# fn-1\n\n# ref-1\n\n" : "# Appendix\n\n"
                    for i in 0..<12000 { content += "P\(i) 🧭 示例[^a] text.\n\n" }
                    content += "[^a]: EndNote\n\n" + String(repeating: "更多内容\n\n", count: 48)
                    try Data(content.utf8).write(to: path)
                    desk.open(Reference(path))
                    try await driver.wait { desk.doc?.source.url == path }
                    if desk.source { desk.toggleMode() }
                    guard let doc = desk.doc else { throw ModeBenchmark.Issue.count }
                    let view = desk.reader
                    let definition = doc.body.range(of: "[1] EndNote").location
                    guard definition != NSNotFound else { throw ModeBenchmark.Issue.count }
                    var reached = 0, returned = 0, presses = 0, times = [Double]()
                    for i in 1...50 {
                        let marker = doc.body.range(of: "P\(i * 233) 🧭 示例")
                        guard marker.location != NSNotFound else { throw ModeBenchmark.Issue.hit }
                        let from = NSMaxRange(marker)
                        view.jump(to: from)
                        try await driver.wait { true }
                        func press(_ location: Int, _ target: Int) -> Bool {
                            let start = CACurrentMediaTime()
                            guard view.pressNoteForCheck(location + 1) else { return false }
                            presses += 1
                            times.append((CACurrentMediaTime() - start) * 1000)
                            return view.pointVisible(target) && view.coordinates!.restore(view.visibleAnchor) == target
                        }
                        if press(from, definition) { reached += 1 } else { view.jump(to: definition) }
                        if i % 5 == 0 {
                            desk.toggleMode()
                            desk.toggleMode()
                            try await driver.wait { !desk.searching }
                        }
                        if press(definition, from) { returned += 1 }
                        await Task.yield()
                    }
                    let stats: [String: Any] = [
                        "collision": collision, "reached": reached, "returned": returned, "presses": presses,
                        "ms": times, "peak": Bench.memory(peak: true), "headings": doc.headings.count,
                        "textKit2": view.usesTextKit2,
                    ]
                    print("NOTES", String(decoding: try JSONSerialization.data(withJSONObject: stats), as: UTF8.self))
                    fflush(stdout)
                    desk.close(desk.active)
                }
                NSApp.terminate(nil)
            } catch {
                print("NOTES_ERROR", error)
                fflush(stdout)
                exit(2)
            }
        }
    }
#endif
