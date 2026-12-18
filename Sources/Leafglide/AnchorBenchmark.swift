#if LEAF_BENCH
    import AppKit
    import ReaderCore
    import ReaderRendering

    @MainActor final class AnchorBenchmark {
        private let desk: Desk
        init(_ desk: Desk) { self.desk = desk }
        private func fail(_ stage: String) -> Never {
            print("ANCHOR_ERROR", stage)
            fflush(stdout)
            exit(3)
        }
        private func wait(_ previous: UUID?) async throws {
            let start = CACurrentMediaTime()
            while desk.doc?.revision == previous || desk.parseJob != nil || desk.reader.visibleAnchor == nil {
                if CACurrentMediaTime() - start > 8 { fail("timeout " + desk.error) }
                try await Task.sleep(nanoseconds: 3_000_000)
            }
            desk.window?.displayIfNeeded()
            CATransaction.flush()
        }
        struct Sample {
            let id: String, prefix: String, edit: String, unit: String, logical: String, suffix: String
            let count: Int
            let target: Int
            init(
                _ id: String, _ prefix: String, _ edit: String, _ unit: String, _ logical: String,
                _ suffix: String, _ count: Int, _ target: Int
            ) {
                self.id = id
                self.prefix = prefix
                self.edit = edit
                self.unit = unit
                self.logical = logical
                self.suffix = suffix
                self.count = count
                self.target = target
            }
            func text(_ step: Int) -> String {
                prefix + (step == 1 ? edit : "") + String(repeating: unit, count: count) + suffix
                    + (step == 3 ? "\n\n" + String(repeating: "附录\n\n", count: 500) : "")
            }
            func positions(_ body: NSString) -> [Int] {
                let first = body.range(of: logical, options: .literal).location
                guard first != NSNotFound else { return [] }
                return (1...19).map { first + ($0 * count / 20) * logical.utf16.count + target }
            }
        }
        private func sample(_ s: Sample, _ file: URL) async throws -> [[String: Any]] {
            try Data(s.text(0).utf8).write(to: file)
            desk.open(Reference(file))
            try await wait(nil)
            var results = [[String: Any]]()
            for step in 1...4 {
                let offsets = s.positions(desk.doc!.body)
                guard offsets.count == 19 else { fail("fixture " + s.id) }
                let previous = desk.doc!.revision
                let start = CACurrentMediaTime()
                let saved = offsets.map { desk.doc!.anchor($0)! }
                let captureMs = (CACurrentMediaTime() - start) * 1000
                let bytes = try JSONEncoder().encode(saved)
                let anchors = try JSONDecoder().decode([ReaderCore.Anchor].self, from: bytes)
                let sample = [6, 12, 9, 11][step - 1]
                desk.reader.jump(to: offsets[sample], y: 90, flash: false)
                let y = desk.reader.visibleAnchor!.y
                let data = Data(s.text(step).utf8)
                let time = CACurrentMediaTime()
                try data.write(to: file, options: step.isMultiple(of: 2) ? [] : .atomic)
                try await wait(previous)
                let ms = (CACurrentMediaTime() - time) * 1000
                let doc = desk.doc!
                let expected = s.positions(doc.body)
                guard expected.count == 19, desk.error.isEmpty, desk.reader.usesTextKit2 else { fail("display") }
                let current = desk.reader.visibleAnchor!
                let actual = doc.restore(current)
                let mark = CACurrentMediaTime()
                let recovered = anchors.map { doc.restore($0) }
                let cost = (CACurrentMediaTime() - mark) * 1000
                let delta = zip(expected, recovered).map { abs($0 - $1) }
                let row: [String: Any] = [
                    "step": step, "captureMs": captureMs, "encodedBytes": bytes.count,
                    "ms": ms, "restoreMs": cost, "correct": delta.filter { $0 == 0 }.count,
                    "maxOffset": delta.max()!,
                    "visibleOffset": abs(expected[sample] - actual), "y": abs(y - current.y),
                    "visible": desk.reader.pointVisible(expected[sample]), "footprint": Bench.memory(),
                    "peak": Bench.memory(peak: true),
                ]
                results.append(row)
                print("LOG", s.id, step, row["correct"]!, row["visibleOffset"]!, row["visible"]!, cost)
                fflush(stdout)
            }
            desk.close(desk.active)
            return results
        }
        func run() async {
            do {
                let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
                defer { try? FileManager.default.removeItem(at: root) }
                let more = String(repeating: "前置文本\n\n", count: 500)
                let cases = [
                    Sample("flat", "# 日志\n\n", more, "已同步\n\n", "已同步\n", "\n结束", 40000, 1),
                    Sample(
                        "headings", "# 周报\n\n", String(repeating: "## 重复\n\n新增\n\n", count: 250),
                        "## 重复\n\n状态\n\n", "重复\n状态\n", "\n结束", 18000, 3),
                    Sample(
                        "code", "# 脚本\n\n```txt\n", String(repeating: "prefix\n", count: 1000),
                        "line 000000000\n", "line 000000000\n", "```\n\n结束", 100000, 4),
                    Sample(
                        "table", "# 统计\n\n|a|b|\n|---|---|\n", String(repeating: "|new|10|\n", count: 1000),
                        "|foo|100|\n", "foo\t100\n", "\n结束", 35000, 1),
                    Sample(
                        "unicode", "# 记录\n\n", String(repeating: "追加👨‍👩‍👧‍👦\n", count: 1000),
                        "消息👩🏽‍💻e\u{301}中 ", "消息👩🏽‍💻e\u{301}中 ", "\n\n结束", 30000, 2),
                ]
                var traces = [String: [[String: Any]]]()
                for s in cases { traces[s.id] = try await sample(s, root.appendingPathComponent(s.id + ".md")) }
                print(
                    "ANCHORS", String(decoding: try JSONSerialization.data(withJSONObject: traces), as: UTF8.self)
                )
                fflush(stdout)
                NSApp.terminate(nil)
            } catch { fail("setup") }
        }
    }
#endif
