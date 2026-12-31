#if LEAF_BENCH
    import AppKit
    import ReaderCore
    import ReaderRendering

    /// Each stage runs in its own sandbox launch. Only the harness can
    /// create or change files outside the benchmark app's container.
    @MainActor final class RecoveryBenchmark {
        private let desk: Desk
        private let library = Library.shared
        private var checks = 0
        private let link = "同级%20%25.md#%E7%BB%88%E7%82%B9"
        private let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        init(_ desk: Desk) { self.desk = desk }
        private func require(_ ok: Bool, _ line: Int = #line) {
            guard ok else {
                print("RECOVERY_ERROR", line, checks, String(describing: desk.accessIssue))
                fflush(stdout)
                exit(3)
            }
            checks += 1
        }
        private func wait(_ line: Int = #line, until ready: () -> Bool) async throws {
            let start = CACurrentMediaTime()
            while !ready() {
                requireTime(CACurrentMediaTime() - start, line)
                try await Task.sleep(nanoseconds: 4_000_000)
            }
        }
        private func requireTime(_ elapsed: Double, _ line: Int) {
            if elapsed > 8 { require(false, line) }
        }
        private func opened(_ line: Int = #line) async throws {
            try await wait(line) {
                self.desk.doc != nil && self.desk.parseJob == nil && self.desk.reader.visibleAnchor != nil
            }
            require(desk.error.isEmpty && desk.reader.usesTextKit2, line)
        }
        private func incoming() async throws -> URL {
            try await wait { app.incoming.count == 1 }
            return app.incoming.removeFirst()
        }
        private func position(_ jump: Bool = false) {
            guard let doc = desk.doc, doc.headings.count > 250 else {
                require(false)
                return
            }
            let block = doc.headings[210].block
            if jump { desk.reader.goToHeading(block) }
            require(doc.restore(desk.reader.visibleAnchor) == doc.blocks[block].range.location)
        }
        private func seed() async throws {
            require(library.restoring.isEmpty)
            let file = try await incoming()
            desk.open(Reference(file))
            try await opened()
            require(desk.active.place?.ref.bookmark != nil)
            position(true)
            desk.toggleMode()
            require(desk.source)
            position()
            // Simulate an unreadable old credential in this disposable
            // archive, preserving the last URL and its logical position.
            desk.active.place?.ref.bookmark = Data([0, 1, 2, 3])
        }
        private func repair() async throws {
            let selected = try await incoming()
            try await wait { self.desk.parseJob == nil && !self.desk.error.isEmpty }
            require(desk.canLocate && desk.doc == nil)
            let old = desk.active.url!
            let id = desk.active.id
            let bad = scratch.appendingPathComponent("bad.md")
            try Data([0xff, 0xff]).write(to: bad)
            desk.record()
            desk.active.forward = desk.active.back
            desk.reconnect(bad, replacing: old, tab: id)
            try await wait { self.desk.parseJob == nil }
            require(desk.active.url == old && desk.doc == nil && desk.canLocate)
            require(library.recent.count == 1 && library.recent.first?.url == old)
            desk.reconnect(selected, replacing: old, tab: UUID())
            require(desk.parseJob == nil)
            desk.reconnect(selected, replacing: old, tab: id)
            try await opened()
            require(desk.tabs.count == 1 && desk.active.id == id && desk.source)
            require(desk.window?.representedURL == selected && desk.window?.title == selected.lastPathComponent)
            require(desk.active.place?.ref.bookmark != nil && desk.active.lease?.url == selected)
            require(desk.active.back.first?.ref.url == selected && desk.active.forward.first?.ref.url == selected)
            require(library.recent.count == 1 && library.recent.first?.url == selected)
            position()
            desk.toggleMode()
            position()
        }
        private func deny() async throws {
            try await opened()
            position()
            require(library.grants.isEmpty)
            desk.link(link)
            try await wait { self.desk.parseJob == nil }
            require(desk.doc == nil && desk.canLocate && desk.accessIssue == .permission)
            desk.history(true)
            try await opened()
            position()
        }
        private func grant() async throws {
            try await opened()
            position()
            let id = desk.active.id
            desk.link(link)
            try await wait { self.desk.parseJob == nil }
            require(desk.accessIssue == .permission && desk.doc == nil)
            print("REQUEST_FOLDER")
            fflush(stdout)
            let folder = try await incoming()
            let path = desk.active.url
            desk.allowFolder(folder, for: UUID(), document: path)
            require(library.grants.isEmpty)
            desk.allowFolder(folder, for: id, document: path)
            try await opened()
            require(desk.active.id == id && desk.reader.visibleAnchor?.headings.first == "终点")
            require(desk.active.place?.ref.bookmark != nil)
            weak let prior = library.grants.first
            require(prior != nil)
            desk.allowFolder(folder, for: id, document: path)
            try await opened()
            require(prior == nil && library.grants.count == 1)
            desk.history(true)
            try await opened()
            position()
        }
        private func linked() async throws {
            try await opened()
            position()
            require(library.grants.count == 1)
            let current = desk.active.url!
            desk.link(link)
            try await opened()
            require(desk.active.url?.lastPathComponent == "同级 %.md")
            require(desk.reader.visibleAnchor?.headings.first == "终点")
            desk.history(true)
            try await opened()
            require(desk.active.url == current)
            position()
            for escape in ["../outside.md", "alias.md"] {
                desk.link(escape)
                try await wait { self.desk.parseJob == nil }
                require(desk.doc == nil && desk.canLocate)
                desk.history(true)
                try await opened()
                position()
            }
            desk.openFolder(current.deletingLastPathComponent())
            try await wait { !self.desk.folder.rows.isEmpty }
            weak let lease = desk.folder.lease
            desk.folder.filter = "fresh"
            library.revoke()
            try await wait { lease == nil }
            require(library.grants.isEmpty && desk.folder.watches.isEmpty && !desk.files)
            require(desk.folder.ref == nil && desk.folder.rows.isEmpty && desk.folder.job == nil)
            require(library.restoring.first?.folder == nil)
            position()
        }
        private func revoked() async throws {
            try await opened()
            position()
            require(library.grants.isEmpty && desk.folder.ref == nil)
            desk.link("fresh.md")
            try await wait { self.desk.parseJob == nil }
            require(desk.doc == nil && desk.accessIssue == .permission)
            desk.history(true)
            try await opened()
            position()
        }
        private func live() async throws {
            let path = scratch.appendingPathComponent("live.md")
            let next = scratch.appendingPathComponent("next.md")
            let bad = scratch.appendingPathComponent("bad.md")
            let source = Bundle.main.url(forResource: "C02", withExtension: "md")!
            let bytes = try Data(contentsOf: source)
            try bytes.write(to: path)
            try bytes.write(to: next)
            try Data([255]).write(to: bad)
            desk.open(Reference(path))
            try await opened()
            position(true)
            let tab = desk.active
            let saved = desk.doc!.revision
            weak let previous = tab.lease
            let old = desk.doc!.source.digest
            desk.reader.selectAll(true)
            try FileManager.default.removeItem(at: path)
            try await wait { self.desk.accessIssue == .missing }
            require(desk.doc?.revision == saved && desk.busy && desk.canLocate)
            require(Data(desk.doc!.source.text.utf8) == bytes)
            desk.reconnect(bad, replacing: path, tab: tab.id)
            try await wait { self.desk.parseJob == nil }
            require(desk.doc?.revision == saved && desk.busy && desk.active.url == path)
            require(desk.active.lease === previous && previous != nil)
            desk.reader.escapeForCheck()
            position(true)
            desk.query = "GLIDE-END"
            desk.active.imageSites = [RemoteImageSite(URL(string: "https://images.invalid")!)!]
            desk.active.follow = true
            desk.record()
            desk.reconnect(next, replacing: path, tab: tab.id)
            desk.cancel()
            require(desk.active.url == path && desk.doc?.revision == saved)
            try FileManager.default.removeItem(at: next)
            desk.saveRecoveryCopy(desk.doc!.source, to: next, replacing: path, tab: tab.id)
            try await wait { tab.url == next }
            try await opened()
            require(tab === desk.active && desk.active.url == next && desk.tabs.count == 1)
            require(desk.doc?.source.digest == old && desk.doc?.revision != saved)
            require(tab.imageSites.isEmpty && !tab.follow && desk.query == "GLIDE-END")
            require(tab.back.last?.ref.url == next && !desk.busy && !desk.pending)
            try await wait { previous == nil }
            require(library.recent.count == 1 && library.recent.first?.url == next)
            position()
            try Data("# Ignore old path".utf8).write(to: path, options: .atomic)
            let changed = bytes + Data("\n\nupdated-version".utf8)
            try changed.write(to: next, options: .atomic)
            try await wait { self.desk.doc?.source.text.hasSuffix("updated-version") == true }
            position()
            require(desk.active.url == next && desk.error.isEmpty)
            try bytes.write(to: next)
            try await wait { self.desk.doc?.source.digest == old }
            position()
            desk.newTab()
            let blank = desk.active
            desk.reconnect(path, replacing: next, tab: tab.id)
            require(desk.parseJob == nil && desk.doc == nil && blank === desk.active)
            desk.activate(tab)
            try await opened()
            position()
        }
        func run(_ stage: String) async {
            do {
                try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
                defer { try? FileManager.default.removeItem(at: scratch) }
                switch stage {
                case "seed": try await seed()
                case "repair": try await repair()
                case "deny": try await deny()
                case "grant": try await grant()
                case "linked": try await linked()
                case "revoked": try await revoked()
                case "live": try await live()
                case "clean": break
                default: require(false)
                }
                if stage == "clean" || stage == "revoked" || stage == "live" {
                    try library.removeTemporarySession()
                } else {
                    library.flush()
                }
                print("RECOVERY", stage, checks)
                fflush(stdout)
            } catch { require(false) }
            NSApp.terminate(nil)
        }
    }
#endif
