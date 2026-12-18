import AppKit
import ReaderCore
import XCTest

@testable import ReaderRendering

extension RenderingTests {
    @MainActor private func arrow(_ key: UInt16, in view: ReadingView, shift: Bool = true) throws {
        let event = try XCTUnwrap(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero,
                modifierFlags: shift ? [.shift] : [], timestamp: 0, windowNumber: 0, context: nil, characters: "",
                charactersIgnoringModifiers: "", isARepeat: false, keyCode: key))
        XCTAssertTrue(view.handle(event))
    }

    @MainActor func testKeyboardCanRetractWholeTableInEitherDirection() throws {
        let doc = try parse("Before\n\nH | V\n--- | ---\n1 | text\n2 | end\n\nAfter")
        let v = reader()
        defer { v.closeDocument() }
        v.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        let r = doc.blocks[1].range
        v.base = 0
        v.focus = NSMaxRange(r)
        try arrow(123, in: v)
        XCTAssertEqual(v.focus, r.location)
        XCTAssertEqual(v.selectedText, "Before\n")
        try arrow(124, in: v)
        XCTAssertEqual(v.focus, NSMaxRange(r))
        v.base = doc.body.length
        v.focus = r.location
        try arrow(124, in: v)
        XCTAssertEqual(v.focus, NSMaxRange(r))
        XCTAssertEqual(v.selectedText, "\nAfter")
        try arrow(123, in: v)
        XCTAssertEqual(v.focus, r.location)
    }

    @MainActor func testKeyboardStartsFromNavigationTargetAndKeepsActiveSelection() throws {
        let doc = try parse(String(repeating: "abc\n\n", count: 1000) + "## 👩🏽‍💻 e\u{301}\n\n尾声")
        let v = reader()
        defer { v.closeDocument() }
        v.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        let target = try XCTUnwrap(doc.headings.last)
        v.goToHeading(target.block)
        try arrow(124, in: v)
        XCTAssertEqual(v.selectedText, "👩🏽‍💻")
        try arrow(124, in: v)
        try arrow(124, in: v)
        XCTAssertEqual(v.selectedText, "👩🏽‍💻 e\u{301}")
        let before = v.selection
        v.jump(to: 0, flash: false)
        XCTAssertEqual(v.selection, before)
    }

    @MainActor func testKeyboardReversesLargeDocumentSelectionAtComposedEdges() throws {
        let text = "👩🏽‍💻开始\n\n" + String(repeating: "x\n\n", count: 500) + "收尾e\u{301}"
        let v = reader()
        defer { v.closeDocument() }
        let doc = try parse(text)
        v.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        v.selectAll(true)
        try arrow(123, in: v, shift: false)
        XCTAssertEqual(v.selection, NSRange(location: 0, length: 0))
        try arrow(124, in: v)
        XCTAssertEqual(v.selectedText, "👩🏽‍💻")
        try arrow(124, in: v, shift: false)
        XCTAssertEqual(v.focus, ("👩🏽‍💻" as NSString).length)
        XCTAssertEqual(v.selection.length, 0)
    }

    @MainActor func testCellFocusClampsKeyboardAndWholeDocumentOverride() throws {
        let doc = try parse("A | B\n---|---\nfoo | 👩🏽‍💻\n")
        let v = reader()
        defer { v.closeDocument() }
        v.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        guard case .table(let table) = doc.blocks[0].kind else { return XCTFail() }
        let r = table.rows[1][1]
        v.cell = r
        v.base = r.location
        v.focus = r.location
        try arrow(124, in: v)
        try arrow(124, in: v)
        XCTAssertEqual(v.selectedText, "👩🏽‍💻")
        try arrow(123, in: v, shift: false)
        v.selectAll(false)
        XCTAssertEqual(v.selectedText, "👩🏽‍💻")
        v.selectAll(true)
        XCTAssertEqual(v.selectedText, "A\tB\nfoo\t👩🏽‍💻")
    }

    @MainActor func testExpandedDiagramCopyDefersExtractionAndPinsVersion() throws {
        let diagram = String(repeating: "小图", count: 60000) + "\n"
        let d = try parse("before\n\n```mermaid\n" + diagram + "```\n\nafter")
        let r = d.blocks[1].range
        XCTAssertEqual(r.length, 7)
        XCTAssertTrue(d.needsBackgroundCopy(r, sourceMode: false))
        XCTAssertFalse(d.needsBackgroundCopy(r, sourceMode: true))
        XCTAssertFalse(d.needsBackgroundCopy(d.blocks[2].range, sourceMode: false))
        XCTAssertFalse(d.needsBackgroundCopy(d.blocks[0].range, sourceMode: false))
        let v = reader()
        defer { v.closeDocument() }
        v.show(d, source: false, style: ReadingStyle(), anchor: nil)
        var job: (() -> String)?
        v.onLargeCopy = { job = $0 }
        v.onCopy = { _ in XCTFail("Expanded diagram on main thread") }
        v.copyRange(NSRange(location: r.location + 1, length: 1))
        v.show(try parse("new"), source: false, style: ReadingStyle(), anchor: nil)
        XCTAssertTrue(try XCTUnwrap(job)().utf8.elementsEqual(diagram.utf8))
    }

    @MainActor func testDraggingOverSearchHitPreservesLayoutAndRestoresInk() throws {
        let v = reader()
        let window = NSWindow(contentRect: v.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = v.scrollView
        defer {
            v.closeDocument()
            window.contentView = nil
        }
        let d = try parse("开头 hello " + String(repeating: "plain text 👩🏽‍💻 ", count: 120))
        v.show(d, source: false, style: ReadingStyle(), anchor: nil)
        v.search(Search.matches(in: d.body, query: "hello"), index: 0, jump: false)
        window.display()
        let run = try XCTUnwrap(v.tiles[0]?.texts.first)
        func bitmap() throws -> Data {
            let r = run.bounds.intersection(NSRect(x: 0, y: 0, width: 260, height: 40))
            let b = try XCTUnwrap(run.bitmapImageRepForCachingDisplay(in: r))
            run.cacheDisplay(in: r, to: b)
            return try XCTUnwrap(b.representation(using: .png, properties: [:]))
        }
        let before = try bitmap()
        let highlighted = try XCTUnwrap(run.textStorage?.copy() as? NSAttributedString)
        let rect = run.rect(at: 52)
        v.interacting = true
        v.base = 0
        for i in 1...9 {
            v.focus = i
            v.changedSelection()
            XCTAssertTrue(run.textStorage?.isEqual(to: highlighted) == true)
            XCTAssertEqual(run.rect(at: 52), rect)
        }
        XCTAssertFalse(try bitmap() == before)
        v.interacting = false
        v.changedSelection()
        v.focus = 0
        v.changedSelection()
        XCTAssertTrue(try bitmap() == before)
    }

    @MainActor func testKeyboardShiftVerticalTracksParagraphsAndWrappedLines() throws {
        let d = try parse("abcd\n\nabcd\n\n" + String(repeating: "甲乙丙丁", count: 250))
        let v = reader()
        defer { v.closeDocument() }
        v.show(d, source: false, style: ReadingStyle(), anchor: nil)
        v.jump(to: 2, flash: false)
        try arrow(125, in: v)
        XCTAssertEqual(v.selectedText, "cd\nab")
        try arrow(126, in: v)
        XCTAssertEqual(v.focus, 2)
        let start = d.blocks[2].range.location
        v.jump(to: start, flash: false)
        try arrow(125, in: v)
        XCTAssertGreaterThan(v.focus, start + 5)
        try arrow(126, in: v)
        XCTAssertEqual(v.focus, start)
        XCTAssertEqual(v.selection.length, 0)
    }

    @MainActor func testStyledDragPreservesCodeLinkAndSearchInBothThemes() throws {
        let doc = try parse("`code` [site](guide.md) **bold**")
        let v = reader()
        let window = NSWindow(contentRect: v.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = v.scrollView
        defer {
            v.closeDocument()
            window.contentView = nil
        }
        for dark in [false, true] {
            var style = ReadingStyle()
            style.dark = dark
            v.show(doc, source: false, style: style, anchor: nil)
            v.search(Search.matches(in: doc.body, query: "site"), index: 0, jump: false)
            window.display()
            let run = try XCTUnwrap(v.tiles[0]?.texts.first)
            let rect = run.rect(at: 1).intersection(run.bounds)
            func code() throws -> Data {
                let b = try XCTUnwrap(run.bitmapImageRepForCachingDisplay(in: rect))
                run.cacheDisplay(in: rect, to: b)
                return try XCTUnwrap(b.representation(using: .png, properties: [:]))
            }
            let ink = try code()
            let highlighted = try XCTUnwrap(run.textStorage?.copy() as? NSAttributedString)
            v.interacting = true
            v.base = 0
            v.focus = doc.body.length
            v.changedSelection()
            XCTAssertFalse(try code() == ink)
            XCTAssertTrue(run.textStorage?.isEqual(to: highlighted) == true)
            XCTAssertEqual(run.rect(at: 1), rect)
            XCTAssertEqual(v.selectedText, "code site bold")
            v.interacting = false
            v.focus = 0
            v.changedSelection()
            XCTAssertTrue(try code() == ink)
            XCTAssertNotNil(run.textStorage?.attribute(.backgroundColor, at: 5, effectiveRange: nil))
        }
    }

    @MainActor func testTableAtDocumentStartCannotBePartiallySelectedFromOutside() throws {
        let d = try parse("A | B\n---|---\nfirst | second\n\nLast")
        let v = reader()
        defer { v.closeDocument() }
        v.show(d, source: false, style: ReadingStyle(), anchor: nil)
        let table = d.blocks[0].range
        v.extend(to: 4)
        XCTAssertEqual(v.selection, table)
        v.extend(to: 0)
        XCTAssertEqual(v.selection.length, 0)
        for key: UInt16 in [123, 124] {
            v.jump(to: 4, flash: false)
            try arrow(key, in: v)
            XCTAssertEqual(v.selection, table)
            try arrow(key == 123 ? 124 : 123, in: v)
            XCTAssertEqual(v.selection.length, 0)
        }
    }

}

extension RenderingTests {
    @MainActor func testKeyboardColumnAcrossShortLines() throws {
        let v = reader()
        defer { v.closeDocument() }
        let rows = ["0123456789", "中文连续段落混排测试", "אבגדהוזחטי", "مرحبا بالعالم", "AB אבגדהוז XYZ", "e\u{301}👩🏽‍💻甲乙丙丁戊己"]
        for (id, line) in rows.enumerated() {
            for mode in 0...3 {
                let sep = ["\n\n", "  \n", "\r\n", "\n"][mode]
                let body = [line, "x", line].joined(separator: sep)
                let doc = try parse(mode == 3 ? "```\n" + body + "\n```" : body)
                v.show(doc, source: mode == 2, style: ReadingStyle(), anchor: nil)
                let offset = String(line.prefix(5)).utf16.count
                let text = v.model.text
                let middle = text.range(of: "x").location + 1
                let last = text.range(of: line, options: .backwards).location + offset
                v.jump(to: offset, flash: false)
                var seen = [Int]()
                for key: UInt16 in [125, 125, 126, 126] {
                    try arrow(key, in: v)
                    seen.append(v.focus)
                }
                print("COLUMN", id, mode, offset, middle, last, seen)
                XCTAssertEqual(seen, [middle, last, middle, offset])
            }
        }
    }
}

extension RenderingTests {
    @MainActor func testKeyboardColumnAcrossEmptySourceLinesAndReversal() throws {
        let v = reader()
        defer { v.closeDocument() }
        for sep in ["\n", "\r\n", "\r"] {
            let text = ["abcdefgh", "", "abcdefgh", "xy", "abcdefgh"].joined(separator: sep)
            let doc = try parse(text)
            v.show(doc, source: true, style: ReadingStyle(), anchor: nil)
            v.jump(to: 6, flash: false)
            let starts = (0..<5).map { doc.source.lineOffsets[$0] }
            let expected = [6, starts[1], starts[2] + 6, starts[3] + 2, starts[4] + 6]
            for (step, i) in [1, 2, 3, 4, 3, 2, 1, 0].enumerated() {
                try arrow(step < 4 ? 125 : 126, in: v)
                XCTAssertEqual(v.focus, expected[i], "step \(i)")
            }
        }
    }
    @MainActor func testKeyboardColumnResetsOnNewSelection() throws {
        let v = reader()
        defer { v.closeDocument() }
        let doc = try parse("abcdefgh\n\nab\n\nabcdefgh")
        v.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        v.jump(to: 6, flash: false)
        try arrow(125, in: v)
        XCTAssertEqual(v.focus, 11)
        try arrow(123, in: v)
        try arrow(125, in: v)
        XCTAssertEqual(v.focus, 13)
        try arrow(126, in: v)
        try arrow(126, in: v)
        XCTAssertEqual(v.focus, 1)
        v.selectAll(true)
        try arrow(123, in: v, shift: false)
        v.jump(to: 4, flash: false)
        try arrow(125, in: v)
        try arrow(125, in: v)
        XCTAssertEqual(v.focus, 16)
    }
}

extension RenderingTests {
    @MainActor func testKeyboardClusterRectAtAnyUTF16Offset() throws {
        let v = reader()
        defer { v.closeDocument() }
        let clusters = ["e\u{301}", "👩🏽‍💻", "🇨🇳", "𠮷", "1️⃣", "שָ", "مُ"]
        let line = clusters.joined(separator: " ")
        let doc = try parse(String(repeating: "中文段落 ", count: 70) + "  \n" + line)
        for source in [false, true] {
            for size: CGFloat in [12, 16, 24] {
                var style = ReadingStyle()
                style.size = size
                v.show(doc, source: source, style: style, anchor: nil)
                for (id, cluster) in clusters.enumerated() {
                    let r = v.model.text.range(of: cluster, options: .literal)
                    v.jump(to: r.location, flash: false)
                    let run = try XCTUnwrap(v.tiles[v.model.index(r.location)]?.texts.first)
                    let box = run.rect(at: r.location)
                    XCTAssertGreaterThan(box.height, 0)
                    XCTAssertGreaterThan(box.width, 0)
                    for i in r.location..<NSMaxRange(r) {
                        XCTAssertEqual(run.rect(at: i), box)
                    }
                    print("CLUSTER", source ? 1 : 0, Int(size), id, r.length, box.width, box.height)
                }
            }
        }
    }

    @MainActor func testKeyboardColumnAcrossRecycledSourceRows() throws {
        let v = reader()
        defer { v.closeDocument() }
        let line = "0123456789👩🏽‍💻中文"
        let group = [line, "x", "", line].joined(separator: "\r\n") + "\r\n"
        let doc = try parse(String(repeating: group, count: 25000))
        v.show(doc, source: true, style: ReadingStyle(), anchor: nil)
        let rows = doc.source.lineOffsets
        let first = 99000
        let start = rows[first] + 8
        v.jump(to: start, flash: false)
        let count = 128
        var peak = 0
        for step in 1...(2 * count) {
            try autoreleasepool { try arrow(step <= count ? 125 : 126, in: v) }
            let row = first + min(step, 2 * count - step)
            let expected = rows[row] + [8, 1, 0, 8][row % 4]
            peak = max(peak, v.tiles.count)
            guard v.focus == expected else {
                return XCTFail("Step \(step), expected \(expected), got \(v.focus)")
            }
            XCTAssertEqual(v.selection, NSRange(location: start, length: expected - start))
            if step == count {
                XCTAssertEqual(v.selectedText, v.model.text.substring(with: v.selection))
            }
        }
        print("COLUMN_REUSE", rows.count, 2 * count, peak, v.selection.length)
        XCTAssertLessThan(peak, 128)
        XCTAssertEqual(v.selection.length, 0)
    }
}
