#if LEAF_BENCH
    import AppKit
    import ReaderCore
    import ReaderRendering

    @MainActor struct MediaSearchBenchmark {
        let desk: Desk
        func run() async {
            let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".md")
            defer { try? FileManager.default.removeItem(at: path) }
            do {
                let driver = ModeBenchmark(desk: desk)
                let long = ProcessInfo.processInfo.environment["LEAF_OBJECTS_LONG"] == "1"
                let pad = long ? String(repeating: "encode0123456789", count: 40) + " " : ""
                let para = pad + "🧭 混排 ƒ before $secretXYZ$ after café 👩🏽‍💻\n\n"
                let graph = "```mermaid\ngraph TD\nS-->TargetXYZ\n```\n\n"
                let batch = String(repeating: para, count: 12) + "$$x^2$$\n\n" + graph
                try Data(String(repeating: batch, count: 1200).utf8).write(to: path)
                desk.open(Reference(path))
                try await driver.wait { desk.doc?.source.url == path }
                let zh = desk.library.chinese
                let equation = zh ? "公式" : "Equation"
                let diagram = zh ? "图表" : "diagram"
                let view = desk.reader
                guard let doc = desk.doc else { throw ModeBenchmark.Issue.hit }
                desk.showFind(true)
                var stats: [String: Double] = ["bytes": Double(doc.source.size), "start": Bench.memory()]
                func probe(_ name: String, _ query: String, _ copy: String? = nil) async throws {
                    let t = CACurrentMediaTime()
                    desk.query = query
                    try await driver.wait { !desk.searching }
                    stats[name + "Ms"] = (CACurrentMediaTime() - t) * 1000
                    stats[name] = Double(desk.hits.count)
                    stats[name + "Bytes"] = Double(desk.hits.storageBytes)
                    stats[name + "Peak"] = Bench.memory(peak: true)
                    if let copy, let range = desk.hits.last {
                        desk.next(desk.hits.count - 1 - desk.match)
                        try await driver.wait { !desk.searching }
                        stats[name + "Copy"] = doc.copy(range).trimmingCharacters(in: .newlines) == copy ? 1 : 0
                        stats[name + "Index"] = Double(desk.match)
                        stats[name + "Visible"] = view.pointVisible(range.location) ? 1 : 0
                    }
                }
                try await probe("formula", equation, "x^2")
                try await probe("diagram", diagram, "graph TD\nS-->TargetXYZ")
                try await probe("brand", "Mermaid", "graph TD\nS-->TargetXYZ")
                try await probe("phrase", "before \(equation) after", "before secretXYZ after")
                try await probe("literal", "ƒ", "ƒ")
                try await probe("tex", "secretXYZ")
                try await probe("graph", "TargetXYZ")
                desk.toggleMode()
                try await driver.wait { !desk.searching }
                stats["graphSource"] = Double(desk.hits.count)
                try await probe("texSource", "secretXYZ")
                desk.toggleMode()
                try await driver.wait { !desk.searching }
                stats["back"] = Double(desk.hits.count)
                for _ in 0..<10 {
                    desk.query = "a"
                    desk.query = equation
                    desk.query = diagram
                }
                try await driver.wait { !desk.searching }
                stats["rapid"] = Double(desk.hits.count)
                desk.library.options.language = zh ? 2 : 1
                desk.render()
                try await driver.wait { !desk.searching }
                stats["language"] = Double(desk.hits.count)
                desk.library.options.language = zh ? 1 : 2
                desk.render()
                try await driver.wait { !desk.searching }
                stats["restored"] = Double(desk.hits.count)
                stats["live"] = Bench.memory()
                stats["peak"] = Bench.memory(peak: true)
                print(
                    "OBJECTS", zh ? "zh" : "en",
                    String(decoding: try JSONSerialization.data(withJSONObject: stats), as: UTF8.self))
                fflush(stdout)
                NSApp.terminate(nil)
            } catch {
                print("OBJECTS_ERROR", error)
                fflush(stdout)
                exit(2)
            }
        }
    }
#endif
