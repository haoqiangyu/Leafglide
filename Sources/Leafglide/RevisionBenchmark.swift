#if LEAF_BENCH
    import AppKit
    import ReaderCore
    import ReaderRendering

    @MainActor struct RevisionBenchmark {
        let desk: Desk

        func run(_ mode: String) async {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let file = folder.appendingPathComponent("article.md")
                let driver = ModeBenchmark(desk: desk)
                let header = !["prose", "table", "source", "history", "markup", "escapeMarkup"].contains(mode)
                let value = mode == "short" ? "" : String(repeating: "field: x\n", count: 6400)
                let marker = "OLD🧭"
                let front = "---\n" + value + "title: \(marker)\n---\n"
                let item: String
                switch mode {
                case "table": item = "| A | B |\n|---|---|\n| row | \(marker) |"
                case "markup", "escapeMarkup": item = "left **\(marker)** right"
                default: item = "Paragraph \(marker) here"
                }
                let initial =
                    (header ? front + "\n" : "") + item + "\n\n" + String(repeating: "中英 ", count: 160000)
                try Data(initial.utf8).write(to: file)
                desk.open(Reference(file))
                try await driver.wait { desk.doc?.source.url == file }
                if mode == "source" { desk.toggleMode() }
                if mode == "history" { desk.record() }
                guard let old = desk.doc, let root = desk.window?.contentView else {
                    throw ModeBenchmark.Issue.hit
                }
                let id = old.revision
                var record: [String: Double] = ["bytes": Double(old.source.size)]
                let probe = FrontMatterBenchmark(desk: desk)
                func pane() -> ReadingView? { probe.pane(in: root) }
                if header {
                    desk.meta = true
                    try await Task.sleep(nanoseconds: 100_000_000)
                    desk.window?.displayIfNeeded()
                    record["pane"] = pane() != nil ? 1 : 0
                    if let panel = pane() {
                        let r = (front as NSString).range(of: marker)
                        panel.jump(to: r.location, flash: false)
                        panel.selectForContinuity(r)
                        record["visible"] = panel.pointVisible(r.location) ? 1 : 0
                    }
                }
                let selected = mode == "markup" || mode == "escapeMarkup" ? "left \(marker) right" : marker
                if !header || mode == "both" || mode == "dualMode" {
                    guard let text = desk.reader.coordinates?.text else { throw ModeBenchmark.Issue.hit }
                    let range = text.range(of: selected)
                    guard range.location != NSNotFound else { throw ModeBenchmark.Issue.hit }
                    desk.reader.selectForContinuity(range)
                }
                func check(_ name: String) {
                    let view = header ? pane() : desk.reader
                    record[name + "Selected"] = view?.selectedText == selected ? 1 : 0
                    record[name + "Busy"] = desk.busy ? 1 : 0
                    record[name + "Old"] = desk.doc?.revision == id ? 1 : 0
                    record[name + "Pending"] = desk.pending ? 1 : 0
                }
                check("start")
                let board = Transfer.shared.pasteboard
                func copy() async throws {
                    board.clearContents()
                    let view = header ? pane() : desk.reader
                    view?.copyForCheck()
                    try await driver.wait { !desk.copying }
                    record["copy"] = board.string(forType: .string) == selected ? 1 : 0
                }
                if mode == "tabs" || mode == "changed" {
                    let other = folder.appendingPathComponent("other.md")
                    try Data("# Other".utf8).write(to: other)
                    let active = desk.active
                    desk.open(Reference(other))
                    try await driver.wait { desk.doc?.source.url == other }
                    record["otherClear"] = !desk.busy && desk.reader.selectedText.isEmpty && !desk.pending ? 1 : 0
                    if mode == "changed" {
                        let replacement = initial.replacingOccurrences(of: marker, with: "NEW🧭")
                        try Data(replacement.utf8).write(to: file, options: .atomic)
                    }
                    desk.activate(active)
                    try await driver.wait { desk.doc?.source.url == file }
                    try await Task.sleep(nanoseconds: 100_000_000)
                    check("return")
                    let target = (front as NSString).range(of: marker).location
                    record["shown"] = pane()?.pointVisible(target) == true ? 1 : 0
                    record["newText"] = desk.doc?.metadata?.contains("NEW") == true ? 1 : 0
                    try await copy()
                } else {
                    let final = "---\ntitle: NEW\n---\n\nFinal"
                    for (i, text) in ["# Intermediate", final].enumerated() {
                        try Data(text.utf8).write(to: file, options: i == 0 ? .atomic : [])
                        try await driver.wait {
                            desk.staged?.source.text == text || desk.doc?.source.text == text
                        }
                        check("save\(i)")
                    }
                    if mode.hasPrefix("escape") {
                        desk.toggleMode()
                        try await Task.sleep(nanoseconds: 100_000_000)
                        check("toggle")
                        guard let window = desk.window,
                            let escape = NSEvent.keyEvent(
                                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                windowNumber: window.windowNumber, context: nil, characters: "\u{1b}",
                                charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)
                        else { throw ModeBenchmark.Issue.hit }
                        record["handled"] = window.performKeyEquivalent(with: escape) ? 1 : 0
                        record["released"] = desk.doc?.source.text == final && !desk.busy ? 1 : 0
                    } else if ["prose", "table", "source", "markup"].contains(mode) {
                        desk.toggleMode()
                        check("toggle")
                        desk.toggleMode()
                    } else if mode == "headerMode" || mode == "dualMode" {
                        desk.toggleMode()
                        try await Task.sleep(nanoseconds: 100_000_000)
                        check("toggle")
                        desk.toggleMode()
                        try await Task.sleep(nanoseconds: 100_000_000)
                        if mode == "dualMode" {
                            record["dual"] = desk.reader.selectedText == marker ? 1 : 0
                            desk.reader.escapeForCheck()
                        }
                        record["shown"] =
                            pane()?.pointVisible((front as NSString).range(of: marker).location) == true ? 1 : 0
                    } else if mode == "both" {
                        desk.reader.escapeForCheck()
                    } else if mode == "history" {
                        desk.history(true)
                    }
                    check("hold")
                    try await copy()
                    if mode == "manual" {
                        desk.load(manual: true)
                    } else if mode == "collapse" {
                        desk.meta = false
                    } else if header {
                        pane()?.escapeForCheck()
                    } else {
                        desk.reader.escapeForCheck()
                    }
                    if desk.doc?.source.text != final {
                        try await driver.wait { desk.doc?.source.text == final }
                    }
                    try await Task.sleep(nanoseconds: 100_000_000)
                    check("end")
                    if header, mode != "collapse", !mode.hasPrefix("escape") {
                        let expected = "---\ntitle: NEW\n---\n"
                        let displayed = pane()
                        record["freshPane"] =
                            displayed?.coordinates?.text as String? == expected
                                && displayed?.mountedText.contains("NEW") == true ? 1 : 0
                        displayed?.selectAll(true)
                        board.clearContents()
                        displayed?.copyForCheck()
                        record["freshCopy"] = board.string(forType: .string) == expected && desk.busy ? 1 : 0
                        displayed?.escapeForCheck()
                        record["clear"] = desk.busy ? 0 : 1
                    }
                    record["final"] = desk.doc?.source.text == final && desk.staged == nil ? 1 : 0
                }
                record["peak"] = Bench.memory(peak: true)
                record["workerPeak"] = Bench.shared.workerPeak
                desk.close(desk.active)
                try FileManager.default.removeItem(at: folder)
                print(
                    "REVISION", mode,
                    String(decoding: try JSONSerialization.data(withJSONObject: record), as: UTF8.self))
                fflush(stdout)
                NSApp.terminate(nil)
            } catch {
                try? FileManager.default.removeItem(at: folder)
                print("REVISION_ERROR", mode, error)
                fflush(stdout)
                exit(2)
            }
        }
    }
#endif
