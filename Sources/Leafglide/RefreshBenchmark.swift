#if LEAF_BENCH
    import AppKit
    import ReaderCore
    import ReaderRendering

    /// Only the benchmark app writes. Change both the top of the document
    /// and the text visible below the middle heading in a private copy.
    final class RefreshBenchmark {
        let desk: Desk
        let name: String
        let count: Int
        var rendered: UUID?
        init(_ desk: Desk, name: String, count: Int) {
            self.desk = desk
            self.name = name
            self.count = count
        }

        @MainActor private func until(_ stage: String, _ ready: () -> Bool) async throws {
            let start = CACurrentMediaTime()
            while !ready() {
                if CACurrentMediaTime() - start > 6 {
                    print("Timeout", stage, desk.error, desk.readCount, desk.parseCount, desk.revisions.count)
                    fflush(stdout)
                    exit(3)
                }
                try await Task.sleep(nanoseconds: 2_000_000)
            }
        }
        private static func write(_ original: URL, to file: URL, offset: Int, number: Int, atomic: Bool)
            async throws -> Double
        {
            try await Task.detached(priority: .userInitiated) {
                try autoreleasepool {
                    let bytes = try Data(contentsOf: original, options: .mappedIfSafe)
                    var updated = Data()
                    updated.reserveCapacity(bytes.count + 8192)
                    if number % 4 < 2 {
                        updated.append(contentsOf: String(repeating: "上方新增\n\n", count: 500).utf8)
                    }
                    updated.append(bytes.prefix(offset))
                    updated.append(contentsOf: "REVISION-\(number)-OK\n\n".utf8)
                    updated.append(bytes.suffix(from: offset))
                    try updated.write(to: file, options: atomic ? .atomic : [])
                    return CACurrentMediaTime()
                }
            }.value
        }
        @MainActor private func target() -> (Int, Anchor) {
            let doc = desk.doc!
            let h = doc.headings[doc.headings.count / 2]
            desk.reader.goToHeading(h.block)
            let offset = doc.blocks[h.block + 1].source.lowerBound
            return (offset, desk.reader.visibleAnchor!)
        }
        @MainActor func run() async {
            do {
                let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                defer { try? FileManager.default.removeItem(at: root) }
                try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
                precondition(["C01", "C03"].contains(name) && (1...300).contains(count))
                let original = Bundle.main.url(forResource: name, withExtension: "md")!
                let file = root.appendingPathComponent("实时刷新 %.md")
                try FileManager.default.copyItem(at: original, to: file)
                desk.open(Reference(file))
                try await until("load") { self.rendered != nil }
                let (offset, anchor) = target()
                try await Task.sleep(nanoseconds: 200_000_000)
                let initial = Bench.memory()
                var rows = [[Double]]()
                let checkJump = ProcessInfo.processInfo.environment["LEAF_REFRESH_JUMP"] == "1"
                var jumps = [[Double]]()
                for i in 0..<count {
                    let atomic = i.isMultiple(of: 2)
                    Bench.shared.workerPeak = 0
                    let previous = desk.doc!.revision
                    let end = try await Self.write(original, to: file, offset: offset, number: i, atomic: atomic)
                    try await until("render") {
                        self.rendered != previous && self.rendered == self.desk.doc?.revision
                    }
                    desk.window?.displayIfNeeded()
                    CATransaction.flush()
                    let elapsed = (CACurrentMediaTime() - end) * 1000
                    let now = desk.reader.visibleAnchor!
                    let marker = "REVISION-\(i)-OK"
                    let pos = desk.doc!.restore(now)
                    let range = NSRange(location: pos, length: min(180, desk.doc!.body.length - pos))
                    let visible = desk.doc!.body.range(of: marker, options: .literal, range: range)
                    let delta = abs(anchor.y - now.y)
                    guard now.fingerprint == anchor.fingerprint, now.offset == anchor.offset, delta <= 24,
                        visible.location != NSNotFound, desk.reader.pointVisible(visible.location),
                        desk.reader.mountedText.contains(marker), desk.reader.usesTextKit2, desk.error.isEmpty
                    else {
                        print("Lost target", i, delta, anchor.offset, now.offset, visible.location)
                        fflush(stdout)
                        exit(4)
                    }
                    if checkJump {
                        let hits = Search.matches(in: desk.doc!.body, query: "GLIDE-END")
                        precondition(hits.count == 1)
                        let start = CACurrentMediaTime()
                        desk.reader.search(hits, index: 0, jump: true)
                        let moved = CACurrentMediaTime()
                        desk.window?.displayIfNeeded()
                        let drawn = CACurrentMediaTime()
                        jumps.append([(moved - start) * 1000, (drawn - start) * 1000])
                        precondition(desk.reader.pointVisible(hits[0].location) && desk.reader.usesTextKit2)
                        desk.reader.search([], index: -1, jump: false)
                        desk.reader.jump(to: pos, y: now.y, flash: false)
                        desk.window?.displayIfNeeded()
                        precondition(desk.reader.pointVisible(visible.location))
                    }
                    try await Task.sleep(nanoseconds: 50_000_000)
                    rows.append([
                        elapsed, delta, Bench.memory(), Bench.memory(peak: true), Bench.shared.workerPeak,
                    ])
                    print("SAVED", name, i, elapsed)
                    fflush(stdout)
                }
                let stable = desk.doc!.revision
                let n = desk.readCount
                let parses = desk.parseCount
                for k in 0..<4 {
                    _ = try await Self.write(
                        original, to: file, offset: offset, number: count - 1, atomic: k.isMultiple(of: 2))
                    try await until("same") { self.desk.readCount > n + k && self.desk.parseJob == nil }
                    precondition(desk.doc!.revision == stable && desk.parseCount == parses && desk.error.isEmpty)
                }
                precondition(desk.revisions.count == count + 1)
                let reader = NSHashTable<ReadingView>.weakObjects()
                reader.add(desk.reader)
                desk.close(desk.active)
                try await Task.sleep(nanoseconds: 1_000_000_000)
                precondition(reader.allObjects.isEmpty && desk.doc == nil)
                let info: [String: Any] = [
                    "rows": rows, "jumps": jumps, "reads": desk.readCount, "parses": parses, "commits": desk.revisions.count,
                    "initial": initial, "closed1": Bench.memory(), "same": 4, "released": true,
                ]
                print(
                    "REFRESH", String(decoding: try JSONSerialization.data(withJSONObject: info), as: UTF8.self))
                fflush(stdout)
            } catch { exit(5) }
            NSApp.terminate(nil)
        }
    }
#endif
