import SwiftUI
import ReaderCore
@testable import ReaderRendering

private final class PickerObserver: NSObject, NSOpenSavePanelDelegate {
    let expected: [URL]
    var selectable = Set<URL>()
    var enabled: Bool { selectable.count == expected.count }
    var selected = false

    init(_ expected: [URL]) { self.expected = expected }

    func matches(_ urls: [URL]) -> Bool {
        urls.count == expected.count && expected.allSatisfy { wanted in
            urls.contains { Paths.same($0, wanted) }
        }
    }

    func panelSelectionDidChange(_ sender: Any?) {
        guard let panel = sender as? NSOpenPanel else { return }
        selected = matches(panel.urls)
    }

    func panel(_ sender: Any, shouldEnable url: URL) -> Bool {
        let result = DocumentPicker.shared.panel(sender, shouldEnable: url)
        if result, let sample = expected.first(where: { Paths.same(url, $0) }) { selectable.insert(sample) }
        return result
    }
}

/// Only temporary inputs, in-memory preferences and a unique pasteboard.
/// Never post global input, change file associations or enable an extension.
@main
struct InterfaceProbe {
    private struct Failure: Error { let code: Int32 }

    @MainActor static func main() throws {
        do { try run() }
        catch let failure as Failure { exit(failure.code) }
    }

