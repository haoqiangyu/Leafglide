import AppKit
import ReaderCore
import XCTest

@testable import ReaderRendering

extension RenderingTests {
    @MainActor func testMixedBlocksReuseWithoutStaleStylesOrActions() throws {
        let body = (0..<90).map { n in
            """
            ## \(n) · Heading

            [visit \(n)](guide-\(n).md) **strong** `code`.

            - 序号 \(n) · 👋🏽
            - \(String(repeating: "long mixed 文字 ", count: n % 12 + 1))

            Ordinary line \(n)

            """
        }.joined(separator: "\n")
        let doc = try parse(body)
        let v = reader()
        v.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        let hits = Search.matches(in: doc.body, query: "visit")
        v.search(hits, index: 0, jump: false)
        var reused = false
        var target = ""
        v.onLink = { target = $0 }
        for delta in [610, 510, 1024, -840, 15000, -7300, -9500, 730, 981] {
            let previous = v.tiles
            v.move(v.viewport.minY + CGFloat(delta))
            for (i, tile) in v.tiles {
                if previous.contains(where: { $0.key != i && $0.value === tile }) { reused = true }
                let run = try XCTUnwrap(tile.texts.first)
                XCTAssertEqual(tile.index, i)
                XCTAssertEqual(tile.piece.block, v.model.pieces[i].block)
                XCTAssertEqual(run.block, tile.piece.block)
                XCTAssertEqual(run.string, doc.body.substring(with: run.range))
                let fresh = Tile(v, i)
                let reference = try XCTUnwrap(fresh.texts.first)
                XCTAssertEqual(tile.frame.height, fresh.frame.height, accuracy: 1)
                XCTAssertEqual(run.frame, reference.frame)
                XCTAssertEqual(run.accessibilityLabel(), reference.accessibilityLabel())
                XCTAssertEqual(
                    run.accessibilityCustomActions()?.map(\.name),
                    reference.accessibilityCustomActions()?.map(\.name))
                XCTAssertEqual(run.textStorage?.string, reference.textStorage?.string)
                if run.range.length > 0 {
                    for attr in [NSAttributedString.Key.backgroundColor, .font, .toolTip, .underlineStyle] {
                        let a = run.textStorage?.attribute(attr, at: 0, effectiveRange: nil) as? NSObject
                        let b = reference.textStorage?.attribute(attr, at: 0, effectiveRange: nil) as? NSObject
                        XCTAssertEqual(a, b)
                    }
                }
                for span in run.spans {
                    if case .link(let url) = span.style {
                        target = ""
                        run.activate(span.range.location)
                        XCTAssertEqual(target, url)
                    }
                }
                fresh.detach()
            }
        }
        XCTAssertTrue(reused)
        v.selectAll(true)
        XCTAssertEqual(v.selectedText, doc.copy())
        v.closeDocument()
        XCTAssertTrue(v.page.subviews.isEmpty)
    }

    @MainActor func testReusedRowsKeepCellsAndHighlightCoordinates() throws {
        let doc = try fixture("C06")
        guard case .table(let grid) = doc.blocks[0].kind else { return XCTFail("Missing grid") }
        let v = reader()
        v.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        let hits = Search.matches(in: doc.body, query: "0")
        v.search(hits, index: 0, jump: false)
        var reused = false
        var copy = ""
        v.onCopy = { copy = $0 }
        for delta in [441, 115, 1520, -1800, 72000, -65100, 224, -88] {
            let old = v.tiles
            v.move(v.viewport.minY + CGFloat(delta))
            for (i, tile) in v.tiles where tile.reusableRow {
                if old.contains(where: { $0.key != i && $0.value === tile }) { reused = true }
                let run = try XCTUnwrap(tile.texts.first)
                XCTAssertEqual(tile.index, i)
                XCTAssertEqual(tile.piece.row, v.model.pieces[i].row)
                let row = tile.piece.row
                XCTAssertEqual(run.columns, grid.rows[row])
                let text = doc.body.substring(with: tile.piece.range)
                XCTAssertTrue(run.accessibilityLabel()?.contains(text) == true)
                run.copyRow()
                XCTAssertEqual(copy, text)
                for cell in grid.rows[row] {
                    XCTAssertEqual(run.cellRange(at: cell.location), cell)
                }
                let storage = try XCTUnwrap(run.textStorage)
                XCTAssertEqual(storage.string, text)
                for j in 0..<storage.length {
                    let marked = storage.attribute(.backgroundColor, at: j, effectiveRange: nil) != nil
                    XCTAssertEqual(marked, doc.body.character(at: run.range.location + j) == 48)
                }
            }
        }
        XCTAssertTrue(reused)
        v.closeDocument()
        XCTAssertTrue(v.page.subviews.isEmpty)
    }

