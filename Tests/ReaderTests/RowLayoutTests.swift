import AppKit
import ReaderCore
import XCTest

@testable import ReaderRendering

extension RenderingTests {
    @MainActor func testAlignedRowsWithSparseStyles() throws {
        let doc = try parse("""
            | id | name | value | final |
            | --- | :---: | ---: | --- |
            | 1 | 中文 | 138 | end |
            | **1** | 中文 | 138 | end |
            | 2 | | 138 | end |
            """)
        let view = reader()
        guard case .table(let grid) = doc.blocks[0].kind else { return XCTFail("missing table") }
        for size in [13, 16, 23] {
            var style = ReadingStyle()
            style.size = CGFloat(size)
            view.show(doc, source: false, style: style, anchor: nil)
            let plain = try XCTUnwrap(view.tiles[1])
            let styled = try XCTUnwrap(view.tiles[2])
            let blank = try XCTUnwrap(view.tiles[3])
            XCTAssertEqual(plain.texts.count, 1)
            XCTAssertEqual(styled.texts.count, 4)
            XCTAssertFalse(styled.texts[0].spans.isEmpty)
            func rect(_ tile: Tile, _ col: Int) throws -> NSRect {
                let cell = grid.rows[tile.piece.row][col]
                let text = try XCTUnwrap(tile.texts.first { NSLocationInRange(cell.location, $0.range) })
                let rect = text.rect(at: cell.location)
                XCTAssertGreaterThan(rect.width, 0)
                XCTAssertEqual(text.cellRange(at: cell.location), cell)
                return text.convert(rect, to: tile)
            }
            for col in 1...3 {
                let expected = try rect(styled, col).minX
                XCTAssertEqual(try rect(plain, col).minX, expected, accuracy: 1.5)
                if col != 1 { XCTAssertEqual(try rect(blank, col).minX, expected, accuracy: 1.5) }
            }
            XCTAssertTrue(view.usesTextKit2)
        }
    }
    @MainActor func testBufferedViewportAfterReversalsAndFarJumps() throws {
        let sample = """
            ## 章节
            字符 👩🏽‍💻 [文档](guide.md) **加粗**

            \(String(repeating: "长段落 mixed language ", count: 83))

            ```swift
            let value = 42
            ```

            """
        let doc = try parse(String(repeating: sample + "\n", count: 60))
        let v = reader()
        for source in [false, true] {
            v.show(doc, source: source, style: ReadingStyle(), anchor: nil)
            for dy in [92, -45, 340, 95, 113, -365, 5600, -5300, 20000, -510, -720, 150, -50] {
                v.move(v.viewport.minY + CGFloat(dy))
                let first = v.model.at(v.viewport.minY + 1)
                let last = v.model.at(v.viewport.maxY - 1)
                XCTAssertLessThanOrEqual(first, last)
                for i in first...last {
                    let tile = try XCTUnwrap(v.tiles[i])
                    XCTAssertEqual(tile.frame.minY, v.model.top(i), accuracy: 1)
                    XCTAssertEqual(tile.frame.maxY, v.model.top(i + 1), accuracy: 1)
                }
                XCTAssertLessThan(v.tiles.count, last - first + 40)
            }
            v.bottom()
            XCTAssertNotNil(v.tiles[v.model.pieces.count - 1])
            v.jump(to: 0, flash: false)
            XCTAssertNotNil(v.tiles[0])
            XCTAssertTrue(v.usesTextKit2)
        }
    }
}
