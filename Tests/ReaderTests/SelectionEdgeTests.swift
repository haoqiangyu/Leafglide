import AppKit
import ReaderCore
import XCTest

@testable import ReaderRendering

extension RenderingTests {
    @MainActor func testSelectionRemainsVisibleWhenBottomBarAppears() throws {
        let lines = String(repeating: "Some words here.\n\n", count: 100)
        let marker = "灯塔👩🏾‍💻"
        let doc = try parse(lines + marker + "\n\n" + lines)
        for raw in [true, false] {
            for reverse in [true, false] {
                let view = reader()
                view.show(doc, source: raw, style: ReadingStyle(), anchor: nil)
                let range = view.model.text.range(of: marker)
                view.jump(to: range.location, flash: false)
                view.base = reverse ? NSMaxRange(range) : range.location
                view.focus = reverse ? range.location : NSMaxRange(range)
                view.changedSelection()
                XCTAssertFalse(view.selectionNearBottom)
                for _ in 0..<4 {
                    let edge = try XCTUnwrap(view.visibleSelectionEdge())
                    view.move(edge.maxY + 3 - view.viewport.height)
                    view.scrolled()
                }
                XCTAssertTrue(view.selectionNearBottom)
                let size = view.frame.size
                view.setFrameSize(NSSize(width: size.width, height: size.height - 36))
                let edge = try XCTUnwrap(view.visibleSelectionEdge())
                XCTAssertTrue(view.viewport.contains(edge))
                XCTAssertEqual(view.viewport.maxY - edge.maxY, 8, accuracy: 1)
                XCTAssertEqual(view.selectedText, marker)
                XCTAssertEqual(view.focus < view.base, reverse)
                let top = view.viewport.minY
                view.setFrameSize(size)
                XCTAssertEqual(view.viewport.minY, top, accuracy: 1)
                view.closeDocument()
            }
        }
    }

    @MainActor func testStatusBarDoesNotRecallDistantSelectionOrScrollDuringDrag() throws {
        let doc = try parse(String(repeating: "A line of text.\n\n", count: 200))
        let view = reader()
        view.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        view.base = 0
        view.focus = 5
        view.changedSelection()
        let size = view.frame.size
        let small = NSSize(width: size.width, height: size.height - 36)
        view.move(1400)
        view.scrolled()
        XCTAssertNil(view.visibleSelectionEdge())
        let top = view.viewport.minY
        view.setFrameSize(small)
        XCTAssertEqual(view.viewport.minY, top, accuracy: 1)
        view.setFrameSize(size)
        let index = view.model.at(view.viewport.maxY - 10)
        let run = try XCTUnwrap(view.tiles[index]?.texts.first)
        view.base = run.range.location
        view.focus = view.base + 2
        view.changedSelection()
        let edge = try XCTUnwrap(view.visibleSelectionEdge())
        view.move(edge.maxY + 3 - view.viewport.height)
        XCTAssertTrue(view.selectionNearBottom)
        view.interacting = true
        let pressed = view.viewport.minY
        view.setFrameSize(small)
        XCTAssertEqual(view.viewport.minY, pressed, accuracy: 1)
        view.interacting = false
        view.closeDocument()
    }

    @MainActor func testSelectedCellAtBottomAndOutsideHorizontalViewport() throws {
        let doc = try fixture("C06")
        guard case .table(let grid) = doc.blocks[0].kind else { return XCTFail("missing grid") }
        let view = reader()
        defer { view.closeDocument() }
        view.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        let cell = grid.rows[50][0]
        let position = cell.location
        view.jump(to: position, flash: false)
        view.cell = cell
        view.base = position
        view.focus = NSMaxRange(cell)
        view.changedSelection()
        for _ in 0..<4 {
            let rect = try XCTUnwrap(view.visibleSelectionEdge())
            view.move(rect.maxY + 3 - view.viewport.height)
            view.scrolled()
        }
        XCTAssertTrue(view.selectionNearBottom)
        let size = view.frame.size
        view.setFrameSize(NSSize(width: size.width, height: size.height - 36))
        XCTAssertTrue(view.viewport.contains(try XCTUnwrap(view.visibleSelectionEdge())))
        XCTAssertEqual(view.selectedText, doc.body.substring(with: cell))
        let tile = try XCTUnwrap(view.tiles[view.model.index(position)])
        let slide = try XCTUnwrap(tile.slide)
        slide.scroll(to: NSPoint(x: 480, y: 0))
        XCTAssertFalse(view.selectionNearBottom)
        XCTAssertNil(view.visibleSelectionEdge())
        let top = view.viewport.minY
        view.setFrameSize(NSSize(width: size.width, height: size.height - 72))
        XCTAssertEqual(view.viewport.minY, top, accuracy: 1)
        XCTAssertEqual(slide.bounds.minX, 480, accuracy: 1)
    }

    @MainActor func testSelectedSourceRowsAreReusedOnShortReversalAndRetiredOnPressure() throws {
        let restore = normalRenderingCaches()
        defer { restore() }
        let doc = try parse(String(repeating: "A short source line.\n", count: 1400))
        let view = reader()
        defer { view.closeDocument() }
        view.show(doc, source: true, style: ReadingStyle(), anchor: nil)
        view.move(8000)
        view.scrolled()
        view.selectAll(true)
        view.scrolled()
        let top = view.viewport.minY
        let first = view.model.at(top - 96)
        let line = try XCTUnwrap(view.tiles[first])
        XCTAssertEqual(line.texts.first?.canRetainSelectionInk, true)
        for _ in 0..<20 {
            view.move(top + 41)
            let start = view.model.at(view.viewport.minY - 96)
            XCTAssertGreaterThan(start, first)
            XCTAssertLessThanOrEqual(start - first, 3)
            XCTAssertTrue(line === view.tiles[first])
            view.move(top)
            XCTAssertTrue(line === view.tiles[first])
        }
        Resources.shared.applyPressure(.warning)
        view.move(top + 41)
        view.scrolled()
        XCTAssertNil(view.tiles[first])
        XCTAssertEqual(view.selection.length, view.model.text.length)
    }
}
