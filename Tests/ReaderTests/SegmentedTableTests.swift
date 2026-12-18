import AppKit
import ReaderCore
import XCTest

@testable import ReaderRendering

extension RenderingTests {
    private func segmentedSample(_ cells: [String], rows: Int = 3) throws -> Snapshot {
        func line(_ values: [String]) -> String { "|" + values.joined(separator: "|") + "|\n" }
        let header = line(Array(repeating: "field", count: cells.count))
        let rules = line(cells.indices.map { ["---:", ":---:", "---"][$0 % 3] })
        return try parse(header + rules + String(repeating: line(cells), count: rows))
    }

    @MainActor func testSparseSegmentsKeepAlignmentAndActions() throws {
        var cells = (0..<80).map { "v\($0)" }
        cells[10] = String(repeating: "中文", count: 50)
        cells[11] = ""
        cells[15] = "**bold**"
        cells[20] = "$x^2$"
        cells[21] = "[link](guide.md)"
        cells[40] = String(repeating: "middle ", count: 16)
        cells[60] = String(repeating: "wider ", count: 20)
        cells[61] = "[more](other.md)"
        let doc = try segmentedSample(cells)
        guard case .table(let grid) = doc.blocks[0].kind else { return XCTFail() }
        let v = reader()
        var action = ""
        var copied = ""
        v.onLink = { action = $0 }
        v.onCopy = { copied = $0 }
        v.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        let tile = try XCTUnwrap(v.tiles[1])
        let band = try XCTUnwrap(tile.slide)
        let g = v.columns(for: 0, grid: grid)
        let native = RunView.acquire()
        defer { native.recycle() }
        for i in [0, 1, 10, 12, 15, 21, 61, 70, 79, 21, 0] {
            band.reveal(g.origins[i] + g.widths[i] / 2)
            XCTAssertLessThan(tile.texts.count, 8)
            let cell = grid.rows[1][i]
            let run = try XCTUnwrap(tile.texts.first { NSLocationInRange(cell.location, $0.range) })
            XCTAssertEqual(run.cellRange(at: cell.location), cell)
            native.configure(v, tile.piece, cell, g.widths[i] - 24, grid.align[i])
            let rect = run.convert(run.rect(at: cell.location), to: tile)
            XCTAssertEqual(
                rect.minX, g.origins[i] + 12 + native.rect(at: cell.location).minX, accuracy: 1.5, "column \(i)")
            let point = tile.convert(NSPoint(x: rect.midX, y: rect.midY), to: v.page)
            let hit = v.hit(point)
            XCTAssertTrue(hit.1 === run)
            XCTAssertEqual(hit.1?.cellRange(at: hit.0), cell)
            if i == 21 || i == 61 {
                run.activate(cell.location)
                XCTAssertEqual(action, i == 21 ? "guide.md" : "other.md")
            }
            run.copyRow()
            XCTAssertEqual(copied, doc.copy(try XCTUnwrap(grid.rows.bounds(of: 1))))
        }
    }

