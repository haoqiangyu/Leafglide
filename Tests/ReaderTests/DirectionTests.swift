import AppKit
import ReaderCore
import XCTest

@testable import ReaderRendering

extension RenderingTests {
    @MainActor private func horizontal(_ view: ReadingView, left: Bool, word: Bool = false,
                                       shift: Bool = true) throws {
        var flags: NSEvent.ModifierFlags = []
        if word { flags.insert(.option) }
        if shift { flags.insert(.shift) }
        let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
            timestamp: 0, windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "",
            isARepeat: false, keyCode: left ? 123 : 124))
        view.page.keyDown(with: event)
    }

    @MainActor func testDirectionReversesAtOriginalAnchorAndResetsOnReplacement() throws {
        let view = reader()
        defer { view.closeDocument() }
        for source in [false, true] {
            for line in ["שלום עולם", "أَهْلًا بالعالم", "👩🏽‍💻 שלום 42", "کلام فارسی"] {
                let doc = try parse(line)
                view.show(doc, source: source, style: ReadingStyle(), anchor: nil)
                var prefix = ""
                for c in line {
                    prefix.append(c)
                    try horizontal(view, left: true)
                    XCTAssertTrue(view.selectedText.utf8.elementsEqual(prefix.utf8))
                }
                for _ in line {
                    prefix.removeLast()
                    try horizontal(view, left: false)
                    XCTAssertEqual(view.selectedText, prefix)
                }
                XCTAssertEqual(view.focus, 0)
                try horizontal(view, left: true, shift: false)
                XCTAssertEqual(view.focus, String(line.prefix(1)).utf16.count)
                view.show(try parse("New content"), source: source, style: ReadingStyle(), anchor: nil)
                try horizontal(view, left: false, word: true)
                XCTAssertEqual(view.selectedText, "New")
            }
        }
    }

    @MainActor func testDirectionDoesNotBounceBetweenMixedParagraphsOrSplitCRLF() throws {
        let view = reader()
        defer { view.closeDocument() }
        for source in [false, true] {
            for left in [false, true] {
                let lines = left ? ["אבג", "abc", "ده"] : ["abc", "אבג", "xyz"]
                let doc = try parse(lines.joined(separator: "\r\n\r\n"))
                for shift in [false, true] {
                    view.show(doc, source: source, style: ReadingStyle(), anchor: nil, restore: true)
                    let text = view.model.text as String
                    var positions = [0]
                    for c in text { positions.append(positions.last! + String(c).utf16.count) }
                    for p in positions.dropFirst() {
                        try horizontal(view, left: left, shift: shift)
                        XCTAssertEqual(view.focus, p)
                    }
                    if shift { XCTAssertEqual(view.selectedText, text) }
                    for p in positions.dropLast().reversed() {
                        try horizontal(view, left: !left, shift: shift)
                        XCTAssertEqual(view.focus, p)
                    }
                }
            }
        }
    }

    @MainActor func testDirectionWordNavigationPreservesTableAndCellSemantics() throws {
        let doc = try parse("Intro\n\nOne | Two | Three\n---|---|---\nhello | שלום עולם | last\n\nEnd")
        let view = reader()
        defer { view.closeDocument() }
        view.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        guard case .table(let table) = doc.blocks[1].kind else { return XCTFail() }
        let block = doc.blocks[1].range
        view.base = 5
        view.focus = 5
        try horizontal(view, left: false, word: true)
        XCTAssertEqual(view.focus, NSMaxRange(block))
        XCTAssertEqual(view.selectedText, "\n" + doc.copy(block))
        try horizontal(view, left: true, word: true)
        XCTAssertEqual(view.focus, block.location)
        let cell = table.rows[1][1]
        view.cell = cell
        view.base = cell.location
        view.focus = cell.location
        try horizontal(view, left: true, word: true)
        XCTAssertEqual(view.selectedText, "שלום")
        for _ in 0..<3 { try horizontal(view, left: true, word: true) }
        XCTAssertEqual(view.selectedText, "שלום עולם")
        XCTAssertEqual(view.focus, NSMaxRange(cell))
        for _ in 0..<3 { try horizontal(view, left: false, word: true) }
        XCTAssertEqual(view.focus, cell.location)
        XCTAssertEqual(view.cell, cell)
    }

    @MainActor func testDirectionWordCrossesSlicesAndFindsInteriorDelimiters() throws {
        let view = reader()
        defer { view.closeDocument() }
        // The mixed word has a period beyond the repeated-text fast path,
        // with transitions between ASCII digits, Greek and combining marks.
        let mixed = String(repeating: "3", count: 101) + String(repeating: "δέλτα", count: 47) + "e\u{301}"
        for word in ["hello", "abc123", "שלום", "e\u{301}a", "با", mixed] {
            let long = String(repeating: word, count: word == mixed ? 120 : 3000)
            let input = "start " + long + " / " + long + " end"
            let doc = try parse(input)
            for source in [false, true] {
                view.show(doc, source: source, style: ReadingStyle(), anchor: nil)
                let first = 6
                let last = first + long.utf16.count
                for back in [false, true] {
                    view.base = first
                    view.focus = first
                    view.jump(to: back ? last : first, flash: false)
                    try horizontal(view, left: back, word: true)
                    XCTAssertEqual(view.focus, back ? first : last)
                    XCTAssertTrue(view.selectedText.utf8.elementsEqual(long.utf8))
                    XCTAssertLessThan(view.tiles.count, 64)
                }
            }
        }
    }

    @MainActor func testDirectionRepeatedSymbolsDoNotHideWords() throws {
        let view = reader()
        defer { view.closeDocument() }
        for unit in ["👩🏽‍💻", "👩🏽‍💻💚", "   ", "🌐🎒", "—"] {
            let pad = String(repeating: unit, count: 8193)
            let text = "head " + pad + "middle" + pad + " tail"
            let doc = try parse(text)
            view.show(doc, source: true, style: ReadingStyle(), anchor: nil)
            let middle = (text as NSString).range(of: "middle")
            view.jump(to: 5, flash: false)
            try horizontal(view, left: false, word: true)
            XCTAssertEqual(view.focus, NSMaxRange(middle))
            view.base = 0
            view.focus = 0
            view.jump(to: text.utf16.count - 5, flash: false)
            try horizontal(view, left: true, word: true)
            XCTAssertEqual(view.focus, middle.location)
        }
    }

    @MainActor func testDirectionFirstStrongCharacterCanBeOffscreen() throws {
        let view = reader()
        defer { view.closeDocument() }
        for ending in ["שלום", "مرحبا", "Hello"] {
            let line = String(repeating: "123?", count: 6300) + ending
            let doc = try parse(line)
            for source in [false, true] {
                view.show(doc, source: source, style: ReadingStyle(), anchor: nil)
                for pos in [0, 16003, 25200] {
                    view.jump(to: pos, flash: false)
                    view.base = pos
                    view.focus = pos
                    try horizontal(view, left: ending != "Hello")
                    XCTAssertEqual(view.focus, pos + 1, "\(ending) source=\(source) pos=\(pos)")
                }
            }
        }
    }

    @MainActor func testDirectionDoubleClickCoversUnloadedWordAndStopsAtSeparator() throws {
        let view = reader()
        defer { view.closeDocument() }
        for unit in ["ab", "e\u{301}", "אב", "123"] {
            let word = String(repeating: unit, count: 24000)
            let doc = try parse("start " + word + " / " + word + " end")
            for source in [false, true] {
                view.show(doc, source: source, style: ReadingStyle(), anchor: nil)
                let expected = NSRange(location: 6, length: word.utf16.count)
                for i in [6, 780, 21100, NSMaxRange(expected) - 2] {
                    view.jump(to: i, flash: false)
                    let run = try XCTUnwrap(view.tiles[view.model.index(i)]?.texts.first)
                    XCTAssertEqual(run.word(at: i), expected)
                    XCTAssertLessThan(view.tiles.count, 64)
                }
            }
        }
    }

    @MainActor func testDirectionDoubleClickTrailingHalfOfGlyphAtDocumentEnd() throws {
        let view = reader()
        let panel = NSPanel(contentRect: view.frame, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.contentView = view.scrollView
        defer { view.closeDocument(); panel.contentView = nil }
        for source in [false, true] {
            for (sample, expected, rtl) in [("one two", "two", false), ("one e\u{301}", "e\u{301}", false),
                                            ("שלום עולם", "עולם", true)] {
                view.show(try parse(sample), source: source, style: ReadingStyle(), anchor: nil)
                let run = try XCTUnwrap(view.tiles[0]?.texts.first)
                let rect = run.rect(at: sample.utf16.count - 1)
                XCTAssertGreaterThan(rect.width, 0)
                let point = NSPoint(x: rtl ? rect.minX + 0.2 : rect.maxX - 0.2, y: rect.midY)
                func event(_ type: NSEvent.EventType) throws -> NSEvent {
                    try XCTUnwrap(NSEvent.mouseEvent(with: type, location: run.convert(point, to: nil),
                        modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                        windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 2, pressure: 1))
                }
                NSApp.postEvent(try event(.leftMouseUp), atStart: true)
                run.mouseDown(with: try event(.leftMouseDown))
                XCTAssertTrue(view.selectedText.utf8.elementsEqual(expected.utf8), "\(sample) -> \(view.selectedText)")
                XCTAssertFalse(panel.isVisible || panel.isKeyWindow || panel.isMainWindow)
            }
        }
    }
}
