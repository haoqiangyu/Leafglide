import AppKit
import ReaderCore
import XCTest

@testable import ReaderRendering

final class OversizedUnitTests: XCTestCase {
    private func parse(_ text: String) throws -> Snapshot {
        try MarkdownAdapter.parse(Source(Data(text.utf8), url: URL(fileURLWithPath: "/tmp/units.md")))
    }

    @MainActor func testHeadingCanBeNavigatedWithoutLayingOutItsEntireText() throws {
        _ = NSApplication.shared
        XCTAssertLessThanOrEqual(MemoryLayout<Piece>.stride, 20)
        let title = String(repeating: "🎋中文 hello ", count: 18000) + "HEADINGTAIL"
        let doc = try parse("# " + title + "\n\nEnd")
        let heading = try XCTUnwrap(doc.headings.first)
        XCTAssertEqual(heading.title, title)
        XCTAssertLessThan(heading.id.utf8.count, 128)
        XCTAssertEqual(doc.targets[MarkdownAdapter.slug(title)], 0)
        let view = ReadingView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        view.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        let p = doc.body.range(of: "HEADINGTAIL").location
        XCTAssertNotEqual(p, NSNotFound)
        view.jump(to: p, flash: false)
        XCTAssertNotNil(view.tiles[view.model.index(p)])
        XCTAssertTrue(view.tiles.values.flatMap(\.texts).allSatisfy { $0.range.length < 300 })
        view.goToHeading(heading.block)
        XCTAssertNotNil(view.tiles[0])
        view.selectAll(true)
        XCTAssertEqual(view.selectedText, doc.copy())
    }

    @MainActor func testOversizedCellHitTestingSelectionAndReturnToOrdinaryRows() throws {
        _ = NSApplication.shared
        let text = String(repeating: "👩🏽‍💻 中 0 ", count: 12000) + "CELLTAIL"
        let table = "| A | B | C |\n|---|---|---|\n| one | \(text) | last |\n| 1 | 2 | 3 |"
        let doc = try parse(table)
        guard case .table(let grid) = doc.blocks[0].kind else { return XCTFail() }
        let view = ReadingView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        view.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        let p = doc.body.range(of: "CELLTAIL").location
        XCTAssertNotEqual(p, NSNotFound)
        view.jump(to: p, flash: false)
        let tile = try XCTUnwrap(view.tiles[view.model.index(p)])
        XCTAssertEqual(tile.piece.stackedColumn, 1)
        let run = try XCTUnwrap(tile.texts.first)
        XCTAssertLessThan(run.range.length, 600)
        view.cell = run.cellRange(at: p)
        XCTAssertEqual(view.cell, grid.rows[1][1])
        view.selectAll(false)
        XCTAssertEqual(view.selectedText, text)
        XCTAssertNil(view.model.pieces.last?.stackedColumn)
        XCTAssertEqual(grid.markdown, table)
        var value = ""
        view.onCopy = { value = $0 }
        run.copyCell()
        XCTAssertEqual(value, text)
        run.copyRow()
        XCTAssertEqual(value, "one\t" + text + "\tlast")
        view.selectAll(true)
        XCTAssertEqual(view.selectedText, doc.copy())
    }

    func testPathologicalCombiningSequencesAndOrdinaryClusters() throws {
        let accent = "\u{301}"
        let valid = "a" + String(repeating: accent, count: 48)
        XCTAssertEqual(try parse(valid).body as String, valid)
        for unit in [accent, "&#x301;"] {
            XCTAssertThrowsError(try parse("a" + String(repeating: unit, count: 8192))) {
                guard case Failure.complexity = $0 else { return XCTFail("\($0)") }
            }
        }
    }
}
