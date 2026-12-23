#if LEAF_BENCH
    import AppKit
    import ReaderCore
    import ReaderRendering

    @MainActor final class JumpBenchmark {
        let desk: Desk
        let name: String
        let window: NSWindow
        var measurements = [String: Double]()
        init(_ d: Desk, _ fixture: String) {
            desk = d
            name = fixture
            window = d.window!
        }
        func fail(_ stage: String) -> Never {
            print(
                "JUMP_FAIL", stage, measurements, desk.outline.matchRows.count, desk.outlineMatch,
                window.firstResponder.map { String(describing: Swift.type(of: $0)) } ?? "-")
            fflush(stdout)
            exit(5)
        }
        func wait(_ stage: String, _ predicate: () -> Bool) async throws {
            let t = CACurrentMediaTime()
            while !predicate() {
                if CACurrentMediaTime() - t > 4 { fail(stage) }
                try await Task.sleep(nanoseconds: 2_000_000)
            }
        }
        func draw() {
            window.contentView?.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            CATransaction.flush()
        }
        func event(_ text: String, _ code: UInt16, _ mods: NSEvent.ModifierFlags = []) -> NSEvent {
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: mods,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code)!
        }
        func shortcut(_ text: String, _ code: UInt16, shift: Bool = false) {
            let key = event(text, code, shift ? [.command, .shift] : [.command])
            // Locked desktops don't provide a key window. Use the actual first
            // responder and the menu's selector, and record this reduced coverage.
            if NSApp.keyWindow == nil {
                if text == "a" || text == "c" {
                    guard
                        let item = NSApp.mainMenu?.items.compactMap({ $0.submenu }).flatMap({ $0.items }).first(
                            where: { $0.keyEquivalent == text && $0.keyEquivalentModifierMask == .command }),
                        let action = item.action, let target = window.firstResponder,
                        NSApp.sendAction(action, to: target, from: item)
                    else { fail("responder") }
                    measurements["direct", default: 0] += 1
                    return
                }
                if text == "w" {
                    desk.close(desk.active)
                    measurements["direct", default: 0] += 1
                    return
                }
            }
            guard NSApp.mainMenu?.performKeyEquivalent(with: key) == true else { fail("shortcut " + text) }
        }
        func key(_ text: String, _ code: UInt16) {
            let keystroke = event(text, code, code >= 123 ? [.function, .numericPad] : [])
            if code == 53 && window.performKeyEquivalent(with: keystroke) { return }
            guard let editor else { fail("missing field editor") }
            editor.interpretKeyEvents([keystroke])
        }
        var editor: NSTextView? {
            guard let e = window.firstResponder as? NSTextView, e.isFieldEditor else { return nil }
            return e
        }
        func type(_ query: String) {
            guard let editor else { fail("editor") }
            editor.insertText(query, replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
        }
        func open(line: Bool = false) async throws {
            let t = CACurrentMediaTime()
            shortcut(line ? "l" : "j", line ? 37 : 38)
            try await wait("focus") {
                guard let field = self.editor?.delegate as? NSTextField,
                    let query = field.delegate as? QueryField.Coordinator else { return false }
                return query.outline != line && query.current === self.desk
            }
            draw()
            measurements["focusMs"] = max(measurements["focusMs"] ?? 0, (CACurrentMediaTime() - t) * 1000)
        }
        func run(_ mode: String) async {
            do { try await exercise(mode) } catch { fail("run") }
        }
        func exercise(_ mode: String) async throws {
            let url: URL
            if mode == "local" {
                try await wait("file event") { !app.incoming.isEmpty }
                url = app.incoming.removeFirst()
                app.ready = true
            } else if !name.contains("/"), let file = Bundle.main.url(forResource: name, withExtension: "md") {
                url = file
            } else {
                fail("fixture")
            }
            app.open(url, in: desk)
            try await wait("document") { self.desk.doc != nil && self.desk.reader.visibleAnchor != nil }
            try await Task.sleep(nanoseconds: 120_000_000)
            guard let doc = desk.doc, desk.reader.usesTextKit2 else { fail("engine") }
            let h = doc.headings
            measurements["headings"] = Double(h.count)
            measurements["lines"] = Double(doc.source.lineOffsets.count)
            measurements["startMiB"] = Bench.memory()
            if name == "C03", let top = h.first {
                desk.active.folded.insert(top.id)
                desk.refreshOutline()
                guard desk.outline.count < h.count else { fail("collapse") }
            }
            let initial = desk.reader.visibleAnchor
            if !h.isEmpty {
                try await open()
                guard desk.outlineSearchVisible && desk.jump == nil else { fail("outline focus") }
                if mode == "capture" && name != "C06" {
                    if name == "C03" { type("文档目录 37") }
                    try await wait("display") { !self.desk.filteringOutline }
                    try await Task.sleep(nanoseconds: 220_000_000)
                    draw()
                    Bench.shared.capture(desk)
                    type("")
                }
                let end = h.count - (name == "S20" || name == "S01" || name == "S21" ? 2 : 1)
                if let editor {
                    editor.setMarkedText(
                        "pin", selectedRange: NSRange(location: 3, length: 0),
                        replacementRange: NSRange(location: 0, length: 0))
                    guard editor.hasMarkedText(), desk.outlineFilter.isEmpty else { fail("composition") }
                    editor.insertText("拼", replacementRange: NSRange(location: 0, length: 3))
                    guard desk.outlineFilter == "拼" else { fail("commit composition") }
                }
                let f = CACurrentMediaTime()
                for i in 0..<30 { type("cancel-\(i)") }
                type("no such heading 4762")
                try await wait("empty") { !self.desk.filteringOutline }
                guard desk.outline.matchRows.isEmpty else { fail("stale result") }
                measurements["burstMs"] = (CACurrentMediaTime() - f) * 1000
                let term = name == "S21" ? "headingtail" : name == "S01" ? "项目" : h[end].title
                let t = CACurrentMediaTime()
                type(term)
                try await wait("filter") { !self.desk.filteringOutline }
                draw()
                measurements["filterMs"] = (CACurrentMediaTime() - t) * 1000
                let matches = desk.outline.matchRows
                measurements["hits"] = Double(matches.count)
                guard let last = matches.last, desk.outline.headingIndex(at: last) == end else { fail("end index") }
                if matches.count > 1 {
                    key("\u{f701}", 125)
                    guard desk.outlineMatch == 1 else { fail("down") }
                    key("\u{f700}", 126)
                    guard desk.outlineMatch == 0 else { fail("up") }
                    key("\u{f72b}", 119)
                    guard desk.outlineMatch == matches.count - 1 else { fail("end") }
                }
                shortcut("a", 0)
                try await Task.sleep(nanoseconds: 120_000_000)
                draw()
                guard desk.outlineCursor == last else { fail("last row") }
                guard editor?.selectedRange().length == term.utf16.count, !desk.busy else { fail("field select") }
                let start = CACurrentMediaTime()
                key("\r", 36)
                try await wait("visit") { self.desk.jump == nil && self.desk.headingIndex == end }
                draw()
                guard editor == nil, desk.active.back.count == 1,
                    desk.reader.pointVisible(doc.blocks[h[end].block].range.location)
                else { fail("heading") }
                measurements["visitMs"] = (CACurrentMediaTime() - start) * 1000
                shortcut("[", 33)
                try await wait("back action") { self.desk.active.back.isEmpty }
                guard desk.active.back.isEmpty, desk.reader.pointVisible(doc.restore(initial)) else {
                    fail("back")
                }
                shortcut("]", 30)
                try await wait("forward action") { self.desk.headingIndex == end }
                guard desk.headingIndex == end else { fail("forward") }
                desk.closeOutlineSearch()
            }
            try await open(line: true)
            type(":99999999999999999999999999999999")
            key("\r", 36)
            guard desk.lineCommand == .invalidLine && desk.find else { fail("invalid return") }
            if mode == "capture" && (name == "C06" || h.isEmpty) {
                draw()
                Bench.shared.capture(desk)
            }
            let line = max(0, doc.source.lineOffsets.count - 2)
            let start = CACurrentMediaTime()
            type(":\(line+1)")
            key("\r", 36)
            try await wait("return while filtering") { self.desk.source && self.desk.jump == nil }
            draw()
            measurements["lineMs"] = (CACurrentMediaTime() - start) * 1000
            measurements["jumpPeakMiB"] = Bench.memory(peak: true)
            guard desk.reader.sourceLineVisible(line), desk.reader.usesTextKit2 else {
                fail("line reveal")
            }
            try await open(line: true)
            type(":1")
            guard desk.lineCommand == .line(0) else { fail("first line") }
            key("\r", 36)
            guard !desk.find, desk.reader.sourceLineVisible(0) else { fail("press") }
            shortcut("[", 33)
            try await wait("source back") { self.desk.reader.sourceLineVisible(line) }
            shortcut("[", 33)
            try await wait("line back action") { !self.desk.source }
            guard !desk.source else { fail("line back") }
            shortcut("f", 3)
            try await wait("find focus") { self.editor != nil }
            type("needle")
            if !h.isEmpty {
                try await open()
                key("\u{1b}", 53)
                guard !desk.outlineSearchOpen, desk.find, desk.query == "needle" else { fail("find preserved") }
            }
            key("\u{1b}", 53)
            guard !desk.find, editor == nil else { fail("find cancel") }
            if mode != "local" {
                shortcut("a", 0)
                try await wait("all") { self.desk.busy }
                shortcut("c", 8)
                try await wait("copy") { !self.desk.copying && Transfer.shared.pasteboard.changeCount > 0 }
                guard Transfer.shared.pasteboard.string(forType: .string) == doc.copy() else {
                    fail("copy contents")
                }
            }
            measurements["peakMiB"] = Bench.memory(peak: true)
            desk.reader.escapeForCheck()
            try await open(line: h.isEmpty)
            type("closed")
            shortcut("t", 17)
            try await wait("new tab") { self.desk.tabs.count == 2 }
            guard desk.jump == nil, !desk.outlineSearchOpen, desk.outlineFilter.isEmpty, desk.active.url == nil else { fail("tab isolation") }
            shortcut("w", 13)
            try await wait("tab close") { self.desk.doc?.source.url == url && self.desk.tabs.count == 1 }
            try await Task.sleep(nanoseconds: 120_000_000)
            guard !desk.source, desk.jump == nil, desk.reader.usesTextKit2 else { fail("stale completion") }
            shortcut("w", 13)
            try await wait("closed") { self.desk.doc == nil }
            guard desk.doc == nil, desk.active.url == nil else { fail("close") }
            measurements["direct"] = measurements["direct"] ?? 0
            print(
                "JUMP_OK",
                String(decoding: try JSONSerialization.data(withJSONObject: measurements), as: UTF8.self))
            fflush(stdout)
            NSApp.terminate(nil)
        }
    }
#endif
