import AppKit
import ReaderCore
import XCTest

@testable import ReaderRendering

extension RenderingTests {
    @MainActor func testBandScrollKeepsPageGeometryAndCellHitTargets() throws {
        let doc = try fixture("C06")
        guard case .table(let grid) = doc.blocks[0].kind else { return XCTFail("missing grid") }
        let v = reader()
        v.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        let header = try XCTUnwrap(v.tiles[0]?.slide)
        let band = try XCTUnwrap(v.tiles[1]?.slide)
        XCTAssertFalse(header === band)
        header.scroll(to: NSPoint(x: 250, y: 0))
        XCTAssertEqual(band.bounds.minX, 250, accuracy: 1)
        band.scroll(to: NSPoint(x: 380, y: 0))
        XCTAssertEqual(header.bounds.minX, 380, accuracy: 1)

        for delta in [115, 21, 840, 140, 290, -35, -590, 58000, -245, 95000, -98000, -513] {
            v.move(v.viewport.minY + CGFloat(delta))
            let middle = v.model.at(v.viewport.midY)
            let tile = try XCTUnwrap(v.tiles[middle])
            let slide = try XCTUnwrap(tile.slide)
            let rows = v.tiles.values.filter { $0.piece.row != 0 }
            XCTAssertTrue(rows.allSatisfy { $0.slide === slide })
            XCTAssertLessThanOrEqual(slide.frame.height, v.viewport.height + 1)
            XCTAssertEqual(slide.bounds.minX, 380, accuracy: 1)
            let cell = grid.rows[tile.piece.row][6]
            let text = try XCTUnwrap(tile.texts.first { NSLocationInRange(cell.location, $0.range) })
            let rect = text.convert(text.rect(at: cell.location), to: v.page)
            XCTAssertTrue(v.viewport.intersects(rect))
            XCTAssertEqual(rect.minY, v.model.top(middle) + 7, accuracy: 2)
            let hit = v.hit(NSPoint(x: rect.midX, y: rect.midY))
            XCTAssertEqual(hit.1?.cellRange(at: hit.0), cell)
            v.cell = cell
            v.selectAll(false)
            XCTAssertEqual(v.selectedText, doc.body.substring(with: cell))
            v.base = 0
            v.focus = 0
            v.cell = nil
        }
        v.closeDocument()
        XCTAssertTrue(v.page.subviews.isEmpty)
    }

    @MainActor func testReflowFollowsVisibleSearchOnly() throws {
        let doc = try fixture("C06")
        let v = reader()
        let hits = Search.matches(in: doc.body, query: "GLIDE-END")
        var style = ReadingStyle()
        v.show(doc, source: false, style: style, anchor: nil)
        v.search(hits, index: 0, jump: true)
        let p = hits[0].location
        let index = v.model.index(p)
        let original = try XCTUnwrap(v.tiles[index])
        for width in [888, 732, 620, 584, 542, 450, 980] {
            v.setFrameSize(NSSize(width: width, height: 750))
            let text = try XCTUnwrap(v.tiles[index]?.texts.first)
            XCTAssertTrue(original === v.tiles[index])
            XCTAssertTrue(text.visibleRect.intersects(text.rect(at: p)))
        }
        for size in [20, 24, 15, 16] {
            style.size = CGFloat(size)
            v.show(doc, source: false, style: style, anchor: v.visibleAnchor)
            let text = try XCTUnwrap(v.tiles[index]?.texts.first)
            XCTAssertTrue(text.visibleRect.intersects(text.rect(at: p)))
        }
        let slide = try XCTUnwrap(v.tiles[index]?.slide)
        slide.scroll(to: NSPoint(x: 101, y: 0))
        v.setFrameSize(NSSize(width: 610, height: 750))
        XCTAssertEqual(try XCTUnwrap(v.tiles[index]?.slide).bounds.minX, 101, accuracy: 1)
        v.move(500)
        v.setFrameSize(NSSize(width: 540, height: 750))
        XCTAssertNil(v.tiles[index])
        XCTAssertLessThan(v.viewport.minY, 900)
    }

