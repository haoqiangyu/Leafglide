import AppKit
import ReaderCore
import XCTest

@testable import ReaderRendering

extension RenderingTests {
    @MainActor func testJumpPastUnderestimatedParagraphsOfHardBreaks() throws {
        let body = (0..<100).map { index in
            String(repeating: "甲  \n", count: 96) + "终点\(index)!"
        }.joined(separator: "\n\n")
        let doc = try parse(body)
        XCTAssertEqual(doc.blocks.count, 100)
        let v = reader()
        v.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        for i in [60, 2, 98, 33] {
            let found = doc.body.range(of: "终点\(i)!")
            XCTAssertNotEqual(found.location, NSNotFound)
            let p = found.location
            v.jump(to: p, y: 310, flash: false)
            let tile = try XCTUnwrap(v.tiles[v.model.index(p)])
            let text = try XCTUnwrap(tile.texts.first { NSLocationInRange(p, $0.range) })
            let actual = text.convert(text.rect(at: p), to: v.page)
            XCTAssertTrue(actual.intersects(v.viewport))
            XCTAssertEqual(actual.minY - v.viewport.minY, 310, accuracy: 2)
        }
    }

    private func wideSample() throws -> Snapshot {
        func row(_ fields: [String]) -> String { "|" + fields.joined(separator: "|") + "|\n" }
        let count = 80
        var body = row(Array(repeating: "sample", count: count))
        body += row((0..<count).map { ["---:", ":---:", "---"][$0 % 3] })
        for i in 1...95 {
            var cells = (0..<count).map { "r\(i)c\($0)" }
            if !i.isMultiple(of: 3) {
                cells[0] = "**start**"
                cells[8] = "~~gone~~"
                cells[30] = "*slant*"
                cells[40] = "[link\(i)](guide.md)"
                cells[79] = "`last`"
            }
            if i == 4 { cells[24] = String(repeating: "长", count: 90) }
            body += row(cells)
        }
        return try parse(body)
    }

    @MainActor func testWideTableReflowPreservesManualOffsetAndRightEdge() throws {
        let doc = try wideSample()
        guard case .table(let grid) = doc.blocks[0].kind else { return XCTFail("missing grid") }
        let v = reader()
        var style = ReadingStyle()
        v.show(doc, source: false, style: style, anchor: nil)
        let original = try XCTUnwrap(v.tiles[1]?.slide)
        let geometry = v.columns(for: 0, grid: grid)
        let x = geometry.origins[37] + geometry.widths[37] * 0.25
        original.scroll(to: NSPoint(x: x, y: 0))
        let part = (original.bounds.minX - geometry.origins[37]) / geometry.widths[37]
        for size in [28, 12, 21, 16] {
            style.size = CGFloat(size)
            v.show(doc, source: false, style: style, anchor: nil)
            let band = try XCTUnwrap(v.tiles[1]?.slide)
            XCTAssertTrue(band === original)
            let g = v.columns(for: 0, grid: grid)
            let target = g.origins[37] + part * g.widths[37]
            XCTAssertEqual(band.bounds.minX, target, accuracy: 1)
            let header = try XCTUnwrap(v.tiles[0]?.slide)
            XCTAssertEqual(header.bounds.minX, band.bounds.minX, accuracy: 1)
            XCTAssertEqual(band.canvas.frame.width, g.extent, accuracy: 1)
        }
        original.scroll(
            to: NSPoint(x: original.canvas.frame.width - original.bounds.width, y: 0))
        for width in [560, 950, 410, 730] {
            style.width = CGFloat(width)
            v.show(doc, source: false, style: style, anchor: nil)
            XCTAssertEqual(original.bounds.maxX, original.canvas.frame.width, accuracy: 1)
        }
        for width in [508, 940, 710] {
            v.setFrameSize(NSSize(width: width, height: 705))
            XCTAssertEqual(original.bounds.maxX, original.canvas.frame.width, accuracy: 1)
        }
        v.closeDocument()
        XCTAssertTrue(v.horizontal.isEmpty)
    }

