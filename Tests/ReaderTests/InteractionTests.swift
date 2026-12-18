import AppKit
import ReaderCore
import XCTest

@testable import ReaderRendering

extension RenderingTests {
    @MainActor func testEdgeAutoScrollAndCopyInBothDirections() throws {
        let doc = try fixture("C03")
        let view = reader()
        view.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        var text: String?
        view.onCopy = { text = $0 }
        view.onLargeCopy = { text = $0() }
        let from = view.hit(NSPoint(x: 130, y: 112)).0
        view.interacting = true
        view.base = from
        view.focus = from
        for _ in 0..<310 {
            view.drag(at: NSPoint(x: 260, y: view.viewport.maxY + 70))
        }
        XCTAssertGreaterThan(view.viewport.minY, 20 * view.viewport.height)
        let to = view.focus
        XCTAssertGreaterThan(to - from, 10000)
        let expected = doc.body.substring(with: NSRange(location: from, length: to - from))
        view.bottom()
        view.copySelection()
        XCTAssertEqual(text, expected)
        view.jump(to: to, flash: false)
        view.base = to
        view.focus = to
        for _ in 0..<340 {
            view.drag(at: NSPoint(x: 260, y: view.viewport.minY - 70))
        }
        XCTAssertEqual(view.viewport.minY, 0, accuracy: 1)
        view.drag(at: NSPoint(x: 130, y: 112))
        view.interacting = false
        view.changedSelection()
        XCTAssertEqual(view.focus, from)
        text = nil
        view.bottom()
        view.copySelection()
        XCTAssertEqual(text, expected)
        XCTAssertTrue(view.usesTextKit2)
    }

    @MainActor func testBodyCellAndTableBoundaries() throws {
        let doc = try parse("Before\n\nHead | Value\n--- | ---\n1 | café\n2 | 👩🏽‍💻\n\nAfter")
        let v = reader()
        v.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        let grid = doc.blocks[1]
        guard case .table(let table) = grid.kind else { return XCTFail("missing table") }
        let cell = table.rows[1][1]
        v.base = 0
        v.extend(to: cell.location + 1)
        XCTAssertEqual(v.selectedText, "Before\nHead\tValue\n1\tcafé\n2\t👩🏽‍💻")
        v.base = doc.body.length
        v.extend(to: cell.location + 1)
        XCTAssertEqual(v.selectedText, "Head\tValue\n1\tcafé\n2\t👩🏽‍💻\nAfter")
        v.cell = cell
        v.base = cell.location + 1
        v.extend(to: doc.body.length)
        XCTAssertEqual(v.selectedText, "afé")
        v.extend(to: 0)
        XCTAssertEqual(v.selectedText, "c")
        v.selectAll(false)
        XCTAssertEqual(v.selectedText, "café")
        v.selectAll(true)
        XCTAssertNil(v.cell)
        XCTAssertEqual(v.selectedText, doc.copy())
        v.closeDocument()
        XCTAssertEqual(v.hit(.zero).0, 0)
        XCTAssertEqual(v.selection.length, 0)
    }
    @MainActor func testHighlightChangesAcrossReuseAndSelection() throws {
        let doc = try parse(String(repeating: "a", count: 200_000))
        let v = reader()
        v.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        let matches = Search.matches(in: doc.body, query: "a")
        v.search(matches, index: 0, jump: true)
        let run = try XCTUnwrap(v.tiles[0]?.texts.first)
        func color(_ i: Int) -> NSColor? {
            run.textStorage?.attribute(.backgroundColor, at: i, effectiveRange: nil) as? NSColor
        }
        XCTAssertNotNil(color(0))
        XCTAssertNotEqual(color(0), color(1))
        v.base = 0
        v.focus = 3
        v.changedSelection()
        XCTAssertEqual(color(0), NSColor.selectedTextBackgroundColor)
        v.focus = 0
        v.changedSelection()
        v.search([], index: -1, jump: false)
        XCTAssertNil(color(0))
        XCTAssertNil(color(1))
        v.search(matches, index: matches.count - 1, jump: true)
        XCTAssertTrue(v.tiles.keys.contains(v.model.index(matches.last!.location)))
    }
}
