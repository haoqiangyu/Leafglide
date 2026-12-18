#if LEAF_BENCH
    import AppKit
    import ReaderCore
    import ReaderRendering

    @MainActor struct ModeBenchmark {
        let desk: Desk
        enum Issue: Error { case timeout, count, hit }
        func wait(_ condition: () -> Bool) async throws {
            let start = CACurrentMediaTime()
            while !condition() {
                if CACurrentMediaTime() - start > 14 { throw Issue.timeout }
                try await Task.sleep(nanoseconds: 2_000_000)
            }
            desk.window?.displayIfNeeded()
            CATransaction.flush()
        }
        func run() async {
            do {
                let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                defer { try? FileManager.default.removeItem(at: directory) }
                let cases: [(String, String, String, String, Int, Int, Int)] = [
                    ("directory", "# Report\n\n", "[needle](needle.md) ", "\n", 20000, 2, 0),
                    ("crlf", "```txt\r\n", "entry 🧭 needle 中文\r\n", "```\r\n", 100000, 1, 0),
                    ("indented", "## Code\n\n", "    item needle e\u{301}\r\n", "\n", 36000, 1, 0),
                    ("quoted", "> ```txt\n", "> body needle 🧪\n", "> ```\n", 25000, 1, 0),
                    ("formula", "# Math\n\n", "🧭 $abcdefghijklmnopqrst$ needle okay\n\n", "\n", 12000, 1, 0),
                    ("entity", "# Prose\n\n", "&amp; &copy; &gt; \\* \\# needle value\n\n", "\n", 12000, 1, 0),
                    ("escaped", "# Flags\n\n", "first \\* \\[ \\] \\* \\! needle report\n\n", "\n", 12000, 1, 0),
                    (
                        "table", "| Element | Other |\n|---|---|\n", "| inline $x_2$ needle | 200 |\n", "\n",
                        15000, 1, 0
                    ),
                    (
                        "folded", "", "<details><summary>title</summary><p>needle</p></details>\n", "\n", 12000,
                        1, 0
                    ),
                    ("headers", "---\ntitle: needle\n---\n\n", "# needle 中文\n\n", "\n", 10000, 1, 1),
                ]
                for (name, header, line, tail, n, stride, extra) in cases {
                    let path = directory.appendingPathComponent(name + ".md")
                    try Data((header + String(repeating: line, count: n) + tail).utf8).write(to: path)
                    desk.open(Reference(path))
                    try await wait { desk.doc?.source.url == path }
                    if desk.source { desk.toggleMode() }
                    desk.showFind(true)
                    desk.query = "needle"
                    try await wait { !desk.searching }
                    guard let doc = desk.doc, desk.hits.count == n else { throw Issue.count }
                    let index = n * 3 / 4
                    desk.next(index - desk.match)
                    let view = desk.reader
                    let hit = desk.hits[index]
                    guard view.pointVisible(hit.location) else { throw Issue.hit }
                    view.selectForContinuity(hit)
                    var stats: [String: Double] = ["bytes": Double(doc.source.size), "n": Double(n)]
                    func measure(_ phase: String, expected: Int) async throws {
                        let start = CACurrentMediaTime()
                        desk.toggleMode()
                        try await wait { !desk.searching }
                        stats[phase + "Ms"] = (CACurrentMediaTime() - start) * 1000
                        guard desk.hits.count == (desk.source ? n * stride + extra : n) else { throw Issue.count }
                        let p = desk.hits[expected].location
                        let pos = view.coordinates!.restore(view.visibleAnchor)
                        stats[phase + "Delta"] = Double(pos - p)
                        stats[phase + "Match"] = Double(desk.match)
                        stats[phase + "Expected"] = Double(expected)
                        stats[phase + "Visible"] = view.pointVisible(p) ? 1 : 0
                        stats[phase + "Selected"] = view.selectedText == "needle" ? 1 : 0
                        stats[phase + "Count"] = Double(desk.hits.count)
                        stats[phase + "Live"] = Bench.memory()
                    }
                    let raw = index * stride + extra
                    try await measure("source", expected: raw)
                    view.escapeForCheck()
                    desk.next(raw - desk.match)
                    view.selectForContinuity(desk.hits[raw])
                    try await measure("read", expected: index)
                    view.escapeForCheck()
                    desk.next(1)
                    stats["next"] =
                        desk.match == index + 1 && view.pointVisible(desk.hits[index + 1].location) ? 1 : 0
                    desk.next(index - desk.match)
                    desk.toggleMode()
                    desk.toggleMode()
                    try await wait { !desk.searching }
                    stats["rapid"] = desk.match == index && view.pointVisible(hit.location) ? 1 : 0
                    stats["same"] = desk.doc?.revision == doc.revision && view.usesTextKit2 ? 1 : 0
                    stats["peak"] = Bench.memory(peak: true)
                    print(
                        "MODES", name,
                        String(decoding: try JSONSerialization.data(withJSONObject: stats), as: UTF8.self))
                    fflush(stdout)
                    desk.showFind(false)
                    desk.close(desk.active)
                }
                NSApp.terminate(nil)
            } catch {
                print("MODES_ERROR", error)
                fflush(stdout)
                exit(2)
            }
        }
    }
#endif
