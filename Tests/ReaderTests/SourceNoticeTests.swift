import AppKit
@testable import ReaderCore
import XCTest

@testable import ReaderRendering

extension RenderingTests {
    func testMermaidLabelsCanDescribeURLsAndClicks() {
        XCTAssertNil(Mermaid.issue("""
            sequenceDiagram
                participant App as 客户端
                participant API as api.example.org
                Note over App: 启动<br/>检查缓存
                App->>API: POST https://api.example.org/session
                API-->>App: click here or use http://example.org
            """))
        XCTAssertNil(Mermaid.issue("graph LR\nA[\"click here\"] --> B[\"href=https://example.org\"]"))
        XCTAssertNil(Mermaid.issue("sequenceDiagram\nApp->>API: x < a and y < b"))
        XCTAssertEqual(Mermaid.issue("graph LR; click A callback"), .restricted(line: 1, token: "click"))
        XCTAssertEqual(Mermaid.issue("graph LR\nA[\"<a href='x'>\"]"), .restricted(line: 2, token: "<a"))
        XCTAssertEqual(Mermaid.issue("graph LR\nA[\"<img src='x'>\"]"), .restricted(line: 2, token: "<img"))
        XCTAssertEqual(Mermaid.issue("%%{init: {}}%%\ngraph LR"), .restricted(line: 1, token: "%%{"))
    }

