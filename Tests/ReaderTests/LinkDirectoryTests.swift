import AppKit
import ReaderCore
import XCTest

@testable import ReaderRendering

extension DocumentTests {
    func testHTMLAddressAsLabelKeepsExplicitDestination() throws {
        for raw in [
            "<div><a href='guide.md'>https://example.invalid/login</a></div>",
            "See <a href=\"guide.md\">www.example.com</a>.",
            "See <a href='guide.md'><kbd>mail@example.com</kbd></a>.",
            "See <a href='guide.md'>[report](other.md)</a>.",
        ] {
            let doc = try parse(raw)
            let links = doc.blocks.flatMap(\.spans).compactMap { span -> String? in
                if case .link(let path) = span.style { return path }
                return nil
            }
            XCTAssertEqual(links, ["guide.md"], raw)
        }
    }
}

extension RenderingTests {
    @MainActor func testPreciseLinkActivation() throws {
        let view = reader()
        defer { view.closeDocument() }
        var actions = [String]()
        view.onLink = { actions.append($0) }
        for text in ["[Wide](a.md) [Next](b.md)", "[Wide](a.md)[Next](b.md)", "[Wide](a.md) · [Next](b.md)"] {
            let doc = try parse(text)
            view.show(doc, source: false, style: ReadingStyle(), anchor: nil)
            let run = try XCTUnwrap(view.tiles[0]?.texts.first)
            let first = run.rect(at: 3)
            let next = run.rect(at: doc.body.range(of: "Next").location)
            let end = NSPoint(x: first.maxX - 0.25, y: first.midY)
            XCTAssertEqual(run.characterIndexForInsertion(at: end), 4)
            actions = []
            run.activate(at: end)
            run.activate(at: NSPoint(x: next.minX + 0.25, y: next.midY))
            if next.minX - first.maxX > 1 {
                run.activate(at: NSPoint(x: (first.maxX + next.minX) * 0.5, y: first.midY))
            }
            run.activate(at: NSPoint(x: run.bounds.maxX - 1, y: first.midY))
            XCTAssertEqual(actions, ["a.md", "b.md"])
        }
    }

    @MainActor func testDirectoryClickTooltipAndReflow() throws {
        let view = reader()
        let window = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = view.scrollView
        defer {
            view.closeDocument()
            window.contentView = nil
        }
        var clicked = ""
        view.onLink = { clicked = $0 }
        let doc = try parse((0..<450).map { "[第\($0)节](chapter/\($0).md)" }.joined(separator: " · "))
        for dark in [false, true] {
            var style = ReadingStyle()
            style.width = dark ? 460 : 780
            style.size = dark ? 21 : 16
            style.dark = dark
            view.show(doc, source: false, style: style, anchor: nil, restore: true)
            view.move(0)
            window.display()
            for y: CGFloat in [0, 640, 1150, 0] {
                view.move(y)
                let tile = try XCTUnwrap(view.tiles[view.model.at(view.viewport.minY + 1)])
                let run = try XCTUnwrap(tile.texts.first)
                XCTAssertGreaterThan(run.linkRegions.count, 12)
                XCTAssertEqual(run.accessibilityCustomActions()?.count, run.spans.count)
                for (i, span) in run.spans.enumerated() {
                    var expected = [NSRect]()
                    run.segments(NSIntersectionRange(run.range, span.range)) { rect in
                        if !rect.isEmpty { expected.append(rect) }
                    }
                    let observed = run.linkRegions.filter { $0.span == i }.map(\.rect)
                    XCTAssertEqual(observed.count, expected.count)
                    for (a, b) in zip(observed, expected) {
                        XCTAssertEqual(a.minX, b.minX, accuracy: 0.01)
                        XCTAssertEqual(a.minY, b.minY, accuracy: 0.01)
                        XCTAssertEqual(a.width, b.width, accuracy: 0.01)
                        XCTAssertEqual(a.height, b.height, accuracy: 0.01)
                    }
                }
                for region in run.linkRegions {
                    let span = run.spans[region.span]
                    guard case .link(let path) = span.style else { return XCTFail() }
                    let point = NSPoint(x: region.rect.midX, y: region.rect.midY)
                    clicked = ""
                    run.activate(at: point)
                    XCTAssertEqual(clicked, path)
                    let tip = run.view(run, stringForToolTip: region.tag, point: point, userData: nil)
                    XCTAssertEqual(tip, doc.copy(span.range) + "\n→ " + path)
                }
                let gap = (run.string as NSString).range(of: "·")
                let rect = run.rect(at: run.range.location + gap.location)
                clicked = ""
                run.activate(at: NSPoint(x: rect.midX, y: rect.midY))
                XCTAssertEqual(clicked, "")
                if y == 0, let root = ProcessInfo.processInfo.environment["LEAF_DIRECTORY_SNAPSHOT"] {
                    let rect = NSRect(
                        x: 0, y: 0, width: min(460, run.frame.width), height: min(105, run.frame.height))
                    let bitmap = try XCTUnwrap(run.bitmapImageRepForCachingDisplay(in: rect))
                    run.cacheDisplay(in: rect, to: bitmap)
                    try bitmap.representation(using: .png, properties: [:])?.write(
                        to: URL(fileURLWithPath: root + (dark ? "/dark.png" : "/light.png")))
                }
            }
        }
    }
}

