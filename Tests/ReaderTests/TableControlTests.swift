import AppKit
import XCTest

@testable import ReaderCore
@testable import ReaderRendering

extension RenderingTests {
    private func actionTable(_ long: Bool = false) throws -> Snapshot {
        func line(_ raw: String) -> String { "|" + raw + String(repeating: "|column", count: 13) + "|\n" }
        let head = line("first") + "|" + String(repeating: "---|", count: 14) + "\n"
        let rows = String(repeating: line("row"), count: 28)
        return try parse(head + rows + (long ? line(String(repeating: "abc", count: 1000)) : "") + rows)
    }

    @MainActor func testOneFormatMenuDispatchesSpreadsheetAndMarkdown() throws {
        let doc = try actionTable()
        guard case .table(let grid) = doc.blocks[0].kind else { return XCTFail() }
        let v = reader()
        defer { v.closeDocument() }
        var output = ""
        v.onCopy = { output = $0 }
        for width in [420, 960] {
            v.setFrameSize(NSSize(width: width, height: 600))
            var style = ReadingStyle()
            style.chinese = width == 960
            v.show(doc, source: false, style: style, anchor: nil, restore: true)
            let tile = try XCTUnwrap(v.tiles[0])
            let title = try XCTUnwrap(tile.subviews.compactMap { $0 as? ReadingLabel }.first)
            let description = title.toolTip ?? title.text
            XCTAssertTrue(description.contains(style.chinese ? "57 行" : "57 rows"), description)
            XCTAssertTrue(description.contains(style.chinese ? "含表头" : "including header"), description)
            let actions = tile.subviews.compactMap { $0 as? ReadingAction }
            let menus = actions.compactMap { $0 as? TableFormatPicker }
            XCTAssertEqual(menus.count, 1)
            XCTAssertEqual(actions.filter { !$0.title.isEmpty }.count, 1)
            let picker = try XCTUnwrap(menus.first)
            XCTAssertEqual(picker.title, style.chinese ? "复制表格" : "Copy table")
            XCTAssertEqual(picker.accessibilityRole(), .menuButton)
            XCTAssertNotNil(picker.toolTip)
            XCTAssertTrue(tile.bounds.contains(picker.frame))
            for other in actions where other !== picker { XCTAssertFalse(other.frame.intersects(picker.frame)) }
            let menu = try XCTUnwrap(picker.menu)
            XCTAssertEqual(menu.items.count, 2)
            for i in [1, 2] {
                let item = menu.items[i - 1]
                XCTAssertTrue(item.title.contains(i == 1 ? "TSV" : "Markdown"))
                XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(item.action), to: item.target, from: item))
                XCTAssertEqual(output, i == 1 ? doc.copy(doc.blocks[0].range) : grid.markdown)
                XCTAssertEqual(v.copyKind, i == 1 ? .spreadsheet : .markdownTable)
            }
        }
    }

    @MainActor func testSingleScrollbarWithVeryLongCellElsewhereInTable() throws {
        let doc = try actionTable(true)
        let v = reader()
        defer { v.closeDocument() }
        v.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        let header = try XCTUnwrap(v.tiles[0]?.slide)
        let body = try XCTUnwrap(v.tiles[1]?.slide)
        XCTAssertTrue(header.tableBody === body)
        XCTAssertFalse(header.hasHorizontalScroller)
        XCTAssertTrue(body.hasHorizontalScroller)
        header.pageAcross(forward: true)
        let x = body.bounds.minX
        XCTAssertGreaterThan(x, 0)
        guard case .table(let grid) = doc.blocks[0].kind else { return XCTFail() }
        XCTAssertGreaterThan(grid.widths.max() ?? 0, 2048)
        for row in [1, 16, 28, 30, 50, 2, 0] {
            v.jump(to: grid.rows[row][10].location, flash: false)
            let slides = v.tiles.values.compactMap(\.slide)
            let scrollers = Set(slides.filter(\.hasHorizontalScroller).map(ObjectIdentifier.init))
            XCTAssertEqual(scrollers.count, 1)
            for slide in slides {
                XCTAssertEqual(slide.bounds.minX, v.horizontal[0] ?? 0, accuracy: 1)
            }
        }
    }
}
