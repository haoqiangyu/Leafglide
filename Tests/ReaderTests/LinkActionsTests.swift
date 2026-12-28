import AppKit
import ReaderCore
import XCTest

@testable import ReaderRendering

extension RenderingTests {
    @MainActor func testLinkMenuTargetsActualGlyphAndKeepsSelection() throws {
        let view = reader()
        defer { view.closeDocument() }
        let path = "dir/guide%20A.md?plain=1#part%20one"
        let d = try parse("[**Read** more](\(path)) [API](https://example.invalid/a?q=1) end")
        var copies: [String] = [], opened: [String] = []
        var tab: (URL, String?)?
        view.onLinkInTab = { tab = ($0, $1) }
        view.onLink = { opened.append($0) }
        view.onCopy = { copies.append($0) }
        view.show(d, source: false, style: ReadingStyle(), anchor: nil)
        let t = try XCTUnwrap(view.tiles[0]?.texts.first)
        view.base = 0
        view.focus = 4
        view.changedSelection()
        func menu(_ p: Int) throws -> NSMenu {
            let rect = t.rect(at: p)
            return try XCTUnwrap(t.contextMenu(at: NSPoint(x: rect.maxX - 0.2, y: rect.midY)))
        }
        func run(_ title: String, in menu: NSMenu) throws {
            let i = try XCTUnwrap(menu.items.firstIndex { $0.title == title })
            menu.performActionForItem(at: i)
        }
        let m = try menu(8)
        try run("复制链接地址", in: m)
        XCTAssertEqual(view.copyKind, .link)
        try run("复制链接文字", in: m)
        XCTAssertEqual(view.copyKind, .text)
        try run("打开链接", in: m)
        try run("在新标签页打开", in: m)
        XCTAssertEqual(copies, [path, "Read more"])
        XCTAssertEqual(opened, [path])
        XCTAssertEqual(tab?.0.lastPathComponent, "guide A.md")
        XCTAssertEqual(tab?.1, "part%20one")
        XCTAssertEqual(view.selectedText, "Read")
        XCTAssertNil(try menu(9).item(withTitle: "复制链接地址"))
        let web = try menu(11)
        XCTAssertNil(web.item(withTitle: "在新标签页打开"))
        try run("复制链接地址", in: web)
        XCTAssertEqual(copies.last, "https://example.invalid/a?q=1")
        let next = try parse("[Changed](next.md)")
        view.show(next, source: false, style: ReadingStyle(), anchor: nil)
        try run("复制链接文字", in: m)
        XCTAssertEqual(copies.count, 3)
    }

    @MainActor func testTableAndDirectoryLinkCommands() throws {
        let view = reader()
        defer { view.closeDocument() }
        var style = ReadingStyle()
        style.chinese = false
        var copied = [String]()
        view.onCopy = { copied.append($0) }
        view.onLinkInTab = { _, _ in }
        let raw = "| Label | Type |\n| --- | --- |\n| [Map](guide.md#map) | Text |\n\n"
            + (0..<52).map { "[go](guide.md#\($0))" }.joined(separator: " ")
        let doc = try parse(raw)
        view.show(doc, source: false, style: style, anchor: nil)
        let runs = view.tiles.values.flatMap(\.texts)
        let cell = try XCTUnwrap(runs.first { $0.isCell && $0.string.contains("Map") })
        let r = cell.rect(at: doc.body.range(of: "Map").location)
        let menu = try XCTUnwrap(cell.contextMenu(at: NSPoint(x: r.midX, y: r.midY)))
        XCTAssertNotNil(menu.item(withTitle: "Copy cell"))
        XCTAssertNotNil(menu.item(withTitle: "Open in New Tab"))
        menu.performActionForItem(at: try XCTUnwrap(menu.items.firstIndex { $0.title == "Copy Link Address" }))
        XCTAssertEqual(copied, ["guide.md#map"])
        let directory = try XCTUnwrap(runs.first { !$0.linkRegions.isEmpty })
        for region in directory.linkRegions.prefix(12) {
            let point = NSPoint(x: region.rect.midX, y: region.rect.midY)
            let list = try XCTUnwrap(directory.contextMenu(at: point))
            list.performActionForItem(at: try XCTUnwrap(list.items.firstIndex { $0.title == "Copy Link Address" }))
            XCTAssertEqual(copied.last, "guide.md#\(region.span)")
        }
        XCTAssertEqual(copied.count, 13)
    }

    @MainActor func testCommandClickAndDragOnLinks() throws {
        let view = reader()
        let window = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = view.scrollView
        defer {
            view.closeDocument()
            window.contentView = nil
        }
        let doc = try parse("Keep [first](other.MD#topic) [same](#sample) [web](https://example.invalid)")
        view.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        view.base = 0
        view.focus = 4
        view.changedSelection()
        window.display()
        var tabs = [String](), ordinary = [String]()
        view.onLinkInTab = { tabs.append($0.lastPathComponent + "#" + ($1 ?? "")) }
        view.onLink = { ordinary.append($0) }
        let run = try XCTUnwrap(view.tiles[0]?.texts.first)
        func event(_ type: NSEvent.EventType, _ index: Int) throws -> NSEvent {
            let r = run.rect(at: index)
            let p = NSPoint(x: type == .leftMouseDown ? r.minX + 0.1 : r.maxX - 0.1, y: r.midY)
            return try XCTUnwrap(NSEvent.mouseEvent(
                with: type, location: run.convert(p, to: nil), modifierFlags: .command,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        }
        for p in [5, 11, 16] {
            NSApp.postEvent(try event(.leftMouseUp, p), atStart: true)
            run.mouseDown(with: try event(.leftMouseDown, p))
            XCTAssertEqual(view.selectedText, "Keep")
        }
        XCTAssertEqual(tabs, ["other.MD#topic", "Leafglide.md#sample"])
        XCTAssertEqual(ordinary, ["https://example.invalid"])
        NSApp.postEvent(try event(.leftMouseUp, 9), atStart: true)
        NSApp.postEvent(try event(.leftMouseDragged, 9), atStart: true)
        run.mouseDown(with: try event(.leftMouseDown, 5))
        XCTAssertEqual(view.selectedText, "first")
        XCTAssertEqual(tabs.count, 2)
        XCTAssertFalse(view.interacting)
        XCTAssertEqual(view.tabDestination("file:///tmp/file.md#part")?.path, "/tmp/file.md")
        XCTAssertNil(view.tabDestination("file:///tmp/file.ipa"))
        XCTAssertNil(view.tabDestination("javascript:alert(1)"))
        XCTAssertNil(view.tabDestination("image.png"))
    }
}