    @MainActor func testSourceNoticePreflightAndLocalizedCache() throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        for (code, issue) in [
            ("journey", DiagramIssue.unsupported),
            ("graph LR\nclick A \"https://example.invalid\"", .restricted(line: 2, token: "click")),
            ("graph LR\n" + String(repeating: "A-->B\n", count: 900), .limit),
            ("graph LR\n" + String(repeating: "x", count: 65536), .limit)
        ] {
            XCTAssertEqual(Mermaid.issue(code), issue)
            XCTAssertFalse(issue.canRetry)
            let doc = try parse("~~~mermaid\n" + code + "\n~~~")
            let view = reader()
            defer { view.closeDocument() }
            var copied = "", shown = -1
            view.onCopy = { copied = $0 }
            view.onShowSource = { shown = $0 }
            for chinese in [false, true] {
                var style = ReadingStyle()
                style.chinese = chinese
                view.show(doc, source: false, style: style, anchor: nil)
                let tile = try XCTUnwrap(view.tiles[0])
                let box = try XCTUnwrap(tile.subviews.compactMap { $0 as? SourceNotice }.first)
                XCTAssertTrue(box.title.hasPrefix(issue.title(style)), box.title)
                XCTAssertTrue(box.status.isSelectable)
                XCTAssertFalse(box.status.isEditable)
                XCTAssertEqual(box.status.enabledTextCheckingTypes, 0)
                box.status.selectAll(nil)
                XCTAssertEqual(box.status.selectedRange(), NSRange(location: 0, length: box.title.utf16.count))
                XCTAssertTrue(box.status.writeSelection(to: board, types: box.status.writablePasteboardTypes))
                XCTAssertEqual(board.string(forType: .string), box.title)
                XCTAssertEqual(box.preview.selectedRange().length, 0)
                XCTAssertFalse(box.subviews.contains { ($0 as? ReadingAction)?.title == style.label("重试", "Retry") })
                XCTAssertTrue(code.utf8.starts(with: box.preview.string.utf8))
                XCTAssertLessThanOrEqual(box.preview.string.unicodeScalars.count, 768)
                let actions = tile.subviews.compactMap { $0 as? ReadingAction }
                XCTAssertEqual(actions.count, 2)
                copied = ""
                shown = -1
                for action in actions { XCTAssertTrue(action.accessibilityPerformPress()) }
                XCTAssertEqual(shown, 0)
                XCTAssertEqual(view.copyKind, .diagram)
                XCTAssertEqual(copied, code + "\n")
            }
        }
        for reason in [DiagramIssue.busy, .paused, .timeout, .service, .render] { XCTAssertTrue(reason.canRetry) }
        let text = "a" + String(repeating: "\u{301}", count: 70000)
        XCTAssertEqual(Tile.diagramPreview(text).text.unicodeScalars.count, 768)
        XCTAssertTrue(Tile.diagramPreview(text).truncated)
    }

    @MainActor func testSourceNoticeNarrowHeadersAndActions() throws {
        let doc = try parse("~~~mermaid\njourney\n~~~\n\n~~~swift\nlet i = 0\n~~~\n\n" + #"$\unknown{x}$ + $\unknown{y}$"#)
        for width: CGFloat in [204, 250, 320, 390, 480, 720, 963] {
            for chinese in [false, true] {
                let view = reader()
                defer { view.closeDocument() }
                view.setFrameSize(NSSize(width: width, height: 1200))
                var style = ReadingStyle()
                style.chinese = chinese
                view.show(doc, source: false, style: style, anchor: nil)
                func verify(_ host: NSView) {
                    let controls = host.subviews.filter {
                        $0 is ReadingLabel || $0 is ReadingAction || $0 === (host as? SourceNotice)?.status
                    }
                    XCTAssertGreaterThanOrEqual(controls.count, 3)
                    for (i, control) in controls.enumerated() {
                        XCTAssertTrue(host.bounds.contains(control.frame))
                        for other in controls.prefix(i) { XCTAssertFalse(other.frame.intersects(control.frame)) }
                    }
                }
                for index in [0, 1] { verify(try XCTUnwrap(view.tiles[index])) }
                let formula = try XCTUnwrap(view.tiles[2]?.subviews.compactMap { $0 as? SourceNotice }.first)
                verify(formula)
                XCTAssertTrue(formula.bounds.contains(formula.preview.frame))
                for child in formula.subviews where child !== formula.preview {
                    XCTAssertFalse(child.frame.intersects(formula.preview.frame))
                    if child is ReadingAction || child === formula.status {
                        XCTAssertLessThanOrEqual(child.frame.maxY, formula.preview.frame.minY)
                    }
                }
            }
        }
    }

    @MainActor func testSourceNoticeGroupedTeXAndIndividualNavigation() throws {
        let view = reader()
        defer { view.closeDocument() }
        let values = [#"\unknown{α}"#, #"\unknown{中文}"#]
        let doc = try parse("😀 " + values.map { "$" + $0 + "$" }.joined(separator: " + "))
        var copied = "", shown = -1
        view.onShowFormula = { shown = $0 }
        view.onCopy = { copied = $0 }
        var style = ReadingStyle()
        style.chinese = false
        view.show(doc, source: false, style: style, anchor: nil)
        let tile = try XCTUnwrap(view.tiles[0])
        let box = try XCTUnwrap(tile.subviews.compactMap { $0 as? SourceNotice }.first)
        XCTAssertEqual(box.preview.string, values.joined(separator: "\n"))
        let controls = box.subviews.compactMap { $0 as? ReadingAction }
        for action in controls { XCTAssertTrue(action.accessibilityPerformPress()) }
        XCTAssertEqual(shown, doc.objects.first?.0.location)
        XCTAssertEqual(copied, values.joined(separator: "\n"))
        XCTAssertEqual(view.copyKind, .formula)
        let run = try XCTUnwrap(tile.texts.first)
        XCTAssertEqual(box.markers.map { $0.0 }, ["①", "②"])
        XCTAssertTrue(run.string.contains("① + ②"))
        let last = try XCTUnwrap(doc.objects.last?.0)
        let rect = run.rect(at: last.location)
        let menu = try XCTUnwrap(run.contextMenu(at: NSPoint(x: rect.midX, y: rect.midY)))
        let index = try XCTUnwrap(menu.items.firstIndex { $0.title == "View formula source" })
        menu.performActionForItem(at: index)
        XCTAssertEqual(shown, last.location)
        let copy = try XCTUnwrap(menu.items.firstIndex { $0.title == "Copy TeX" })
        let first = run.rect(at: try XCTUnwrap(doc.objects.first?.0.location))
        _ = run.contextMenu(at: NSPoint(x: first.midX, y: first.midY))
        menu.performActionForItem(at: copy)
        XCTAssertEqual(copied, values.last)
        XCTAssertFalse(doc.copy(doc.blocks[0].range).contains("⚠"))
        view.show(try parse("replacement $x$"), source: false, style: style, anchor: nil)
        shown = -1
        copied = ""
        menu.performActionForItem(at: index)
        menu.performActionForItem(at: copy)
        for action in controls { action.activate() }
        XCTAssertEqual(shown, -1)
        XCTAssertTrue(copied.isEmpty)
    }

    @MainActor func testSourceNoticeGroupPreviewDoesNotTruncateCopy() throws {
        let view = reader()
        defer { view.closeDocument() }
        let values = ["\\unknown{" + String(repeating: "a", count: 290000) + "}", "\\unknown{z}"]
        let doc = try parse(values.map { "$" + $0 + "$" }.joined(separator: " and "))
        var prepare: (() -> String)?
        view.onLargeCopy = { prepare = $0 }
        view.onCopy = { _ in XCTFail("Expected deferred copy") }
        view.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        let box = try XCTUnwrap(view.tiles[0]?.subviews.compactMap { $0 as? SourceNotice }.first)
        XCTAssertEqual(box.markers.count, 2)
        XCTAssertLessThan(box.preview.string.utf8.count, 1024)
        XCTAssertTrue(box.preview.string.hasSuffix(values[1]))
        let copy = try XCTUnwrap(box.subviews.compactMap { $0 as? ReadingAction }.first { $0.title.contains("复制") })
        XCTAssertTrue(copy.accessibilityPerformPress())
        XCTAssertEqual(view.copyKind, .formula)
        view.closeDocument()
        XCTAssertTrue(prepare?().utf8.elementsEqual(values.joined(separator: "\n").utf8) == true)
    }

    @MainActor func testSourceNoticeWheelAndDisclosureLifetime() throws {
        let view = reader()
        let panel = NSPanel(contentRect: view.frame, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.contentView = view.scrollView
        defer { view.closeDocument(); panel.contentView = nil }
        let tex = String(repeating: "\\unknown{x}\n", count: 90) + "last"
        let doc = try parse("$$\n" + tex + "\n$$" + String(repeating: "\n\nbody", count: 80))
        var style = ReadingStyle()
        weak var retired: SourceNotice?
        try autoreleasepool {
            view.show(doc, source: false, style: style, anchor: nil)
            panel.display()
            let box = try XCTUnwrap(view.tiles[0]?.subviews.compactMap { $0 as? SourceNotice }.first)
            retired = box
            let clip = try XCTUnwrap(box.preview.superview as? NSClipView)
            let event = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
                                              wheel1: -75, wheel2: 0, wheel3: 0))
            let start = view.viewport.minY
            box.preview.scrollWheel(with: try XCTUnwrap(NSEvent(cgEvent: event)))
            XCTAssertEqual(view.viewport.minY, start + 75, accuracy: 1)
            XCTAssertEqual(clip.bounds.minY, 0)
            let toggle = try XCTUnwrap(box.subviews.compactMap { $0 as? ReadingAction }.last)
            XCTAssertTrue(toggle.accessibilityPerformPress())
            XCTAssertTrue(toggle.isAccessibilityExpanded())
            XCTAssertEqual(view.expandedPreviews.count, 1)
            style.chinese.toggle()
            view.show(doc, source: false, style: style, anchor: nil)
        }
        CATransaction.flush()
        XCTAssertNil(retired)
        let restored = try XCTUnwrap(view.tiles[0]?.subviews.compactMap { $0 as? SourceNotice }.first)
        XCTAssertTrue(restored.expanded)
        view.show(try parse("other"), source: false, style: style, anchor: nil)
        XCTAssertTrue(view.expandedPreviews.isEmpty)
        XCTAssertFalse(panel.isVisible || panel.isKeyWindow)
    }
}