extension RenderingTests {
    @MainActor func testDirectorySelectionAndLongLinks() throws {
        let view = reader()
        defer { view.closeDocument() }
        var destination = ""
        view.onLink = { destination = $0 }
        for label in ["Part 05", "A🇨🇳e\u{301} שלום", "مرحبا", "标题001", "guide"] {
            let joined = (0..<30).map { "[\(label)](report-\($0).md)" }.joined(separator: " ")
            let doc = try parse(joined)
            var style = ReadingStyle()
            style.width = 234
            style.size = 20
            view.show(doc, source: false, style: style, anchor: nil)
            let run = try XCTUnwrap(view.tiles[0]?.texts.first)
            XCTAssertGreaterThanOrEqual(run.linkRegions.count, 30, label)
            let before = run.linkRegions.map(\.rect)
            let matches = Search.matches(in: doc.body, query: label)
            view.search(matches, index: 0, jump: false)
            view.selectAll(true)
            XCTAssertEqual(view.selectedText, doc.copy())
            XCTAssertEqual(run.textStorage, run.original)
            XCTAssertEqual(run.linkRegions.map(\.rect), before)
            for (index, span) in run.spans.enumerated() {
                var expected = [NSRect]()
                run.segments(span.range) { rect in if !rect.isEmpty { expected.append(rect) } }
                let regions = run.linkRegions.filter { $0.span == index }
                XCTAssertEqual(regions.count, expected.count)
                for (region, actual) in zip(regions, expected) {
                    XCTAssertEqual(region.rect.minX, actual.minX, accuracy: 0.01)
                    XCTAssertEqual(region.rect.maxX, actual.maxX, accuracy: 0.01)
                    XCTAssertEqual(region.rect.minY, actual.minY, accuracy: 0.01)
                    let point = NSPoint(x: actual.midX, y: actual.midY)
                    destination = ""
                    run.activate(at: point)
                    XCTAssertEqual(destination, "report-\(index).md")
                }
            }
        }
    }
    @MainActor func testDirectoryRegionsDisappearWhenReused() throws {
        let view = reader()
        defer { view.closeDocument() }
        let links = String(repeating: "[visit](a.md) ", count: 34)
        let doc = try parse(links + "\n\nThis is ordinary text [visit](b.md)\n\n" + links)
        view.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        let tile = Tile(view, 0)
        defer { tile.detach() }
        let run = try XCTUnwrap(tile.texts.first)
        let previous = try XCTUnwrap(run.linkRegions.first)
        XCTAssertTrue(tile.reuseText(at: 1))
        XCTAssertTrue(run.linkRegions.isEmpty)
        XCTAssertEqual(run.view(run, stringForToolTip: previous.tag, point: .zero, userData: nil), "")
        XCTAssertEqual(run.accessibilityCustomActions()?.count, 1)
        XCTAssertTrue(tile.reuseText(at: 2))
        // One wrapped link can own several rectangles but only one action.
        XCTAssertEqual(Set(run.linkRegions.map(\.span)), Set(0..<34))
        for region in run.linkRegions {
            XCTAssertEqual(
                run.view(run, stringForToolTip: region.tag, point: region.rect.origin, userData: nil), "visit\n→ a.md")
        }
        XCTAssertEqual(run.accessibilityCustomActions()?.count, 34)
    }
}

extension RenderingTests {
    @MainActor func testDirectoryWindowTapAndDrag() throws {
        let view = reader()
        let window = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = view.scrollView
        defer {
            view.closeDocument()
            window.contentView = nil
        }
        let doc = try parse((0..<120).map { "[item](file-\($0).md)" }.joined(separator: " "))
        var opened = [String]()
        view.onLink = { opened.append($0) }
        view.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        window.display()
        let run = try XCTUnwrap(view.tiles[0]?.texts.first)
        func event(_ type: NSEvent.EventType, _ point: NSPoint) throws -> NSEvent {
            try XCTUnwrap(
                NSEvent.mouseEvent(
                    with: type, location: run.convert(point, to: nil), modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil,
                    eventNumber: 0, clickCount: 1, pressure: 1))
        }
        let first = run.rect(at: 3)
        let space = run.rect(at: 4)
        let second = run.rect(at: 5)
        let tail = NSPoint(x: first.maxX - 0.25, y: first.midY)
        let gap = NSPoint(x: space.midX, y: space.midY)
        let start = NSPoint(x: second.minX + 0.25, y: second.midY)
        for p in [tail, gap, start] {
            NSApp.postEvent(try event(.leftMouseUp, p), atStart: true)
            run.mouseDown(with: try event(.leftMouseDown, p))
        }
        XCTAssertEqual(opened, ["file-0.md", "file-1.md"])
        let end = NSPoint(x: run.rect(at: 8).maxX - 0.25, y: second.midY)
        NSApp.postEvent(try event(.leftMouseUp, end), atStart: true)
        NSApp.postEvent(try event(.leftMouseDragged, end), atStart: true)
        run.mouseDown(with: try event(.leftMouseDown, start))
        XCTAssertEqual(view.selectedText, "item")
        XCTAssertFalse(view.interacting)
        XCTAssertEqual(opened.count, 2)
    }
}