    @MainActor func testDenseSegmentsMatchIndependentLayoutAndReleaseCache() throws {
        let restore = normalRenderingCaches()
        defer { restore() }
        let words = ["段落和句读。", "e\u{301}cole 🌱 ", "باللغة العربية ", "a test — 12 ", "👩🏽‍💻方案"]
        var cells = (0..<48).map { String(repeating: words[$0 % words.count], count: 10) }
        cells[44] = String(repeating: "段落 🌱 和句读 ", count: 51)
        let doc = try segmentedSample(cells)
        guard case .table(let grid) = doc.blocks[0].kind else { return XCTFail() }
        let v = reader()
        let native = RunView.acquire()
        defer { native.recycle() }
        var style = ReadingStyle()
        for (size, spacing) in [(16, 1.6), (23, 1.7), (28, 1.4), (12, 1.5), (16, 1.6)] {
            style.size = CGFloat(size)
            style.spacing = spacing
            v.show(doc, source: false, style: style, anchor: nil)
            v.jump(to: grid.rows[1][0].location, y: 64, flash: false)
            let tile = try XCTUnwrap(v.tiles[1])
            let band = try XCTUnwrap(tile.slide)
            let g = v.columns(for: 0, grid: grid)
            var maximum: CGFloat = 28
            for i in cells.indices {
                native.configure(v, tile.piece, grid.rows[1][i], g.widths[i] - 24, grid.align[i])
                maximum = max(maximum, native.frame.height + 14)
            }
            XCTAssertEqual(tile.frame.height, maximum)
            for i in [0, 47, 44, 22, 0] {
                band.reveal(g.origins[i] + g.widths[i] / 2)
                XCTAssertLessThan(tile.texts.count, 10)
                let cell = grid.rows[1][i]
                let run = try XCTUnwrap(tile.texts.first { NSLocationInRange(cell.location, $0.range) })
                XCTAssertEqual(run.string, doc.copy(cell))
                XCTAssertLessThanOrEqual(run.frame.maxY, maximum - 7)
                XCTAssertEqual(tile.frame.height, maximum)
            }
        }
        XCTAssertFalse(v.measuredRows.isEmpty)
        let height = try XCTUnwrap(v.tiles[1]).frame.height
        let offset = v.horizontal
        try fillLayoutBudget()
        XCTAssertTrue(v.measuredRows.isEmpty)
        XCTAssertEqual(v.tiles[1]?.frame.height, height)
        XCTAssertEqual(v.horizontal, offset)
        for event: DispatchSource.MemoryPressureEvent in [.warning, .critical] {
            Resources.shared.applyPressure(event)
            XCTAssertTrue(v.measuredRows.isEmpty)
            XCTAssertEqual(v.tiles[1]?.frame.height, height)
            v.show(doc, source: false, style: style, anchor: nil)
            v.jump(to: grid.rows[1][0].location, y: 64, flash: false)
            XCTAssertEqual(v.tiles[1]?.frame.height, height)
            XCTAssertTrue(v.measuredRows.isEmpty)
            Resources.shared.applyPressure(.normal)
            v.show(doc, source: false, style: style, anchor: nil)
            v.jump(to: grid.rows[1][0].location, y: 64, flash: false)
            XCTAssertFalse(v.measuredRows.isEmpty)
        }
        v.show(try parse("new"), source: false, style: style, anchor: nil)
        XCTAssertTrue(v.measuredRows.isEmpty)
        v.show(doc, source: false, style: style, anchor: nil)
        XCTAssertFalse(v.measuredRows.isEmpty)
        v.closeDocument()
        XCTAssertTrue(v.measuredRows.isEmpty)
    }

    @MainActor func testDenseSegmentsRevealDeepLastCharacterAfterReuse() throws {
        var cells = Array(repeating: String(repeating: "说明", count: 40), count: 40)
        cells[39] = String(repeating: "末列细节。", count: 120)
        let doc = try segmentedSample(cells, rows: 32)
        guard case .table(let grid) = doc.blocks[0].kind else { return XCTFail() }
        let v = reader()
        v.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        for row in [17, 2, 31, 1] {
            let cell = grid.rows[row][39]
            let end = NSMaxRange(cell) - 1
            v.jump(to: end, y: 260, flash: false)
            let tile = try XCTUnwrap(
                v.tiles[row],
                "row \(row), tiles \(v.tiles.keys.sorted()), y \(v.viewport.minY), wanted \(v.model.top(row)), index \(v.model.index(end))"
            )
            let run = try XCTUnwrap(tile.texts.first { NSLocationInRange(end, $0.range) })
            let rect = run.rect(at: end)
            XCTAssertTrue(run.visibleRect.intersects(rect))
            XCTAssertTrue(v.viewport.intersects(run.convert(rect, to: v.page)))
            v.base = cell.location
            v.focus = end + 1
            tile.updateSelection()
            try XCTUnwrap(tile.slide).reveal(0)
            XCTAssertEqual(v.selectedText, doc.copy(cell))
        }
    }
}