    @MainActor func testStyledCellsKeepAttributesAndActionsAcrossColumnWindows() throws {
        let doc = try wideSample()
        guard case .table(let grid) = doc.blocks[0].kind else { return XCTFail("missing grid") }
        let v = reader()
        var action = ""
        var copied = ""
        v.onLink = { action = $0 }
        v.onCopy = { copied = $0 }
        var style = ReadingStyle()
        v.show(doc, source: false, style: style, anchor: nil)
        let band = try XCTUnwrap(v.tiles[1]?.slide)
        let run = try XCTUnwrap(v.tiles[1]?.texts.first)
        XCTAssertEqual(v.tiles[1]?.texts.count, 1)
        let wrapped = try XCTUnwrap(v.tiles[4])
        XCTAssertEqual(wrapped.texts.count, 3)
        let long = try XCTUnwrap(wrapped.texts.first { $0.range == grid.rows[4][24] })
        XCTAssertGreaterThan(long.frame.height, run.frame.height)
        XCTAssertEqual(long.string, String(repeating: "长", count: 90))
        for i in [0, 40, 8, 79, 30, 40, 0] {
            let g = v.columns(for: 0, grid: grid)
            band.reveal(g.origins[i] + g.widths[i] * 0.5)
            style.size = style.size == 16 ? 23 : 16
            style.dark.toggle()
            v.show(doc, source: false, style: style, anchor: nil)
            XCTAssertTrue(run === v.tiles[1]?.texts.first)
            let cell = grid.rows[1][i]
            XCTAssertTrue(NSLocationInRange(cell.location, run.range))
            guard NSLocationInRange(cell.location, run.range) else { continue }
            let attrs = run.original.attributes(at: cell.location - run.range.location, effectiveRange: nil)
            let font = try XCTUnwrap(attrs[.font] as? NSFont)
            switch i {
            case 0: XCTAssertTrue(font.fontDescriptor.symbolicTraits.contains(.bold))
            case 8: XCTAssertNotNil(attrs[.strikethroughStyle])
            case 30:
                XCTAssertTrue(font.fontDescriptor.symbolicTraits.contains(.italic) || attrs[.obliqueness] != nil)
            case 40:
                action = ""
                run.activate(cell.location)
                XCTAssertEqual(action, "guide.md")
                XCTAssertEqual(attrs[.toolTip] as? String, "guide.md")
                XCTAssertEqual(run.accessibilityCustomActions()?.count, 1)
            case 79: XCTAssertTrue(font.isFixedPitch)
            default: XCTFail("unexpected cell")
            }
            if !NSLocationInRange(grid.rows[1][40].location, run.range) {
                XCTAssertEqual(run.accessibilityCustomActions()?.count ?? 0, 0)
            }
            XCTAssertTrue(run.accessibilityLabel()?.contains("link1") == true)
            XCTAssertTrue(run.visibleRect.intersects(run.rect(at: cell.location)))
            run.copyRow()
            XCTAssertEqual(copied, doc.body.substring(with: try XCTUnwrap(grid.rows.bounds(of: 1))))
        }
        XCTAssertTrue(v.usesTextKit2)
    }

    @MainActor func testStyleChangeKeepsSelectedCellAndDoesNotUndoManualPan() throws {
        let doc = try wideSample()
        guard case .table(let grid) = doc.blocks[0].kind else { return XCTFail("missing grid") }
        let v = reader()
        var style = ReadingStyle()
        v.show(doc, source: false, style: style, anchor: nil)
        let cell = grid.rows[44][40]
        v.jump(to: cell.location, y: 160, flash: false)
        v.cell = cell
        v.selectAll(false)
        for size in [28, 12, 21, 16] {
            style.size = CGFloat(size)
            v.show(doc, source: false, style: style, anchor: nil)
            let run = try XCTUnwrap(v.tiles[44]?.texts.first)
            XCTAssertEqual(v.selectedText, "link44")
            XCTAssertTrue(run.visibleRect.intersects(run.rect(at: cell.location)))
        }
        let band = try XCTUnwrap(v.tiles[44]?.slide)
        band.scroll(to: .zero)
        style.size = 28
        v.show(doc, source: false, style: style, anchor: nil)
        XCTAssertEqual(band.bounds.minX, 0, accuracy: 1)
        XCTAssertEqual(v.selectedText, "link44")
    }