    @MainActor func testReusedWideRowsAcrossMixedScriptsAndHorizontalOffsets() throws {
        func row(_ cells: [String]) -> String { "|" + cells.joined(separator: "|") + "|\n" }
        let columns = 45
        var raw =
            row((0..<columns).map { "C\($0)" })
            + row((0..<columns).map { ["---", ":---:", "---:"][$0 % 3] })
        for n in 0..<145 {
            var cells = (0..<columns).map { "v\(n)r\($0)" }
            if n.isMultiple(of: 3) { cells[30] = "中文\(n)" }
            if n.isMultiple(of: 7) { cells[44] = "**B\(n)**" }
            if n.isMultiple(of: 9) { cells[16] = "" }
            raw += row(cells)
        }
        let doc = try parse(raw)
        guard case .table(let grid) = doc.blocks[0].kind else { return XCTFail("Missing grid") }
        let v = reader()
        v.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        var seen = Set<Int>()
        var copied = ""
        v.onCopy = { copied = $0 }
        for index in [30, 8, 44, 2, 32, 10, 39, 0] {
            let slide = try XCTUnwrap(v.tiles.values.first { $0.bandWidth > 0 }?.slide)
            let columns = v.columns(for: 0, grid: grid)
            slide.reveal(columns.origins[index] + columns.widths[index] / 2)
            let old = v.tiles
            v.move(v.viewport.minY + (index.isMultiple(of: 4) ? -640 : 1030))
            for (key, tile) in v.tiles where tile.reusableRow {
                guard old.contains(where: { $0.key != key && $0.value === tile }) else { continue }
                let run = try XCTUnwrap(tile.texts.first)
                seen.insert(tile.renderedColumns.count == 45 ? 1 : 2)
                let cell = grid.rows[tile.piece.row][index]
                guard cell.length > 0 else { continue }
                XCTAssertTrue(NSLocationInRange(cell.location, run.range))
                XCTAssertEqual(run.cellRange(at: cell.location), cell)
                let fresh = Tile(v, key)
                let ref = try XCTUnwrap(fresh.texts.first)
                XCTAssertEqual(run.accessibilityLabel(), ref.accessibilityLabel())
                XCTAssertEqual(run.frame.height, ref.frame.height, accuracy: 1)
                let rect = run.rect(at: cell.location)
                XCTAssertEqual(rect.minX, ref.rect(at: cell.location).minX, accuracy: 1)
                run.copyRow()
                XCTAssertEqual(copied, doc.body.substring(with: tile.piece.range))
                fresh.detach()
            }
        }
        XCTAssertEqual(seen, [1, 2])
        v.closeDocument()
    }

    @MainActor func testTrackingOrAsynchronousContentCannotRebind() throws {
        let doc = try parse(
            """
            First paragraph

            ![Missing](not-present.png)

            `ordinary` [link](guide.md)

            > A quote

            ```swift
            let n = 0
            ```

            \(String(repeating: "More body\n\n", count: 140))
            """)
        let v = reader()
        v.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        let plain = try XCTUnwrap(v.tiles[0])
        XCTAssertTrue(plain.reusableText)
        for key in [1, 3, 4] {
            XCTAssertFalse(try XCTUnwrap(v.tiles[key]).reusableText)
            XCTAssertFalse(plain.reuseText(at: key))
        }
        v.interacting = true
        XCTAssertFalse(plain.reuseText(at: 2))
        let old = Array(v.tiles.values)
        v.move(v.viewport.minY + 1600)
        XCTAssertFalse(v.tiles.values.contains { tile in old.contains { $0 === tile } })
        v.interacting = false
        v.closeDocument()
    }
}
