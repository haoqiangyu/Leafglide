import AppKit
import ReaderCore
import XCTest

@testable import ReaderRendering

extension RenderingTests {
    @MainActor func testBufferedRowsDoNotPaintBeyondTheirBounds() throws {
        let doc = try parse("| a | b |\n| --- | --- |\n" + String(repeating: "| 1 | 2 |\n", count: 160))
        let view = reader()
        defer { view.closeDocument() }
        view.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        for y: CGFloat in [0, 700, 3100, 820] {
            view.move(y)
            var visible = 0
            var hidden = 0
            for tile in view.tiles.values where !tile.piece.first {
                XCTAssertTrue(tile.clipsToBounds)
                if tile.frame.intersects(view.viewport) {
                    visible += 1
                } else {
                    hidden += 1
                    XCTAssertTrue(tile.visibleRect.isEmpty)
                    XCTAssertTrue(tile.texts.allSatisfy { $0.visibleRect.isEmpty })
                }
            }
            XCTAssertGreaterThan(visible, 0)
            XCTAssertGreaterThan(hidden, 0)
        }
    }

    @MainActor func testTableInkHasRoomForMultilingualSelection() throws {
        let doc = try parse(
            "| left | right |\n| --- | ---: |\n"
                + String(repeating: "| *fígj* · e\u{301} 🍂 | العربية 中文 👋🏽 |\n", count: 50))
        let view = reader()
        defer { view.closeDocument() }
        for size: CGFloat in [12, 16, 28] {
            var style = ReadingStyle()
            style.size = size
            view.show(doc, source: false, style: style, anchor: nil)
            view.move(500)
            view.selectAll(true)
            XCTAssertEqual(view.selectedText, doc.copy())
            var count = 0
            for tile in view.tiles.values where !tile.piece.first {
                for run in tile.texts {
                    run.segments(run.range) { rect in
                        let local = run.convert(rect, to: tile)
                        XCTAssertGreaterThanOrEqual(local.minY, 1)
                        XCTAssertLessThanOrEqual(local.maxY, tile.bounds.height - 1)
                        count += 1
                    }
                }
            }
            XCTAssertGreaterThan(count, 0)
        }
    }

    @MainActor func testWrappedRowsResizeAfterEqualHeightRebinds() throws {
        let long = String(repeating: "many words 中文 ", count: 14)
        let lines = (0..<100).map { "| \($0) | \($0 % 5 == 4 ? long : "abc") |" }
        let doc = try parse("| id | text |\n| --- | --- |\n" + lines.joined(separator: "\n"))
        let view = reader()
        defer { view.closeDocument() }
        view.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        var heights = Set<CGFloat>()
        for y: CGFloat in [640, 1420, 2210, 1100, 0] {
            view.move(y)
            for (i, tile) in view.tiles where !tile.piece.first && !tile.piece.last {
                let fresh = Tile(view, i)
                defer { fresh.detach() }
                XCTAssertEqual(tile.frame.size, fresh.frame.size)
                XCTAssertEqual(tile.texts.map(\.frame), fresh.texts.map(\.frame))
                heights.insert(tile.frame.height)
            }
        }
        XCTAssertGreaterThan(heights.count, 1)
    }
}
