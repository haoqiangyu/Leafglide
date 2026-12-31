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

    @MainActor func testMarkClicksDeferToTextSelectionAndExistingLinks() throws {
        let view = reader()
        let panel = pointerPanel(view)
        defer { view.closeDocument(); panel.contentView = nil }
        let doc = try parse("First sentence and [link](https://example.org) with a tail.")
        var actions = [[UUID]](), links = [String]()
        view.bindMarks { action, _, _ in if case .preview(let ids) = action { actions.append(ids) } }
        view.onLink = { links.append($0) }
        view.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        let r = doc.body.range(of: "sentence")
        let link = doc.body.range(of: "link")
        let marks = [MarkInk(UUID(), r, note: true), MarkInk(UUID(), doc.body.range(of: "sentence and link"), note: true)]
        view.setMarks(marks, hidden: false)
        func settle() { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.22)) }
        try gesture(view, clicks: 1, from: r.location + 2, through: [])
        settle()
        XCTAssertEqual(actions.map { Set($0) }, [Set(marks.map(\.id))])
        try gesture(view, clicks: 1, from: link.location + 1, through: [])
        XCTAssertEqual(links, ["https://example.org"])
        let run = try XCTUnwrap(view.tiles[0]?.texts.first)
        let rect = run.rect(at: link.location + 1)
        let menu = try XCTUnwrap(run.contextMenu(at: NSPoint(x: rect.midX, y: rect.midY)))
        XCTAssertTrue(menu.items.contains { $0.title == ReadingStyle().language.text("查看批注", "View note") })
        try gesture(view, clicks: 1, from: r.location + 2, through: [])
        try gesture(view, clicks: 2, from: r.location + 2, through: [])
        settle()
        XCTAssertEqual(view.selectedText, "sentence")
        try gesture(view, clicks: 1, from: r.location, through: [r.location + 3])
        XCTAssertFalse(view.selectedText.isEmpty)
        view.setMarks(marks, hidden: true)
        try gesture(view, clicks: 1, from: r.location + 2, through: [])
        settle()
        XCTAssertEqual(actions.count, 1)

        view.setMarks(marks, hidden: false)
        try gesture(view, clicks: 1, from: r.location + 2, through: [])
        settle()
        XCTAssertEqual(actions.count, 2)
        let preview = NSView(frame: .zero)
        panel.contentView?.addSubview(preview)
        view.markRail?.notePreview = preview
        try gesture(view, clicks: 2, from: r.location + 2, through: [])
        XCTAssertNil(preview.superview)
        XCTAssertEqual(view.selectedText, "sentence")
        XCTAssertEqual(actions.count, 2)
    }

    @MainActor func testMarkClicksSelectionToolbarActionsAndPreference() throws {
        let view = reader()
        let panel = pointerPanel(view)
        defer { view.closeDocument(); panel.contentView = nil }
        let doc = try parse("A first paragraph.\n\nChoose **several** words here.\n\nOne more paragraph.")
        var action: MarkAction?
        var copied = ""
        view.onCopy = { copied = $0 }
        view.bindMarks { event, _, _ in action = event }
        let rail = try XCTUnwrap(view.markRail)
        func press(_ action: SelectionToolbar.Action) throws {
            let bar = try XCTUnwrap(rail.selectionToolbar)
            XCTAssertEqual(bar.subviews.count, 3)
            XCTAssertTrue(rail.bounds.contains(bar.frame))
            XCTAssertEqual(rail.selectionButton?.isHidden, true)
            let button = try XCTUnwrap(bar.subviews.compactMap { $0 as? NSButton }.first { $0.tag == action.rawValue })
            XCTAssertTrue(button.isEnabled)
            XCTAssertNotNil(button.toolTip)
            button.performClick(nil)
            XCTAssertNil(rail.selectionToolbar)
            XCTAssertTrue(panel.firstResponder === view.page)
        }
        for source in [false, true] {
            view.show(doc, source: source, style: ReadingStyle(), anchor: nil)
            let text = try XCTUnwrap(view.coordinates?.text)
            let word = text.range(of: "several")
            let paragraph = text.range(of: "Choose")
            let at = word.location + 2
            try gesture(view, clicks: 2, from: at, through: [])
            XCTAssertEqual(view.selectedText, "several")
            try press(.note)
            guard case .annotate(let hit) = action else { return XCTFail("Missing note action") }
            XCTAssertEqual(hit.range, word)
            XCTAssertEqual(hit.source, source)
            XCTAssertEqual(hit.revision, doc.revision)
            try gesture(view, clicks: 1, from: paragraph.location, through: [NSMaxRange(word) - 1])
            let original = view.selectedText
            try press(.copy)
            XCTAssertEqual(copied, original)
            XCTAssertEqual(view.selectedText, original)
            try gesture(view, clicks: 1, from: NSMaxRange(word) - 1, through: [paragraph.location])
            try press(.bookmark)
            guard case .bookmark(let book) = action else { return XCTFail("Missing bookmark action") }
            XCTAssertEqual(book.bookmarkExcerpt?.location, paragraph.location)
            try gesture(view, clicks: 2, from: at, through: [])
            let old = try XCTUnwrap(rail.selectionToolbar)
            view.setSelectionToolbarEnabled(false)
            XCTAssertNil(old.superview)
            XCTAssertEqual(rail.selectionButton?.isHidden, false)
            try gesture(view, clicks: 2, from: at, through: [])
            XCTAssertNil(rail.selectionToolbar)
            XCTAssertEqual(view.noteHit?.range, word)
            view.setSelectionToolbarEnabled(true)
            try gesture(view, clicks: 2, from: at, through: [])
            XCTAssertNotNil(rail.selectionToolbar)
            view.cancelSelection()
            XCTAssertNil(rail.selectionToolbar)
            view.selectAll(true)
            XCTAssertNil(rail.selectionToolbar)
            view.cancelSelection()
        }
    }

    @MainActor func testMarkClicksToolbarStaysOutsideMultilineSelection() throws {
        let bounds = NSRect(x: 0, y: 0, width: 380, height: 250)
        let top = NSRect(x: 5, y: 68, width: 8, height: 19)
        let bottom = NSRect(x: 360, y: 170, width: 8, height: 19)
        for point in [top.origin, bottom.origin] {
            let frame = try XCTUnwrap(SelectionToolbar.placement(in: bounds, first: top, last: bottom, release: point))
            XCTAssertTrue(bounds.contains(frame))
            XCTAssertTrue(point == top.origin ? frame.maxY < top.minY : frame.minY > bottom.maxY)
        }
        let edge = bottom.offsetBy(dx: 0, dy: 55)
        let flipped = try XCTUnwrap(SelectionToolbar.placement(in: bounds, first: top, last: edge, release: edge.origin))
        XCTAssertLessThan(flipped.maxY, top.minY)
        XCTAssertLessThan(abs(flipped.midX - edge.midX), 60, "Keep the horizontal anchor near mouse-up")
        XCTAssertNil(SelectionToolbar.placement(in: bounds, first: top.offsetBy(dx: 0, dy: -60), last: edge, release: edge.origin))
        let side = try XCTUnwrap(SelectionToolbar.placement(in: bounds, first: top, last: edge, release: edge.origin,
                                                           isClear: { $0.maxX < edge.minX }))
        XCTAssertLessThan(side.maxX, edge.minX)
        XCTAssertLessThan(abs(side.midY - edge.midY), 25)
        // Reverse drag to just below the upper edge. A vertically centered
        // toolbar would collide with the second line and jump to the bottom.
        let head = NSRect(x: 138, y: 50, width: 8, height: 18)
        let nextLine = NSRect(x: 10, y: 72, width: 360, height: 18)
        let reverse = try XCTUnwrap(SelectionToolbar.placement(in: bounds, first: head, last: bottom,
            release: head.origin, isClear: { !$0.intersects(nextLine) && $0.maxX < head.minX }))
        XCTAssertLessThan(reverse.maxX, head.minX)
        XCTAssertLessThan(reverse.maxY, nextLine.minY)
        XCTAssertLessThan(abs(reverse.midY - head.midY), 24)
        let tall = NSRect(x: 107, y: 132, width: 22, height: 52)
        let small = NSRect(x: 182, y: 152, width: 8, height: 13)
        let mixed = try XCTUnwrap(SelectionToolbar.placement(in: bounds, first: tall, last: small, release: small.origin))
        XCTAssertGreaterThan(mixed.minY, tall.maxY)
        XCTAssertFalse(mixed.intersects(small))
    }

    @MainActor func testMarkClicksToolbarTimingScrollAndDocumentReplacement() throws {
        let view = reader()
        let panel = pointerPanel(view)
        defer { view.closeDocument(); panel.contentView = nil }
        view.bindMarks { _, _, _ in }
        let doc = try parse("Choose these words.\n\n" + String(repeating: "more paragraphs\n\n", count: 80))
        view.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        let rail = try XCTUnwrap(view.markRail)
        try gesture(view, clicks: 2, from: 2, through: [])
        let pending = try XCTUnwrap(rail.selectionToolbar)
        XCTAssertTrue(pending.isHidden)
        XCTAssertEqual(view.selectedText, "Choose")
        try gesture(view, clicks: 3, from: 2, through: [])
        XCTAssertNil(pending.superview)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.14))
        XCTAssertNil(pending.superview)
        XCTAssertTrue(view.selectedText.hasPrefix("Choose these words."))
        XCTAssertEqual(rail.selectionToolbar?.isHidden, false)
        XCTAssertTrue(panel.firstResponder === view.page)
        let original = view.selection
        view.scrollView.contentView.scroll(to: NSPoint(x: 0, y: 110))
        XCTAssertNil(rail.selectionToolbar)
        XCTAssertEqual(view.selection, original)
        view.scrollView.contentView.scroll(to: .zero)
        try gesture(view, clicks: 1, from: 1, through: [4, 7])
        XCTAssertEqual(rail.selectionToolbar?.isHidden, false)
        try gesture(view, clicks: 2, from: 2, through: [])
        view.show(try parse("Other document."), source: false, style: ReadingStyle(), anchor: nil)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.14))
        XCTAssertNil(rail.selectionToolbar)
        XCTAssertTrue(view.selectedText.isEmpty)
    }

    @MainActor func testMarkBookmarkPreviewAndSavedFramesMatch() throws {
        let view = reader()
        let panel = pointerPanel(view)
        defer { view.closeDocument(); panel.contentView = nil }
        view.bindMarks { _, _, _ in }
        let doc = try parse("# A tall title\n\nAn ordinary paragraph.\n\n> Block quote.")
        for source in [false, true] {
            view.show(doc, source: source, style: ReadingStyle(), anchor: nil)
            let rail = try XCTUnwrap(view.markRail)
            for text in ["tall", "ordinary", "Block"] {
                view.setMarks([], hidden: false)
                let i = view.model.text.range(of: text).location
                let run = try XCTUnwrap(view.tiles[view.model.index(i)]?.texts.first)
                let y = run.convert(run.rect(at: i), to: rail).midY
                let p = rail.convert(NSPoint(x: rail.pageInsets - 11, y: y), to: nil)
                let event = try XCTUnwrap(NSEvent.mouseEvent(with: .mouseMoved, location: p, modifierFlags: [],
                    timestamp: 0, windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0))
                rail.mouseMoved(with: event)
                let preview = try XCTUnwrap(rail.subviews.first)
                let frame = preview.frame
                XCTAssertEqual(frame.midY, y, accuracy: 1)
                let range = try XCTUnwrap(view.bookmarkHit(at: i)?.bookmarkExcerpt)
                view.setMarks([MarkInk(UUID(), range, note: false)], hidden: false)
                XCTAssertEqual(rail.subviews.first?.frame, frame)
            }
        }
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
