import AppKit
import ReaderCore
import XCTest

@testable import ReaderRendering

extension RenderingTests {
    @MainActor func testNarrowDataRowRebindsAcrossTablesIncludingLastRow() throws {
        let doc = try parse(
            """
            | A | B |
            | --- | --- |
            | one | two |
            | three | four |

            text

            | X | Y | Z |
            | ---: | :---: | --- |
            | 六 | 中间 | ✨ |
            | 七 | 八 | 末尾 |

            | V | W | X | Y | Z | Q | R | S | U | T |
            |---|---|---|---|---|---|---|---|---|---|
            | a | b | c | d | e | f | g | h | i | j |
            """)
        let view = reader()
        view.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        defer { view.closeDocument() }
        let indices = view.model.pieces.indices.filter { view.model.pieces[$0].row > 0 }
        guard indices.count == 5 else { return XCTFail("Missing table rows") }
        let tile = Tile(view, try XCTUnwrap(indices.first))
        defer { tile.detach() }
        let run = try XCTUnwrap(tile.texts.first)
        var copied = ""
        view.onCopy = { copied = $0 }
        for next in [indices[3], indices[2], indices[1], indices[0]] {
            let target = view.model.pieces[next]
            let cell = doc.body.range(of: "\t", options: [], range: target.range)
            guard cell.location != NSNotFound else { return XCTFail("Missing cell delimiter") }
            view.base = cell.location + 1
            view.focus = NSMaxRange(target.range)
            XCTAssertTrue(tile.reuseRow(at: next))
            let fresh = Tile(view, next)
            defer { fresh.detach() }
            let reference = try XCTUnwrap(fresh.texts.first)
            XCTAssertIdentical(run, tile.texts.first)
            XCTAssertEqual(run.block, target.block)
            XCTAssertEqual(run.range, reference.range)
            XCTAssertEqual(run.columns, reference.columns)
            XCTAssertEqual(run.string, reference.string)
            XCTAssertEqual(run.accessibilityLabel(), reference.accessibilityLabel())
            XCTAssertEqual(run.frame, reference.frame)
            XCTAssertEqual(tile.frame, fresh.frame)
            for r in run.columns {
                XCTAssertEqual(run.rect(at: r.location).minX, reference.rect(at: r.location).minX, accuracy: 1)
                XCTAssertEqual(run.cellRange(at: r.location), r)
            }
            run.copyRow()
            XCTAssertEqual(copied, doc.copy(target.range))
        }
        XCTAssertFalse(tile.reuseRow(at: try XCTUnwrap(indices.last)), "A wide row needs its own scroller")
    }
}

extension RenderingTests {
    @MainActor func testSmallStepsReuseAtBothEdgesAndPurgeOnPressure() throws {
        let view = reader()
        let doc = try fixture("C06")
        let old = RunView.poolSuspended
        defer {
            view.closeDocument()
            RunView.poolSuspended = old
        }
        RunView.poolSuspended = false
        view.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        var reused = 0
        var retained = 0
        for direction in [1, -1] {
            for _ in 0..<180 {
                let previous = view.tiles
                view.move(view.viewport.minY + CGFloat(direction * 10))
                let first = view.model.at(view.viewport.minY - 96)
                let last = view.model.at(view.viewport.maxY + 96)
                for (i, tile) in view.tiles {
                    if i < first || i > last {
                        retained += 1
                        XCTAssertTrue((first - 2...last + 2).contains(i))
                        XCTAssertTrue(tile.reusableRow)
                        XCTAssertEqual(tile.texts.count, 1)
                    }
                    XCTAssertEqual(tile.index, i)
                    if previous[i] !== tile, previous.values.contains(where: { $0 === tile }) { reused += 1 }
                }
                let top = view.model.at(view.viewport.minY)
                let bottom = view.model.at(view.viewport.maxY - 1)
                XCTAssertTrue((top...bottom).allSatisfy { view.tiles[$0] != nil })
            }
        }
        XCTAssertGreaterThan(retained, 0)
        XCTAssertGreaterThan(reused, 50)
        RunView.poolSuspended = true
        view.scrolled()
        let first = view.model.at(view.viewport.minY - 96)
        let last = view.model.at(view.viewport.maxY + 96)
        XCTAssertTrue(view.tiles.keys.allSatisfy { (first...last).contains($0) })
        view.selectAll(true)
        XCTAssertEqual(view.selectedText, doc.copy())
        view.closeDocument()
        XCTAssertTrue(view.page.subviews.isEmpty)
    }
}
