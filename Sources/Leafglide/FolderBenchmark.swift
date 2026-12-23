#if LEAF_BENCH
    import AppKit
    import ReaderCore
    import ReaderRendering

    @MainActor final class FolderBenchmark {
        let desk: Desk
        init(_ desk: Desk) { self.desk = desk }
        private var stages = [[String: Any]]()
        private var steps = 0
        private var hold = false
        private enum Failure: Error { case stage(String) }
        private func memory() -> [Double] {
            var stats = malloc_statistics_t()
            malloc_zone_statistics(nil, &stats)
            return [Bench.memory(), Double(stats.size_in_use) / 1_048_576, Bench.memory(peak: true)]
        }
        // Keep the current document moving throughout scan, delivery and subsequent layout.
        @discardableResult private func measure(
            _ name: String, timeout: Double = 15,
            _ action: () throws -> Void, until ready: () -> Bool
        ) async throws -> Bool {
            let start = CACurrentMediaTime()
            var last = start
            var finished: Double?
            var gaps = [Double]()
            try action()
            repeat {
                try await Task.sleep(nanoseconds: 8_000_000)
                let reader = desk.reader
                let y = reader.scrollView.contentView.bounds.minY
                if !hold {
                    reader.scrollView.contentView.scroll(to: NSPoint(x: 0, y: y + 48))
                    reader.scrollView.reflectScrolledClipView(reader.scrollView.contentView)
                }
                desk.window?.displayIfNeeded()
                CATransaction.flush()
                let now = CACurrentMediaTime()
                if reader.scrollView.contentView.bounds.minY > y { steps += 1 }
                gaps.append((now - last) * 1000)
                last = now
                if finished == nil && ready() { finished = now }
                if let finished, now - finished >= 0.075 { break }
            } while last - start < timeout
            stages.append([
                "event": name, "ms": ((finished ?? last) - start) * 1000, "gaps": gaps,
                "memory": memory(), "rows": desk.folder.rows.count, "watches": desk.folder.watches.count,
                "ok": finished != nil,
            ])
            if finished == nil && timeout > 5 { throw Failure.stage(name) }
            return finished != nil
        }
        nonisolated private static func populate(_ root: URL) throws {
            let fm = FileManager.default
            for i in 0..<32 {
                let directory = root.appendingPathComponent("docs \(i)/sub", isDirectory: true)
                try fm.createDirectory(at: directory, withIntermediateDirectories: true)
                let name = i == 3 ? "needle 嵌套.md" : "index.md"
                try Data("# Match".utf8).write(to: directory.appendingPathComponent(name))
            }
            for name in [".git", "node_modules", "build", ".build"] {
                let dir = root.appendingPathComponent(name, isDirectory: true)
                try fm.createDirectory(at: dir, withIntermediateDirectories: true)
                try Data().write(to: dir.appendingPathComponent("needle.md"))
            }
            for name in [".隐藏.md", "unrelated.txt"] { try Data().write(to: root.appendingPathComponent(name)) }
            for i in 0..<9968 {
                let path = root.appendingPathComponent("文档 \(i).md", isDirectory: false).path
                let fd = Darwin.open(path, O_CREAT | O_EXCL | O_WRONLY, 0o600)
                guard fd >= 0 else { throw Failure.stage("create") }
                Darwin.close(fd)
            }
        }
        private func trial(_ root: URL) async throws -> [String: Any] {
            let fm = FileManager.default
            defer { try? fm.removeItem(at: root) }
            try await Task.detached { try Self.populate(root) }.value
            let tree = desk.folder
            desk.open(Reference(Bundle.main.url(forResource: "C03", withExtension: "md")!))
            try await measure(
                "document", {},
                until: {
                    self.desk.parseJob == nil && self.desk.reader.visibleAnchor != nil && self.desk.doc != nil
                })
            let revision = desk.doc!.revision
            let reads = desk.readCount
            let parses = desk.parseCount
            try await measure(
                "open", { desk.openFolder(root) },
                until: {
                    tree.rows.count == 10000 && !tree.loading && tree.error.isEmpty
                })
            guard let first = tree.rows.first, first.folder, tree.rows.last?.url.lastPathComponent == "文档 9967.md"
            else { throw Failure.stage("sort") }
            let dir = first.url
            try await measure(
                "expand", { tree.toggle(dir) },
                until: {
                    tree.rows.count == 10000 && !tree.error.isEmpty && !tree.loading && tree.rows[1].level == 1
                })
            try await measure(
                "collapse", { tree.toggle(dir) },
                until: {
                    tree.rows.count == 10000 && tree.error.isEmpty && !tree.loading && tree.rows[1].level == 0
                })
            try await measure(
                "rapid",
                {
                    for i in 0..<40 { tree.filter = "文档 \(i)" }
                    tree.filter = "needle"
                },
                until: {
                    tree.rows.count == 1 && tree.rows.first?.url.lastPathComponent == "needle 嵌套.md"
                        && !tree.loading
                })
            let file = root.appendingPathComponent("docs 23/sub/needle live.md")
            let live = try await measure(
                "nested", timeout: 2, { try Data("# Added".utf8).write(to: file) },
                until: {
                    tree.rows.count == 2 && !tree.loading
                })
            try await measure(
                "hidden",
                {
                    desk.library.options.hidden = true
                    tree.filter = "隐藏"
                },
                until: {
                    tree.rows.count == 1 && tree.rows.first?.url.lastPathComponent == ".隐藏.md" && !tree.loading
                })
            try await measure(
                "clear",
                {
                    desk.library.options.hidden = false
                    tree.filter = ""
                }, until: { tree.rows.count == 10000 && tree.error.isEmpty && !tree.loading })
            try await measure(
                "rootEdit", { try Data("# New".utf8).write(to: root.appendingPathComponent("a.md")) },
                until: {
                    tree.rows.count == 10000 && !tree.error.isEmpty && !tree.loading
                })
            try await measure(
                "select", { tree.filter = "live.md" },
                until: {
                    tree.rows.count == 1 && tree.rows.first?.url.lastPathComponent == "needle live.md"
                        && !tree.loading
                })
            let idle = [desk.readCount - reads, desk.parseCount - parses]
            guard desk.doc?.revision == revision, desk.reader.visibleAnchor != nil, desk.files, desk.sidebar
            else { throw Failure.stage("reading") }
            let url = tree.rows[0].url
            guard tree.firstVisible, tree.indexedNames > 0 else { throw Failure.stage("mount") }
            // Force a cold scan so that cancellation always races real work.
            func startScan() async throws -> BlockOperation {
                tree.refresh()
                for _ in 0..<200 {
                    if let op = tree.job, op.isExecuting { return op }
                    try await Task.sleep(nanoseconds: 1_000_000)
                }
                throw Failure.stage("start")
            }
            var stopped: BlockOperation? = try await startScan()
            tree.stopLoading()
            let manual = stopped?.isCancelled == true
            stopped = nil
            guard manual, tree.job == nil, !tree.loading, tree.rows.first?.url == url else {
                throw Failure.stage("stop")
            }
            var replaced: BlockOperation? = try await startScan()
            try await measure(
                "supersede", { tree.filter = "嵌套" },
                until: {
                    tree.rows.count == 1 && tree.rows.first?.url.lastPathComponent == "needle 嵌套.md"
                        && !tree.loading
                })
            let superseded = replaced?.isCancelled == true
            replaced = nil
            guard superseded, tree.displayedFilter == "嵌套", desk.readCount == reads, desk.parseCount == parses
            else { throw Failure.stage("supersede") }
            try await measure(
                "restore", { tree.filter = "live.md" },
                until: { tree.rows.count == 1 && tree.rows.first?.url == url && !tree.loading })
            var cycles = [[[Double]]]()
            let count = Int(ProcessInfo.processInfo.environment["LEAF_FOLDER_CYCLES"] ?? "") ?? 3
            hold = ProcessInfo.processInfo.environment["LEAF_FOLDER_STILL"] == "1"
            let initialSteps = steps
            for i in 0..<min(100, max(1, count)) {
                try await measure(
                    "full\(i)", { tree.filter = "" },
                    until: {
                        tree.rows.count == 10000 && !tree.loading && tree.displayedFilter.isEmpty
                    })
                weak let current = tree.lease
                let full = memory()
                desk.closeFolder()
                try await Task.sleep(nanoseconds: 300_000_000)
                guard tree.rows.isEmpty, tree.watches.isEmpty, tree.indexedNames == 0,
                    current == nil, desk.doc?.revision == revision, !desk.files
                else { throw Failure.stage("close") }
                cycles.append([full, memory()])
                try await measure(
                    "reopen\(i)", { desk.openFolder(root) },
                    until: {
                        tree.rows.count == 10000 && !tree.loading && !tree.error.isEmpty
                    })
            }
            let cycleSteps = steps - initialSteps
            hold = false
            try await measure(
                "chosen", { tree.filter = "live.md" },
                until: {
                    tree.rows.count == 1 && tree.rows.first?.url == url && !tree.loading
                })
            guard desk.readCount == reads, desk.parseCount == parses, desk.doc?.revision == revision else {
                throw Failure.stage("unexpected read")
            }
            try await measure(
                "file", { app.open(url) },
                until: {
                    self.desk.doc != nil && self.desk.doc?.revision != revision && self.desk.parseJob == nil
                })
            let opened = [desk.readCount - reads, desk.parseCount - parses]
            var revokeJob: BlockOperation? = try await startScan()
            weak let scope = tree.lease
            desk.library.revoke()
            let interrupted = revokeJob?.isCancelled == true
            revokeJob = nil
            try await Task.sleep(nanoseconds: 400_000_000)
            guard tree.rows.isEmpty, tree.watches.isEmpty, tree.job == nil, tree.update == nil, tree.lease == nil,
                tree.ref == nil, !desk.files, tree.indexedNames == 0, scope == nil
            else { throw Failure.stage("revoke") }
            return [
                "stages": stages, "live": live, "idle": idle, "opened": opened, "steps": steps, "revoked": true,
                "interrupted": interrupted, "after": memory(), "mounted": tree.firstVisible, "stopped": manual,
                "superseded": superseded, "cycles": cycles, "cycleSteps": cycleSteps,
            ]
        }
        func run() async {
            do {
                let root = FileManager.default.temporaryDirectory.appendingPathComponent(
                    UUID().uuidString, isDirectory: true)
                let result = try await trial(root)
                print(
                    "FOLDER", String(decoding: try JSONSerialization.data(withJSONObject: result), as: UTF8.self))
                fflush(stdout)
                NSApp.terminate(nil)
            } catch {
                print("FOLDER_ERROR", error)
                fflush(stdout)
                exit(3)
            }
        }
    }
#endif