    @MainActor func testIndependentBandsAndMixedRows() throws {
        let table =
            "|" + String(repeating: "H|", count: 13) + "\n|" + String(repeating: "---|", count: 13) + "\n|"
            + String(repeating: "wide|", count: 12) + "**end**|\n"
        let doc = try parse(table + "\nMiddle\n\n" + table)
        let v = reader()
        v.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        let first = try XCTUnwrap(v.tiles[1]?.slide)
        let second = try XCTUnwrap(v.tiles[4]?.slide)
        XCTAssertFalse(first === second)
        first.scroll(to: NSPoint(x: 172, y: 0))
        XCTAssertEqual(first.bounds.minX, 172, accuracy: 1)
        XCTAssertEqual(second.bounds.minX, 0, accuracy: 1)
        XCTAssertEqual(v.tiles[1]?.texts.count, 13)
        XCTAssertTrue(v.usesTextKit2)
    }

    @MainActor func testReflowIndexMatchesColdLayout() throws {
        for name in ["C03", "C04", "C06"] {
            let doc = try fixture(name)
            for raw in [true, false] {
                var style = ReadingStyle()
                var old = Layout()
                old.build(doc, style, 955, raw, [])
                old.measure(5, 1234)
                style.size = 21
                style.wrap = true
                style.spacing = 1.75
                var fresh = Layout()
                fresh.build(doc, style, 532, raw, [])
                old.build(doc, style, 532, raw, [])
                XCTAssertEqual(old.pieces.count, fresh.pieces.count)
                for i in old.pieces.indices { XCTAssertEqual(old.top(i), fresh.top(i)) }
                XCTAssertTrue(old.sums == fresh.sums)
                XCTAssertEqual(old.at(old.full / 2), fresh.at(fresh.full / 2))
            }
        }
        XCTAssertLessThanOrEqual(MemoryLayout<Piece>.stride, 20)
    }
}

extension RenderingTests {
    @MainActor func testTablePagingByButtonAndOptionArrows() throws {
        let doc = try fixture("C06")
        let v = reader()
        v.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        let header = try XCTUnwrap(v.tiles[0])
        let buttons = header.subviews.compactMap { $0 as? ReadingAction }
        let backward = try XCTUnwrap(buttons.first { $0.toolTip?.contains("⌥←") == true })
        let forward = try XCTUnwrap(buttons.first { $0.toolTip?.contains("⌥→") == true })
        let body = try XCTUnwrap(v.tiles[1]?.slide)
        XCTAssertFalse(backward.isEnabled)
        XCTAssertTrue(forward.isEnabled)
        XCTAssertTrue(forward.accessibilityPerformPress())
        XCTAssertTrue(backward.isEnabled)
        XCTAssertFalse(forward.isEnabled)
        XCTAssertEqual(body.bounds.maxX, body.canvas.frame.width, accuracy: 1)
        let previous = try XCTUnwrap(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero,
                modifierFlags: [.option], timestamp: 0, windowNumber: 0, context: nil,
                characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 123))
        XCTAssertTrue(v.handle(previous))
        XCTAssertEqual(body.bounds.minX, 0, accuracy: 1)
        XCTAssertFalse(backward.isEnabled)
        XCTAssertTrue(forward.isEnabled)
        v.move(10_000)
        let next = try XCTUnwrap(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero,
                modifierFlags: [.option], timestamp: 0, windowNumber: 0, context: nil,
                characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 124))
        let y = v.viewport.minY
        XCTAssertTrue(v.handle(next))
        let band = try XCTUnwrap(v.tiles[v.model.at(v.viewport.midY)]?.slide)
        XCTAssertGreaterThan(band.bounds.minX, 0)
        XCTAssertEqual(v.viewport.minY, y, accuracy: 1)
        XCTAssertEqual(v.selection.length, 0)
        v.selectAll(true)
        XCTAssertEqual(v.selectedText, doc.copy())
    }
}
