#if LEAF_BENCH
    import AppKit
    import ReaderCore

    @MainActor final class CommandBenchmark {
        let desk: Desk
        let driver: ModeBenchmark
        let library = Library.shared
        var checks = 0
        var handoffMs = 0.0
        var step = "start"

        init(_ desk: Desk) {
            self.desk = desk
            driver = ModeBenchmark(desk: desk)
        }

        func require(_ condition: Bool, _ line: Int = #line) throws {
            checks += 1
            if !condition {
                step += "-\(line)"
                throw ModeBenchmark.Issue.hit
            }
        }

        func menu(_ command: String, _ enabled: Bool, _ line: Int = #line) throws -> NSMenuItem {
            let items = NSApp.mainMenu!.items.compactMap(\.submenu).flatMap(\.items)
            guard let item = items.first(where: { $0.representedObject as? String == command }) else {
                step += "-missing-\(command)"
                throw ModeBenchmark.Issue.hit
            }
            item.menu?.update()
            try require(item.isEnabled == enabled && app.validateMenuItem(item) == enabled, line)
            return item
        }

        func perform(_ command: String) throws {
            let item = try menu(command, true)
            try require(NSApp.sendAction(item.action!, to: item.target, from: item))
        }

        func run(_ stage: String) async {
            do {
                let start = CACurrentMediaTime()
                try await exercise(stage)
                print(
                    "COMMANDS", stage, checks, (CACurrentMediaTime() - start) * 1000, Bench.memory(peak: true),
                    handoffMs)
                fflush(stdout)
                NSApp.terminate(nil)
            } catch {
                print("COMMANDS failed", stage, step, app.incoming.count, error, desk.error, desk.toast)
                fflush(stdout)
                exit(7)
            }
        }

        func exercise(_ stage: String) async throws {
            step = "welcome"
            let docCommands = [
                "duplicate", "reveal", "editor", "refresh", "raw", "find", "next",
                "previous", "outlineSearch", "sourceLine", "all", "source", "side", "up", "down", "back", "forward", "nextTab",
                "prevTab",
            ]
            for command in docCommands { _ = try menu(command, false) }
            for command in ["window", "tab", "open", "folder", "settings"] { _ = try menu(command, true) }
            let initial = stage == "choose"
            let supplied = initial || stage == "once"
            step = "incoming"
            try await driver.wait { app.incoming.count == 1 }
            let target = app.incoming[0]
            guard let raw = ProcessInfo.processInfo.environment["LEAF_SESSION"], UUID(uuidString: raw) != nil
            else { throw ModeBenchmark.Issue.hit }
            let file = supplied ? target.appendingPathComponent("编辑 100% \(raw).md") : target
            let editorID = "app.leafglide.editorcheck." + raw
            try require(file.lastPathComponent == "编辑 100% \(raw).md")
            step = "document"
            desk.open(Reference(file))
            try await driver.wait { self.desk.doc != nil && !self.desk.loading }
            let text = desk.doc!.source.text
            try require(text.hasPrefix("# \(raw)\n"))
            let revision = desk.doc?.revision
            let digest = desk.doc!.source.digest
            var issued = CACurrentMediaTime()
            let editor = try menu("editor", true)
            try require(editor.keyEquivalent == "e" && editor.keyEquivalentModifierMask == [.command, .shift])
            if supplied {
                let url = target.appendingPathComponent(
                    initial ? "Editor 100%.app" : "一次 Editor.app", isDirectory: true)
                let expected = initial ? editorID : editorID + ".once"
                step = "bundle"
                let chosen = try ExternalEditor(choosing: url)
                try require(
                    chosen.identifier == expected
                        && url.deletingLastPathComponent() == file.deletingLastPathComponent())
                if initial { try await controls(file: file, application: url) }
                step = "launch"
                try require(desk.doc?.source.digest == digest)
                issued = CACurrentMediaTime()
                desk.launchEditor(.picked(url, remember: initial), for: file)
            } else {
                step = "restore"
                try require(library.editor?.identifier == editorID)
                try require(editor.title.contains(library.editor!.name))
                _ = try menu("chooseEditor", true)
                issued = CACurrentMediaTime()
                try perform("editor")
            }

            if stage == "missing" {
                step = "missing"
                try await driver.wait { self.desk.editorRequest == nil && self.library.editor == nil }
                try require(desk.doc?.revision == revision && !desk.toast.isEmpty)
                try library.removeTemporarySession()
                return
            }
            step = "refresh"
            try await driver.wait {
                self.library.editor?.identifier == editorID && self.desk.doc?.source.digest != digest
                    && self.desk.doc != nil
                    && !self.desk.loading && !self.desk.pending
            }
            handoffMs = (CACurrentMediaTime() - issued) * 1000
            if stage == "rename" { try require(library.editor?.name == "Moved Editor") }
            let stamp = stage == "once" ? "one-off" : "saved"
            try require(desk.doc?.source.text == text + "\n" + stamp + "\n")
            try require(desk.error.isEmpty && desk.active.url == file)
            let stored = try menu("editor", true)
            try require(stored.title.contains(library.editor!.name))
            if stage == "forget" {
                try perform("forgetEditor")
                try require(library.editor == nil)
                try library.removeTemporarySession()
            } else {
                library.flush()
            }
        }

        private func controls(file: URL, application: URL) async throws {
            step = "controls"
            for command in ["raw", "find", "all", "source", "outlineSearch", "sourceLine", "side", "refresh", "duplicate", "reveal"] {
                _ = try menu(command, true)
            }
            try require(library.editor == nil)
            let english = library.options.language == 2
            try perform("source")
            let source = try menu("source", true)
            try require(desk.source && source.title == (english ? "Back to reader" : "返回阅读"))
            try perform("source")
            try require(!desk.source)
            try perform("find")
            try await driver.wait { (self.desk.window?.firstResponder as? NSTextView)?.isFieldEditor == true }
            let field = desk.window!.firstResponder as! NSTextView
            field.insertText("100%", replacementRange: NSRange(location: 0, length: field.string.utf16.count))
            field.selectAll(nil)
            try require(field.selectedRange().length == 4 && !desk.reader.isHoldingRevision)
            desk.showFind(false)
            try perform("all")
            try require(desk.reader.isHoldingRevision && desk.reader.selectedText == desk.doc!.copy())
            step = "self"
            desk.launchEditor(.picked(Bundle.main.bundleURL, remember: true), for: file)
            try await driver.wait { self.desk.editorRequest == nil && !self.desk.toast.isEmpty }
            try require(library.editor == nil)
            step = "interrupted"
            desk.launchEditor(.picked(application, remember: true), for: file)
            try perform("tab")
            try require(desk.editorRequest == nil && desk.active.url == nil)
            _ = try menu("find", false)
            _ = try menu("nextTab", true)
            try perform("prevTab")
            try await driver.wait { self.desk.doc != nil && !self.desk.loading }
            try require(desk.active.url == file && library.editor == nil)
            desk.reader.selectAll(true)
            desk.reader.escapeForCheck()
        }
    }
#endif