    // Unwind the panel, pasteboard and temporary files even on a failed check.
    @MainActor private static func run() throws {
        guard ProcessInfo.processInfo.environment["LEAF_ALLOW_FOREGROUND"] == "1" else { exit(64) }
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        let locked = session == nil || session?["CGSSessionScreenIsLocked"] as? Bool == true
        if CommandLine.arguments.dropFirst().first == "--status" || locked {
            print(locked ? "DESKTOP unavailable" : "DESKTOP unlocked")
            if locked { exit(75) }
            return
        }
        guard CommandLine.arguments.count == 2 else { exit(64) }
        let ax = ProcessInfo.processInfo.environment["LEAF_PICKER_AX"] == "1"
        let multi = ax && ProcessInfo.processInfo.environment["LEAF_PICKER_MULTI"] == "1"
        let application = NSApplication.shared
        application.setActivationPolicy(.regular)
        application.finishLaunching()
        let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let lib = Library.shared
        lib.options.language = 1
        lib.options.theme = 1
        let doc = folder.appendingPathComponent("Leafglide 设计周报.md")
        func row(_ parts: [String]) -> String { "|" + parts.joined(separator: "|") + "|\n" }
        let wide = row(["任务", "负责人", "状态", "进度", "备注", "来源", "版本", "审阅", "区域", "渠道", "目标", "日期"])
            + row(Array(repeating: "---", count: 12))
            + String(repeating: row(["表格验证","产品组","已完成","100%","正常","手动","1.0","通过","华东","桌面端","交付","周五"]), count: 12)
        let sample = "# 本周计划\n\n查看 **项目进度**，并确认本周交付范围。\n\n" + wide + "\n## 下一步\n\n核对阅读体验。"
        try Data(sample.utf8).write(to: doc)
        let second = folder.appendingPathComponent("Leafglide 验收记录.MD")
        let note = "# 验收记录\n\n这是另一份文档。"
        if multi { try Data(note.utf8).write(to: second) }
        let desk = app.make()
        guard let window = desk.window else { throw Failure(code: 65) }
        if !ax { application.activate() }
        defer { window.close() }
        func wait(_ seconds: Double = 0.16) {
            // NSApplication.run is not active in this command-line host.
            // Dispatch the host's own queued activation and sheet events.
            let deadline = Date().addingTimeInterval(seconds)
            while Date() < deadline,
                  let event = application.nextEvent(matching: .any, until: deadline, inMode: .default, dequeue: true) {
                application.sendEvent(event)
                application.updateWindows()
            }
        }
        func save(_ name: String, _ supplied: NSView? = nil) throws {
            wait()
            let view = supplied ?? window.contentView!
            view.layoutSubtreeIfNeeded()
            view.displayIfNeeded()
            let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
            view.cacheDisplay(in: view.bounds, to: rep)
            let bytes = rep.representation(using: .png, properties: [:])!
            try bytes.write(to: output.appendingPathComponent(name + ".png"))
        }
        func check(_ ok: Bool, _ line: Int = #line) throws {
            if !ok { print("CHECK_FAILED", line); throw Failure(code: 66) }
        }
        for ext in Paths.extensions + ["txt","MD","Md","MARKDOWN","mkD","TXT","pdf","zip","png","md.exe"] {
            let file = folder.appendingPathComponent("中文 % 文件." + ext)
            try Data("hello".utf8).write(to: file)
            let expected = !["pdf","zip","png","md.exe"].contains(ext)
            try check(DocumentPicker.shared.panel(NSObject(), shouldEnable: file) == expected)
            try FileManager.default.removeItem(at: file)
        }
        try check(DocumentPicker.shared.panel(NSObject(), shouldEnable: folder))
        try check(MarkdownDefaults.type(for: "txt") == nil && MarkdownDefaults.type(for: "pdf") == nil)
        print("PICKER", Paths.extensions.map { MarkdownDefaults.type(for: $0) != nil })
        lib.note(Reference(folder.appendingPathComponent("组件说明.md")))
        lib.note(Reference(doc))
        try save("home")
        window.setContentSize(NSSize(width: 710, height: 460))
        try save("home-small")
        window.setContentSize(NSSize(width: 1050, height: 730))
        desk.defaultsOpen = true
        wait(0.4)
        if let content = window.attachedSheet?.contentView { try save("defaults", content) }
        desk.defaultsOpen = false
        wait(0.4)
        let panel = NSOpenPanel()
        DocumentPicker.configure(panel, multiple: false)
        try check(!panel.canChooseDirectories && panel.canChooseFiles && !panel.allowsMultipleSelection)
        DocumentPicker.configure(panel, multiple: true, directories: true)
        try check(panel.canChooseDirectories && panel.canChooseFiles && panel.allowsMultipleSelection)
        try check(DocumentPicker.acceptsFileOrDirectory(folder) && DocumentPicker.acceptsFileOrDirectory(doc))
        DocumentPicker.configure(panel, multiple: true, directories: multi)
        panel.directoryURL = folder
        try check(panel.canChooseFiles && panel.canChooseDirectories == multi && panel.allowsMultipleSelection)
        try check(panel.delegate === DocumentPicker.shared && panel.allowedContentTypes.isEmpty)
        let observer = PickerObserver(multi ? [doc, second] : [doc])
        panel.delegate = observer
        var response: NSApplication.ModalResponse?
        panel.beginSheetModal(for: window) { response = $0 }
        for _ in 0..<60 {
            wait(0.05)
            if response != nil || ((ax || panel.isKeyWindow) && observer.enabled) { break }
        }
        // Send only to our own sheet while it has focus. A cancelled or
        // unconfirmed picker must never turn into a successful direct open.
        func ready() -> Bool {
            response == nil && panel.isKeyWindow && panel.isVisible && application.isActive
                && window.attachedSheet === panel
                && panel.directoryURL.map { Paths.same($0, folder) } == true
        }
        func send(_ code: UInt16, _ key: String, _ flags: NSEvent.ModifierFlags) {
            for type in [NSEvent.EventType.keyDown, .keyUp] {
                guard ready() else { return }
                if let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags,
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                    context: nil, characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: code) {
                    panel.sendEvent(event)
                }
            }
            wait()
        }
        print("PANEL_CONTENT", ready(), observer.enabled, panel.isVisible, panel.isKeyWindow,
              application.isActive, window.attachedSheet === panel,
              panel.directoryURL.map { Paths.same($0, folder) } == true)
        let picked: Bool
        if ax {
            // A separate accessibility client selects the row in this sheet.
            // Require the real panel's delegate, selected URL and OK response.
            guard observer.enabled && panel.isVisible && window.attachedSheet === panel &&
                panel.directoryURL.map({ Paths.same($0, folder) }) == true else {
                panel.cancel(nil)
                throw Failure(code: 75)
            }
            for _ in 0..<160 where response == nil { wait(0.05) }
            picked = observer.selected
        } else {
            guard ready() else {
                if response == nil { panel.cancel(nil) }
                throw Failure(code: 75)
            }
            try check(observer.enabled)
            for code: UInt16 in [125, 126] where ready() && panel.urls.isEmpty {
                send(code, code == 125 ? "\u{f701}" : "\u{f700}", [.function, .numericPad])
            }
            picked = ready() && panel.urls.count == 1 && Paths.same(panel.urls[0], doc)
            if picked { send(36, "\r", []) }
            for _ in 0..<40 where picked && response == nil { wait(0.05) }
        }
        let confirmed = response == .OK && observer.matches(panel.urls)
        print("OPEN_PANEL", picked, confirmed, window.isKeyWindow, window.isVisible)
        if response == nil { panel.cancel(nil) }
        try check(picked && confirmed)
        let accepts = multi ? DocumentPicker.acceptsFileOrDirectory : DocumentPicker.accepts
        app.open(panel.urls.filter(accepts), in: desk)
        for _ in 0..<80 where desk.doc == nil { wait(0.05) }
        try check(observer.matches(desk.tabs.compactMap(\.url)))
        if multi {
            for (url, text) in [(second, note), (doc, sample)] {
                guard let tab = desk.tabs.first(where: { $0.url.map { Paths.same($0, url) } == true })
                    else { throw Failure(code: 68) }
                desk.activate(tab)
                for _ in 0..<80 where desk.doc?.source.text != text { wait(0.05) }
                try check(desk.doc.map { Paths.same($0.source.url, url) && $0.source.text == text } == true)
            }
        }
        try check(desk.doc.map { Paths.same($0.source.url, doc) && $0.source.text == sample } == true)
        print("VERIFIED_DOCUMENTS", desk.tabs.count, panel.canChooseDirectories)
        wait()
        guard let tile = desk.reader.tiles.values.first(where: { $0.subviews.contains(where: { $0 is TableFormatPicker }) }),
            let picker = tile.subviews.compactMap({ $0 as? TableFormatPicker }).first,
            let menu = picker.menu, menu.items.count == 2 else { print("TABLE_MISSING"); throw Failure(code: 67) }
        try check(!picker.title.isEmpty)
        let visible = desk.reader.tiles.values.compactMap { $0.slide }.filter { $0.hasHorizontalScroller }
        try check(Set(visible.map(ObjectIdentifier.init)).count == 1)
        try save("reader")
        let board = Transfer.shared.pasteboard
        defer { board.releaseGlobally() }
        for index in [1, 2] {
            let item = menu.items[index - 1]
            try check(application.sendAction(item.action!, to: item.target, from: item))
            let result = board.string(forType: .string) ?? ""
            try check(index == 1 ? result.contains("\t") : result.contains("|"))
            try check(desk.notice?.tone == .success)
            try save("copied-\(index)")
        }
        let big = String(repeating: "甲\t乙\n", count: 48000)
        desk.copy(big, kind: .spreadsheet)
        for _ in 0..<80 where desk.copying { wait(0.05) }
        try check(!desk.copying && board.string(forType: .string) == big)
        try check(desk.toast == ReadingView.CopyKind.spreadsheet.confirmation)
        desk.reader.tiles.values.compactMap { $0.slide }.first?.pageAcross(forward: true)
        lib.options.language = 2
        lib.options.theme = 2
        wait()
        desk.copied(true, kind: .spreadsheet)
        try save("reader-dark")
        desk.defaultsOpen = true
        wait(0.4)
        if let content = window.attachedSheet?.contentView { try save("defaults-dark", content) }
        desk.defaultsOpen = false
        wait(0.4)
        print("TABLE_COPY", 2, "SCROLLBAR", Set(visible.map(ObjectIdentifier.init)).count)
    }
}
