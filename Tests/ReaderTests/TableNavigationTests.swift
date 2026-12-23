import AppKit
import ReaderCore
import XCTest

@testable import ReaderRendering

extension RenderingTests {
    @MainActor private func tableKey(_ view: ReadingView, _ code: UInt16) throws {
        let event = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: code == 53 ? [] : [.command, .option],
            timestamp: 0, windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "",
            isARepeat: false, keyCode: code))
        XCTAssertTrue(view.handle(event))
    }

    @MainActor func testEscapeClearsOneSelectionAndLeavesAnIdleReaderAlone() throws {
        let doc = try parse("| A | B |\n|---|---|\n| x | |")
        guard case .table(let grid) = doc.blocks.first?.kind else { return XCTFail() }
        let view = reader()
        defer { view.closeDocument() }
        view.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        var releases = 0
        view.onBusy = { if !$0 { releases += 1 } }
        XCTAssertFalse(view.cancelSelection())
        view.cell = grid.rows[1][1]
        XCTAssertEqual(view.selection.length, 0)
        XCTAssertTrue(view.cancelSelection())
        XCTAssertNil(view.cell)
        XCTAssertFalse(view.cancelSelection())
        XCTAssertEqual(releases, 1)
        view.selectAll(true)
        XCTAssertTrue(view.cancelSelection())
        XCTAssertEqual(view.selection.length, 0)
        XCTAssertFalse(view.cancelSelection())
        XCTAssertEqual(releases, 2)
    }

    @MainActor func testTableMenuUsesFocusedReaderAndEscapeReturnsDocumentScope() throws {
        let doc = try parse("before\n\n| A | B | C |\n|---|---|---|\n| 猫 | | 👩🏽‍💻 |\n| a | b | c |\n\nafter")
        let v = reader()
        let window = NSPanel(contentRect: v.frame, styleMask: [.nonactivatingPanel, .borderless],
                             backing: .buffered, defer: false)
        let root = NSView(frame: v.frame)
        let field = NSSearchField(frame: NSRect(x: 0, y: 0, width: 130, height: 28))
        window.contentView = root
        root.addSubview(v.scrollView)
        root.addSubview(field)
        defer { v.closeDocument(); window.contentView = nil }
        guard case .table(let grid) = doc.blocks[1].kind else { return XCTFail() }
        v.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        v.takeFocus()
        let menu = ReadingView.tableMenu(chinese: true)
        func item(_ command: TableCommand) throws -> NSMenuItem {
            try XCTUnwrap(menu.item(withTag: command.rawValue))
        }
        func send(_ command: TableCommand) throws {
            let action = try item(command)
            XCTAssertTrue(v.page.validateMenuItem(action))
            XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(action.action), to: v.page, from: action))
        }
        XCTAssertFalse(v.page.validateMenuItem(try item(.copyRow)))
        XCTAssertEqual(try item(.select).keyEquivalent, "k")
        XCTAssertEqual(try item(.select).keyEquivalentModifierMask, [.command, .option])
        try send(.select)
        XCTAssertEqual(v.selectedText, "A")
        XCTAssertFalse(v.page.validateMenuItem(try item(.up)))
        try send(.down)
        XCTAssertEqual(v.selectedText, "猫")
        var copied = ""
        v.onCopy = { copied = $0 }
        try send(.copyCell)
        XCTAssertEqual(copied, "猫")
        try send(.right)
        XCTAssertEqual(v.cell, grid.rows[1][1])
        XCTAssertEqual(v.selection.length, 0)
        XCTAssertFalse(v.page.validateMenuItem(try item(.copyCell)))
        let ring = try XCTUnwrap(v.cellOutline)
        XCTAssertTrue(ring.window === window)
        XCTAssertNil(ring.hitTest(.zero))
        XCTAssertTrue(v.page.documentElement.accessibilityHelp()?.contains("空白") == true)
        try send(.copyRow)
        XCTAssertEqual(copied, "猫\t\t👩🏽‍💻")
        try send(.right)
        XCTAssertEqual(v.selectedText, "👩🏽‍💻")
        try tableKey(v, 124)
        XCTAssertEqual(v.selectedText, "👩🏽‍💻")
        try send(.spreadsheet)
        XCTAssertEqual(copied, doc.copy(doc.blocks[1].range))
        try send(.markdown)
        XCTAssertEqual(copied, grid.markdown)
        XCTAssertTrue(window.makeFirstResponder(field))
        XCTAssertFalse(v.page.validateMenuItem(try item(.left)))
        v.page.performTableCommand(try item(.left))
        XCTAssertEqual(v.selectedText, "👩🏽‍💻")
        v.takeFocus()
        try tableKey(v, 53)
        XCTAssertNil(v.cell)
        XCTAssertNil(ring.superview)
        XCTAssertFalse(v.page.validateMenuItem(try item(.copyCell)))
        v.page.selectAll(nil)
        XCTAssertEqual(v.selectedText, doc.copy())
        v.show(doc, source: true, style: ReadingStyle(), anchor: nil)
        XCTAssertFalse(v.page.validateMenuItem(try item(.select)))
        XCTAssertFalse(window.isVisible)
    }

    @MainActor func testTableKeyboardMovesAcrossVirtualRowsAndColumnsWithoutLosingCell() throws {
        let columns = 80
        func row(_ values: [String]) -> String { "|" + values.joined(separator: "|") + "|\n" }
        let text = row((0..<columns).map { "H\($0)" }) + row(Array(repeating: "---", count: columns))
            + (1...100).map { i in row((0..<columns).map { "r\(i)c\($0)" }) }.joined()
        let doc = try parse(text)
        guard case .table(let table) = doc.blocks[0].kind else { return XCTFail() }
        let v = reader()
        defer { v.closeDocument() }
        v.setFrameSize(NSSize(width: 620, height: 340))
        var style = ReadingStyle()
        style.chinese = false
        v.show(doc, source: false, style: style, anchor: nil)
        v.jump(to: table.rows[10][40].location, flash: false)
        v.performTableCommand(.select)
        XCTAssertEqual(v.selectedText, "r10c40")
        func check(_ i: Int, _ column: Int) throws {
            XCTAssertEqual(v.selectedText, "r\(i)c\(column)")
            let outline = try XCTUnwrap(v.cellOutline)
            let rect = outline.convert(outline.bounds, to: v.page)
            XCTAssertTrue(v.viewport.contains(rect), "\(i) \(column) \(rect) \(v.viewport)")
            let band = try XCTUnwrap(v.tiles[v.model.index(try XCTUnwrap(v.cell).location)]?.slide)
            XCTAssertLessThanOrEqual(rect.maxY, band.convert(band.bounds, to: v.page).maxY)
            XCTAssertEqual(v.page.documentElement.accessibilityHelp(), "Row \(i+1), column \(column+1) · H\(column)")
        }
        for c in 41...79 {
            try tableKey(v, 124)
            try check(10, c)
        }
        for i in 11...100 {
            try tableKey(v, 125)
            try check(i, 79)
        }
        XCTAssertFalse(v.canPerformTableCommand(.down))
        XCTAssertFalse(v.canPerformTableCommand(.right))
        style.dark = true
        style.size = 20
        v.show(doc, source: false, style: style, anchor: nil)
        try check(100, 79)
        for i in (1...99).reversed() {
            try tableKey(v, 126)
            try check(i, 79)
        }
        for c in (0...78).reversed() {
            try tableKey(v, 123)
            try check(1, c)
        }
        try tableKey(v, 126)
        XCTAssertEqual(v.selectedText, "H0")
        XCTAssertEqual(v.horizontal[0] ?? 0, 0, accuracy: 1)
        let outline = try XCTUnwrap(v.cellOutline)
        XCTAssertTrue(v.viewport.contains(outline.convert(outline.bounds, to: v.page)))
        XCTAssertFalse(v.canPerformTableCommand(.left))
        v.bottom()
        XCTAssertNil(outline.superview)
        v.move(0)
        XCTAssertNotNil(v.cellOutline)
    }

    @MainActor func testCellLookupAndCommandsAcrossSplitRowsAndPendingUpdate() throws {
        let huge = String(repeating: "e\u{301}文字", count: 35000)
        let doc = try parse("A | B | C\n---|---|---\nleft | \(huge) | right\nend |  |  |")
        guard case .table(let grid) = doc.blocks[0].kind else { return XCTFail() }
        for row in grid.rows.indices {
            for (column, cell) in grid.rows[row].enumerated() {
                XCTAssertEqual(grid.rows.cell(row: row, column: column), cell)
                XCTAssertEqual(grid.rows.column(row: row, at: cell.location), column)
                if cell.length > 0 {
                    XCTAssertEqual(grid.rows.column(row: row, at: NSMaxRange(cell) - 1), column)
                    XCTAssertNil(grid.rows.column(row: row, at: NSMaxRange(cell)))
                }
            }
        }
        XCTAssertNil(grid.rows.cell(row: -1, column: 2))
        XCTAssertNil(grid.rows.cell(row: 0, column: 3))
        let v = reader()
        defer { v.closeDocument() }
        v.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        v.performTableCommand(.select)
        v.performTableCommand(.down)
        v.performTableCommand(.right)
        XCTAssertEqual(v.selection, grid.rows[1][1])
        var deferred: ReadingView.PrepareBytes?
        v.onLargeByteCopy = { deferred = $0 }
        v.performTableCommand(.copyRow)
        let job = try XCTUnwrap(deferred)
        v.performTableCommand(.right)
        XCTAssertEqual(v.selectedText, "right")
        let other = try parse("next")
        v.onBusy = { [weak v] busy in
            if !busy { v?.show(other, source: false, style: ReadingStyle(), anchor: nil) }
        }
        v.performTableCommand(.down)
        XCTAssertEqual(v.doc.revision, other.revision)
        XCTAssertNil(v.cellOutline)
        XCTAssertNil(v.cell)
        XCTAssertFalse(v.canPerformTableCommand(.select))
        XCTAssertEqual(try XCTUnwrap(job({ false })), Data("left\t\(huge)\tright".utf8))
    }
}
