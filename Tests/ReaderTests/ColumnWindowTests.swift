import AppKit
import XCTest

@testable import ReaderCore
@testable import ReaderRendering

extension RenderingTests {
    private func wideSample(_ count: Int = 80) throws -> Snapshot {
        func row(_ cells: [String]) -> String { "|" + cells.joined(separator: "|") + "|\n" }
        let head = row((0..<count).map { "col\($0)" })
        let rules = row((0..<count).map { ["---", ":---:", "---:"][$0 % 3] })
        var s = head + rules
        for i in 0..<58 {
            s += row(
                (0..<count).map { j in
                    if i == 0, j == count - 1 { return "**last**" }
                    if i == 1, j == count - 1 { return "你好" }
                    if i == 2, j % 5 == 0 { return "" }
                    return "R\(i)c\(j)"
                })
        }
        return try parse(s)
    }

    @MainActor func testAXCrossColumnWindowsWithEmptyCellsAndHeaders() throws {
        let doc = try wideSample()
        let v = reader()
        let window = NSWindow(contentRect: v.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = v.scrollView
        defer {
            v.closeDocument()
            window.contentView = nil
        }
        var style = ReadingStyle()
        style.chinese = false
        v.show(doc, source: false, style: style, anchor: nil)
        guard case .table(let grid) = doc.blocks[0].kind else { return XCTFail() }
        let ax = v.page.documentElement
        ax.setAccessibilityFocused(true)
        XCTAssertTrue(ax.isAccessibilityFocused())
        ax.setAccessibilitySelectedTextRange(grid.rows[4][0])
        func action(_ name: String) throws -> NSAccessibilityCustomAction {
            try XCTUnwrap(ax.accessibilityCustomActions()?.first { $0.name == name })
        }
        let first = try action("Next column")
        for i in 1..<80 {
            XCTAssertEqual(try action("Next column").handler?(), true)
            XCTAssertEqual(v.selectedText, "R3c\(i)")
            XCTAssertEqual(ax.accessibilityHelp(), "Row 5, column \(i+1) · col\(i)")
            XCTAssertFalse(ax.accessibilityFrame(for: v.selection).isEmpty)
        }
        XCTAssertEqual(first.handler?(), false)
        XCTAssertFalse(ax.accessibilityCustomActions()!.contains { $0.name == "Next column" })
        XCTAssertEqual(try action("Previous row").handler?(), true)
        for _ in 0..<4 { XCTAssertEqual(try action("Previous column").handler?(), true) }
        XCTAssertEqual(v.selection, grid.rows[3][75])
        XCTAssertEqual(v.selection.length, 0)
        XCTAssertEqual(ax.accessibilityHelp(), "Row 4, column 76 · col75 · Empty")
        XCTAssertGreaterThan(ax.accessibilityFrame(for: v.selection).width, 20)
        XCTAssertEqual(try action("Next row").handler?(), true)
        XCTAssertEqual(v.selectedText, "R3c75")
        var copied: String?
        v.onCopy = { copied = $0 }
        XCTAssertEqual(try action("Copy row").handler?(), true)
        XCTAssertEqual(copied, doc.body.substring(with: try XCTUnwrap(grid.rows.bounds(of: 4))))
        XCTAssertEqual(try action("Copy Markdown table").handler?(), true)
        XCTAssertEqual(copied, grid.markdown)
        XCTAssertFalse(ax.isAccessibilitySelectorAllowed(NSSelectorFromString("setAccessibilityValue:")))
        XCTAssertFalse(ax.isAccessibilitySelectorAllowed(NSSelectorFromString("setAccessibilitySelectedText:")))
    }

    @MainActor func testColumnWindowSweepsPreserveGlyphsAndCellIdentity() throws {
        let doc = try wideSample()
        guard case .table(let grid) = doc.blocks[0].kind else { return XCTFail() }
        let v = reader()
        var style = ReadingStyle()
        v.show(doc, source: false, style: style, anchor: nil)
        // Plain ASCII with offscreen emphasis now shares a windowed row.
        // Confirm the last cell still arrives with its exact text and font.
        let formatted = try XCTUnwrap(v.tiles[1])
        let run = try XCTUnwrap(formatted.texts.first)
        XCTAssertEqual(formatted.texts.count, 1)
        XCTAssertFalse(formatted.renderedColumns.contains(79))
        let last = grid.rows[1][79]
        formatted.reveal(last.location, flash: false)
        XCTAssertTrue(formatted.renderedColumns.contains(79))
        XCTAssertEqual(run.cellRange(at: last.location), last)
        let offset = last.location - run.range.location
        guard (0..<run.original.length).contains(offset) else { return XCTFail("missing formatted cell") }
        let font = try XCTUnwrap(run.original.attribute(.font, at: offset, effectiveRange: nil) as? NSFont)
        XCTAssertTrue(font.fontDescriptor.symbolicTraits.contains(.bold))
        XCTAssertEqual(
            (run.string as NSString).substring(with: NSRange(location: offset, length: last.length)), "last")
        XCTAssertTrue(run.visibleRect.intersects(run.rect(at: last.location)))
        let mixed = try XCTUnwrap(v.tiles[2])
        XCTAssertTrue(mixed.renderedColumns.isEmpty || mixed.renderedColumns.count == 80)
        for size in [16, 24, 12] {
            style.size = CGFloat(size)
            v.show(doc, source: false, style: style, anchor: nil, restore: true)
            let tile = try XCTUnwrap(v.tiles[4])
            let slide = try XCTUnwrap(tile.slide)
            let t = try XCTUnwrap(tile.texts.first)
            XCTAssertLessThan(t.range.length, tile.piece.range.length)
            let widths = Tile.columnWidths(grid, size: style.size, width: v.model.width)
            let cells = grid.rows[4]
            let height = t.frame.height
            let lefts = widths.dropLast().reduce(into: [CGFloat(0)]) { $0.append($0.last! + $1) }
            let font = NSFont.systemFont(ofSize: style.size * 0.91)
            for i in Array(cells.indices) + Array(cells.indices.reversed()) + [39, 79, 1, 0] {
                slide.reveal(lefts[i] + widths[i] / 2)
                XCTAssertTrue(tile.renderedColumns.contains(i))
                XCTAssertEqual(t.frame.height, height)
                let cell = cells[i]
                let text = doc.body.substring(with: cell) as NSString
                let width = text.size(withAttributes: [.font: font]).width
                let expected = lefts[i] + (widths[i] - 24 - width) * [0, 0.5, 1][i % 3]
                let glyph = t.rect(at: cell.location)
                XCTAssertEqual(glyph.minX, expected, accuracy: 1.5, "\(i)")
                XCTAssertEqual(glyph.minY, 0, accuracy: 2)
                let screen = t.convert(glyph, to: v.page)
                XCTAssertTrue(v.viewport.intersects(screen))
                let (offset, run) = v.hit(NSPoint(x: screen.midX, y: screen.midY))
                XCTAssertEqual(run?.cellRange(at: offset), cell)
            }
            var copy = ""
            v.onCopy = { copy = $0 }
            t.copyRow()
            XCTAssertEqual(copy, doc.body.substring(with: tile.piece.range))
            XCTAssertTrue(t.accessibilityLabel()?.contains("R3c79") == true)
            XCTAssertTrue(v.usesTextKit2)
        }
    }

    @MainActor func testHistoryKeepsTableLayoutAndRevealsDistantResultColumns() throws {
        let doc = try wideSample(96)
        let v = reader()
        defer { v.closeDocument() }
        v.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        let hits = Search.matches(in: doc.body, query: "R52c")
        let indices = [0, 47, 95]
        let anchors = try indices.map { i in
            v.search(hits, index: i, jump: true)
            return try XCTUnwrap(v.visibleAnchor)
        }
        let row = try XCTUnwrap(v.tiles[v.model.index(hits[0].location)])
        let band = try XCTUnwrap(row.slide)
        for slot in [0, 2, 1, 0, 1, 2] {
            let p = v.restoreHistory(anchors[slot], folds: [])
            let index = try XCTUnwrap(hits.nearest(to: p))
            XCTAssertEqual(index, indices[slot])
            v.search(hits, index: index, jump: false)
            XCTAssertTrue(row === v.tiles[v.model.index(p)])
            XCTAssertTrue(band === row.slide)
            let run = try XCTUnwrap(row.texts.first { NSLocationInRange(p, $0.range) })
            XCTAssertTrue(run.visibleRect.intersects(run.rect(at: p)))
        }
    }

    @MainActor func testFindJumpsAcrossWindowsAndReflow() throws {
        let doc = try wideSample(96)
        let v = reader()
        var style = ReadingStyle()
        v.show(doc, source: false, style: style, anchor: nil)
        let hits = Search.matches(in: doc.body, query: "R52c")
        XCTAssertEqual(hits.count, 96)
        for i in [95, 0, 42, 12, 45, 94, 1] {
            v.search(hits, index: i, jump: true)
            let pos = hits[i].location
            let tile = try XCTUnwrap(v.tiles[v.model.index(pos)])
            let text = try XCTUnwrap(tile.texts.first)
            XCTAssertTrue(NSLocationInRange(pos, text.range))
            XCTAssertTrue(text.visibleRect.intersects(text.rect(at: pos)))
            XCTAssertEqual(text.cellRange(at: pos), doc.body.range(of: "R52c\(i)"))
            let cell = try XCTUnwrap(text.cellRange(at: pos))
            v.cell = cell
            v.selectAll(false)
            XCTAssertEqual(v.selectedText, doc.body.substring(with: cell))
            v.base = 0
            v.focus = 0
            v.cell = nil
            v.changedSelection()
            v.setFrameSize(NSSize(width: i % 2 == 0 ? 520 : 950, height: 700))
            style.size = i % 2 == 0 ? 16 : 24
            v.show(doc, source: false, style: style, anchor: v.visibleAnchor)
            let new = try XCTUnwrap(v.tiles[v.model.index(pos)]?.texts.first)
            XCTAssertTrue(NSLocationInRange(pos, new.range))
            XCTAssertTrue(new.visibleRect.intersects(new.rect(at: pos)))
        }
        v.selectAll(true)
        XCTAssertEqual(v.selectedText, doc.copy())
        v.closeDocument()
        XCTAssertTrue(v.page.subviews.isEmpty)
    }
}