    @MainActor func testPlainTextRestyleMatchesColdLayoutAndClearsOldLinks() throws {
        let doc = try parse("# Title\n\nA [link](help.md) with **text** and 中文 👨‍👨‍👧.\n\n- Another\n\nEnd.")
        let v = reader()
        var style = ReadingStyle()
        v.show(doc, source: false, style: style, anchor: nil)
        let attached = try XCTUnwrap(v.tiles[1]?.texts.first)
        for size in [23, 13, 18, 16] {
            style.size = CGFloat(size)
            style.spacing = size == 23 ? 1.9 : 1.5
            style.width = CGFloat(size * 25)
            style.dark.toggle()
            style.font = size == 13 ? "Georgia" : ""
            v.show(doc, source: false, style: style, anchor: nil)
            let cold = reader()
            cold.show(doc, source: false, style: style, anchor: nil)
            XCTAssertTrue(attached === v.tiles[1]?.texts.first)
            XCTAssertEqual(attached.accessibilityCustomActions()?.count, 1)
            for key in cold.tiles.keys {
                let fresh = try XCTUnwrap(cold.tiles[key])
                let warm = try XCTUnwrap(v.tiles[key])
                XCTAssertEqual(fresh.frame, warm.frame)
                XCTAssertEqual(fresh.texts.first?.original, warm.texts.first?.original)
                XCTAssertEqual(fresh.texts.first?.frame, warm.texts.first?.frame)
            }
            cold.closeDocument()
        }
        let second = try parse("# Next\n\nNo links")
        v.show(second, source: false, style: style, anchor: nil)
        XCTAssertEqual(v.tiles[1]?.texts.first?.accessibilityCustomActions()?.count ?? 0, 0)
        XCTAssertEqual(v.tiles[1]?.texts.first?.string, "No links")
    }
}

extension RenderingTests {
    @MainActor func testDistantAnchorViewportAfterRefresh() throws {
        let text = "# Group\n\n" + String(repeating: "相同段落 🪴\n\n", count: 12000)
        let old = try parse(text + "end")
        let new = try parse("```\n" + String(repeating: "added row\n", count: 10240) + "```\n\n" + text + "changed")
        let view = reader()
        defer { view.closeDocument() }
        var checks = 0
        var worst = 0.0
        func ordinate(_ position: Int) throws -> CGFloat {
            let tile = try XCTUnwrap(view.tiles[view.model.index(position)])
            let run = try XCTUnwrap(tile.texts.first { NSLocationInRange(position, $0.range) })
            let rect = run.convert(run.rect(at: position), to: view.page)
            XCTAssertTrue(view.viewport.intersects(rect))
            return rect.minY - view.viewport.minY
        }
        for source in [false, true] {
            for (width, size) in [(620.0, 14.0), (960.0, 19.0)] {
                var style = ReadingStyle()
                style.size = size
                view.setFrameSize(NSSize(width: width, height: 680))
                let a = ReadingCoordinates(old, source: source)
                let b = ReadingCoordinates(new, source: source)
                let start = a.text.range(of: "相同段落").location
                let stride = a.text.range(of: "相同段落", range: NSRange(location: start + 1, length: 24)).location - start
                let shift = b.text.range(of: "相同段落").location - start
                for i in [1200, 6000, 10800] {
                    let target = start + i * stride + 1
                    for scroll in [false, true] {
                        view.show(old, source: source, style: style, anchor: nil, restore: true)
                        view.jump(to: target, y: 290, flash: false)
                        if scroll {
                            view.move(view.viewport.minY + 93)
                            view.scrolled()
                        }
                        let initial = try ordinate(target)
                        for (revision, offset) in [(new, shift), (old, 0)] {
                            let origin = try XCTUnwrap(view.capture())
                            XCTAssertEqual(origin.navigation == true, !scroll)
                            let saved = try JSONDecoder().decode(Anchor.self, from: JSONEncoder().encode(origin))
                            view.show(revision, source: source, style: style, anchor: saved)
                            view.scrolled()
                            let error = abs(try ordinate(target + offset) - initial)
                            XCTAssertLessThanOrEqual(error, size)
                            worst = max(worst, error)
                            checks += 1
                        }
                    }
                }
            }
        }
        XCTAssertEqual(checks, 48)
        print("DISTANT checks=\(checks) maxY=\(worst)")
    }
}
