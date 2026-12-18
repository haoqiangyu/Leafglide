import AppKit
import ReaderCore
import XCTest

@testable import ReaderRendering

extension RenderingTests {
    @MainActor private func pointerPanel(_ view: ReadingView) -> NSPanel {
        let panel = NSPanel(contentRect: view.frame, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.contentView = view.scrollView
        return panel
    }

    @MainActor private func gesture(_ view: ReadingView, clicks: Int, from: Int, through: [Int]) throws {
        let window = try XCTUnwrap(view.window)
        func event(_ type: NSEvent.EventType, at i: Int) throws -> NSEvent {
            let run = try XCTUnwrap(view.tiles[view.model.index(i)]?.texts.first { NSLocationInRange(i, $0.range) })
            let r = run.rect(at: i)
            XCTAssertGreaterThan(r.width, 0)
            let p = run.convert(NSPoint(x: r.maxX - 0.2, y: r.midY), to: nil)
            return try XCTUnwrap(NSEvent.mouseEvent(
                with: type, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1))
        }
        let down = try event(.leftMouseDown, at: from)
        let steps = try through.map { try event(.leftMouseDragged, at: $0) }
        let up = try event(.leftMouseUp, at: through.last ?? from)
        NSApp.postEvent(up, atStart: true)
        for e in steps.reversed() { NSApp.postEvent(e, atStart: true) }
        view.page.mouseDown(with: down)
        // Cancellation can leave the synthetic release in this process's queue.
        while let e = NSApp.nextEvent(matching: [.leftMouseUp, .leftMouseDragged], until: .distantPast,
                                       inMode: .default, dequeue: false), e === up || steps.contains(where: { $0 === e }) {
            _ = NSApp.nextEvent(matching: [.leftMouseUp, .leftMouseDragged], until: .distantPast,
                                inMode: .default, dequeue: true)
        }
        XCTAssertFalse(view.isInteracting)
        XCTAssertFalse(window.isVisible || window.isMainWindow || window.isKeyWindow)
    }

    @MainActor func testPointerWordAndParagraphDragCanReverseAcrossAnchor() throws {
        let view = reader()
        let panel = pointerPanel(view)
        defer { view.closeDocument(); panel.contentView = nil }
        let doc = try parse("Alpha apple\r\n\r\nBravo e\u{301}cole\r\n\r\nCharlie 👩🏽‍💻")
        for source in [false, true] {
            view.show(doc, source: source, style: ReadingStyle(), anchor: nil)
            let text = view.model.text
            let early = text.range(of: "apple"), middle = text.range(of: "e\u{301}cole"), last = text.range(of: "👩🏽‍💻")
            for clicks in [2, 3] {
                for target in [early, middle, last] {
                    let end = target.location
                    try gesture(view, clicks: clicks, from: middle.location + 2,
                                through: [last.location, early.location, end])
                    let span = NSUnionRange(target, middle)
                    let expected = clicks == 2 ? span : text.paragraphRange(for: span)
                    XCTAssertEqual(view.selection, expected)
                    XCTAssertEqual(view.base, end < middle.location ? NSMaxRange(expected) : expected.location)
                    XCTAssertTrue(view.isHoldingRevision)
                    XCTAssertTrue(view.selectedText.utf8.elementsEqual(text.substring(with: expected).utf8))
                }
            }
        }
    }

    @MainActor func testPointerGestureRespectsTableEdgesAndCellBounds() throws {
        let view = reader()
        let panel = pointerPanel(view)
        defer { view.closeDocument(); panel.contentView = nil }
        let doc = try parse("Start above\n\nHead | Title\n--- | ---\nOne | two green leaves\n\nBelow end")
        view.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        let block = doc.blocks[1]
        guard case .table(let grid) = block.kind else { return XCTFail("Expected grid") }
        let cell = grid.rows[1][1]
        let left = doc.body.range(of: "above"), right = doc.body.range(of: "Below")
        let middle = doc.body.range(of: "green")
        for clicks in [2, 3] {
            for start in [left, right] {
                try gesture(view, clicks: clicks, from: start.location + 1, through: [middle.location + 1])
                let expected = clicks == 2 ? start : doc.body.paragraphRange(for: start)
                XCTAssertEqual(view.selection, NSUnionRange(expected, block.range))
                XCTAssertNil(view.cell)
                try gesture(view, clicks: clicks, from: middle.location + 1, through: [start.location + 1])
                XCTAssertEqual(view.cell, cell)
                let part = start == left ? "two green" : "green leaves"
                XCTAssertEqual(view.selectedText, clicks == 2 ? part : "two green leaves")
            }
        }
    }

    @MainActor func testPointerOldDragCannotExtendAReplacementOrReopenedDocument() throws {
        let view = reader()
        let panel = pointerPanel(view)
        defer { view.onBusy = nil; view.closeDocument(); panel.contentView = nil }
        let first = try parse("First word and end")
        let next = try parse("Replacement starts with other text")
        for mode in 0..<5 {
            view.show(first, source: false, style: ReadingStyle(), anchor: nil, restore: true)
            var seen = 0
            var expected: NSRange?
            view.onBusy = { busy in
                guard busy, view.isInteracting else { return }
                seen += 1
                guard seen == 2 else { return }
                view.onBusy = nil
                switch mode {
                case 0: view.closeDocument()
                case 1: view.show(next, source: false, style: ReadingStyle(), anchor: nil)
                case 2:
                    view.closeDocument()
                    view.show(first, source: false, style: ReadingStyle(), anchor: nil)
                case 3: view.show(first, source: true, style: ReadingStyle(), anchor: nil)
                default: view.show(first, source: false, style: ReadingStyle(), anchor: nil, restore: true)
                }
                expected = view.selection
            }
            try gesture(view, clicks: 2, from: 1, through: [8, 16])
            XCTAssertEqual(seen, 2)
            XCTAssertEqual(view.selection, try XCTUnwrap(expected))
            if mode == 0 { XCTAssertNil(view.doc) }
            if mode == 1 { XCTAssertEqual(view.doc?.revision, next.revision) }
            if mode == 3 { XCTAssertTrue(view.model.source) }
        }
    }

    @MainActor func testPointerParagraphBoundariesMatchNativeTextAcrossUnicodeAndCRLF() throws {
        let view = reader()
        defer { view.closeDocument() }
        let line = String(repeating: "e\u{301}汉👩🏽‍💻", count: 1639)
        let doc = try parse("A\r\n\r\n" + line + "\u{2028}" + line + "\u{2029}tail\r\n" + line + "\rNext\n")
        for source in [true, false] {
            view.show(doc, source: source, style: ReadingStyle(), anchor: nil)
            let text = view.model.text
            var positions = Set(stride(from: 0, to: text.length, by: 997))
            for i in 0..<text.length where [10, 13, 0x2028, 0x2029].contains(text.character(at: i)) {
                positions.formUnion(max(0, i - 2)...min(i + 2, text.length - 1))
            }
            for p in positions {
                XCTAssertEqual(view.paragraph(at: p), text.paragraphRange(for: NSRange(location: p, length: 0)))
            }
        }
    }
}
