#if LEAF_BENCH
    import AppKit
    import ReaderCore
    import ReaderRendering

    @MainActor final class ContinuityBenchmark {
        let desk: Desk
        private let bodies = NSHashTable<NSObject>.weakObjects()
        private let readers = NSHashTable<ReadingView>.weakObjects()
        private let cold = ProcessInfo.processInfo.environment["LEAF_CONTINUITY"] == "cold"
        private func simulatePressure() {
            if cold {
                SnapshotCache.shared.pressureForCheck(.warning)
                ReadingView.pressureForCheck(.warning)
            }
        }
        init(_ desk: Desk) { self.desk = desk }

        private func wait(_ label: String, until ready: () -> Bool) async throws {
            let start = CACurrentMediaTime()
            while !ready() {
                if CACurrentMediaTime() - start > 12 { fail(label) }
                try await Task.sleep(nanoseconds: 5_000_000)
            }
            desk.window?.displayIfNeeded()
            CATransaction.flush()
        }

        private func fail(_ label: String) -> Never {
            print("CONTINUITY_ERROR", label)
            fflush(stdout)
            exit(3)
        }

        private func sample(
            _ folder: URL, name: String, header: String, line: String, end: String, raw: Bool, count: Int
        ) async throws -> [[String: Any]] {
            let file = folder.appendingPathComponent(name + ".md")
            let tabURL = folder.appendingPathComponent("second.md")
            let before = count / 2
            let addition = 1000
            let data = Data((header + String(repeating: line, count: count) + end).utf8)
            let expanded = Data(
                (header
                    + String(repeating: line.replacingOccurrences(of: "entry", with: "added"), count: addition)
                    + String(repeating: line, count: count) + end).utf8)
            try data.write(to: file)
            desk.open(Reference(file))
            try await wait("open") { self.desk.doc?.source.url == file }
            simulatePressure()
            bodies.add(desk.doc!.lifetime)
            readers.add(desk.reader)
            if raw { desk.toggleMode() }
            desk.showFind(true)
            desk.query = "needle"
            try await wait("first count") { !self.desk.searching && self.desk.hits.count == count }
            let tab = desk.active
            func go(_ index: Int) {
                desk.next(index - desk.match)
                if !desk.reader.pointVisible(desk.hits[index].location) { fail(name + " setup") }
            }
            var records = [[String: Any]]()
            func record(_ label: String, _ expected: Int, _ start: Double) {
                if name == "metadata", desk.doc?.metadata == nil { fail("unhidden metadata") }
                bodies.add(desk.doc!.lifetime)
                readers.add(desk.reader)
                let p = desk.hits[expected].location
                let correct = desk.match == expected
                let visible = desk.reader.pointVisible(p)
                let selection = desk.reader.selectedText
                let elapsed = (CACurrentMediaTime() - start) * 1000
                desk.next(1)
                let next =
                    desk.match == expected + 1 && desk.reader.pointVisible(desk.hits[expected + 1].location)
                records.append([
                    "event": label, "correct": correct, "visible": visible, "next": next,
                    "selection": selection == "needle", "empty": selection.isEmpty, "busy": desk.busy,
                    "count": desk.hits.count, "expected": expected, "ms": elapsed,
                    "peak": Bench.memory(peak: true), "footprint": Bench.memory(),
                    "pool": ReadingView.recycledCount, "bodies": bodies.allObjects.count,
                    "readers": readers.allObjects.count, "parses": desk.parseCount,
                    "kit": desk.reader.usesTextKit2,
                ])
            }
            for (label, from, to, bytes, atomic) in [
                ("insert", before, before + addition, expanded, true),
                ("remove", before + addition, before, data, false),
            ] {
                go(from)
                let revision = desk.doc!.revision
                let t = CACurrentMediaTime()
                try bytes.write(to: file, options: atomic ? .atomic : [])
                try await wait(label) {
                    self.desk.doc?.revision != revision && !self.desk.searching
                        && self.desk.hits.count == count + to - before
                }
                record(label, to, t)
            }
            for changed in [false, true] {
                go(before)
                desk.reader.selectForContinuity(desk.hits[before])
                guard desk.reader.selectedText == "needle", desk.busy else { fail("selection") }
                simulatePressure()
                desk.open(Reference(tabURL))
                try await wait("switch away") { self.desk.doc?.source.url == tabURL }
                if changed { try expanded.write(to: file, options: .atomic) }
                let t = CACurrentMediaTime()
                desk.activate(tab)
                try await wait("return") {
                    self.desk.doc?.source.url == file && !self.desk.searching
                        && self.desk.hits.count == count + (changed ? addition : 0)
                }
                record(changed ? "changedTab" : "sameTab", before + (changed ? addition : 0), t)
                desk.reader.escapeForCheck()
            }
            go(before + addition)
            desk.reader.selectForContinuity(desk.hits[before + addition])
            let revision = desk.doc!.revision
            let t = CACurrentMediaTime()
            try data.write(to: file, options: .atomic)
            try await wait("pending") { self.desk.pending }
            guard desk.doc?.revision == revision, desk.reader.selectedText == "needle" else { fail("premature") }
            desk.reader.escapeForCheck()
            try await wait("commit") {
                self.desk.doc?.revision != revision && !self.desk.searching && self.desk.hits.count == count
            }
            record("release", before, t)
            desk.close(tab)
            try await wait("closed") { self.desk.doc?.source.url == tabURL }
            try await Task.sleep(nanoseconds: 1_000_000_000)
            records[4]["closed1"] = Bench.memory()
            records[4]["liveReaders"] = readers.allObjects.count
            records[4]["liveBodies"] = bodies.allObjects.count
            return records
        }

        func run() async {
            do {
                let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                defer { try? FileManager.default.removeItem(at: folder) }
                try Data("# second".utf8).write(to: folder.appendingPathComponent("second.md"))
                for (name, header, line, end, raw, count) in [
                    ("paragraph", "# Notes\n\n", "entry 🧑🏽‍💻 needle שלום e\u{301}\n\n", "", false, 12000),
                    ("source", "# Notes\n\n", "entry [text](needle.md) **ok**\n\n", "", true, 12000),
                    ("code", "# Log\n\n```txt\n", "entry log needle 📘\n", "\n```\n", false, 100000),
                    ("table", "| Tag | Text |\n|---|---|\n", "| entry | needle |\n", "", false, 35000),
                    ("metadata", "---\n", "entry: needle\n", "---\n\n# Notes\n", true, 3000),
                ] {
                    let results = try await sample(
                        folder, name: name, header: header, line: line, end: end, raw: raw, count: count)
                    print(
                        "CONTINUITY", name,
                        String(decoding: try JSONSerialization.data(withJSONObject: results), as: UTF8.self))
                    fflush(stdout)
                }
                NSApp.terminate(nil)
            } catch { fail("setup") }
        }
    }
#endif
