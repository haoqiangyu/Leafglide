import AppKit
import XCTest

@testable import ReaderCore
@testable import ReaderRendering

extension RenderingTests {
    @MainActor func testRichParagraphClippingPreservesPixels() throws {
        let v = reader()
        let window = NSWindow(contentRect: v.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = v.scrollView
        defer {
            v.closeDocument()
            window.contentView = nil
        }
        func capture() throws -> Data {
            window.display()
            let region = v.viewport
            let bitmap = try XCTUnwrap(v.page.bitmapImageRepForCachingDisplay(in: region))
            v.page.cacheDisplay(in: region, to: bitmap)
            return try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        }
        let cases = [
            "项[^a] ", "文本 \\[^a] 和 `[^a]` 参考[^a] ",
            "*fígj* **Å** مرحبا 👩🏽‍💻 中 [e\u{301}cole](guide.md) ",
            "x<sup>2</sup> 与 H<sub>2</sub>O · | `cmd` [link](note.md) ",
        ]
        for (i, item) in cases.enumerated() {
            let doc = try parse(String(repeating: item, count: 400) + "\n\n[^a]: Note")
            for size: CGFloat in [12, 16, 28] {
                var style = ReadingStyle()
                style.size = size
                style.dark = size == 28
                style.width = size == 16 ? 800 : 520
                v.show(doc, source: false, style: style, anchor: nil, restore: true)
                v.move(150)
                let hosts = v.tiles.values.compactMap(\.inkContainer)
                XCTAssertFalse(hosts.isEmpty)
                for host in hosts { XCTAssertTrue(host.clipsToBounds) }
                if size == 28 {
                    v.base = 0
                    v.focus = min(600, doc.body.length)
                    v.changedSelection()
                } else if size == 16 {
                    v.search(Search.matches(in: doc.body, query: i < 2 ? "[1]" : "e"), index: 0, jump: false)
                }
                let clipped = try capture()
                for host in hosts { host.clipsToBounds = false }
                let open = try capture()
                XCTAssertTrue(clipped == open, "Clipped glyph in case \(i) at \(size) pt")
                XCTAssertTrue(v.usesTextKit2)
                print("INK_PIXELS", i, Int(size), clipped.count, clipped == open)
            }
        }
    }

    @MainActor func testRichParagraphRebindUsesOriginalCoordinates() throws {
        let v = reader()
        defer { v.closeDocument() }
        let doc = try parse("Plain\n\n" + String(repeating: "项[^n] ", count: 1500) + "\n\n[^n]: note")
        v.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        let tile = Tile(v, 0)
        defer { tile.detach() }
        let run = try XCTUnwrap(tile.texts.first)
        for index in [1, 3, 5, 0, 4, 0] {
            XCTAssertTrue(tile.reuseText(at: index))
            XCTAssertTrue(tile.texts.first === run)
            let fresh = Tile(v, index)
            defer { fresh.detach() }
            XCTAssertEqual(fresh.frame.size, tile.frame.size)
            XCTAssertEqual(run.convert(run.bounds, to: tile), run.frame)
            if index == 0 {
                XCTAssertNil(tile.inkContainer)
                XCTAssertTrue(run.superview === tile)
            } else {
                let host = try XCTUnwrap(tile.inkContainer)
                XCTAssertTrue(run.superview === host)
                XCTAssertTrue(host.frame.contains(run.frame))
                XCTAssertEqual(host.frame, host.bounds)
                let p = run.range.location + 2
                var pressed = -1
                v.onFootnote = {
                    pressed = $0.range.location
                    return true
                }
                let rect = run.rect(at: p)
                run.activate(at: NSPoint(x: rect.midX, y: rect.midY))
                XCTAssertEqual(pressed, p - 1)
            }
        }
    }

    @MainActor func testRichParagraphBufferAndRestyle() throws {
        let v = reader()
        defer { v.closeDocument() }
        let doc = try parse(String(repeating: "`word` [link](a.md) 项[^a] ", count: 4000) + "\n\n[^a]: 解释")
        var style = ReadingStyle()
        var outside = 0
        for size: CGFloat in [16, 24, 12, 18] {
            style.size = size
            style.font = size == 24 ? "Times New Roman" : ""
            v.show(doc, source: false, style: style, anchor: nil)
            for delta: CGFloat in [92, 1500, -400, 90, -600, 1000] {
                v.move(v.viewport.minY + delta)
                for tile in v.tiles.values {
                    guard let host = tile.inkContainer else { continue }
                    let run = try XCTUnwrap(tile.texts.first)
                    let manager = try XCTUnwrap(run.textLayoutManager)
                    manager.enumerateTextLayoutFragments(from: manager.documentRange.location) { fragment in
                        let point = fragment.layoutFragmentFrame.origin
                        let ink = fragment.renderingSurfaceBounds.offsetBy(dx: point.x, dy: point.y)
                        XCTAssertTrue(host.bounds.contains(ink))
                        return true
                    }
                    if !host.convert(host.bounds, to: v.page).intersects(v.viewport) {
                        outside += 1
                        XCTAssertTrue(run.visibleRect.isEmpty)
                    }
                }
            }
        }
        XCTAssertGreaterThan(outside, 0)
        v.selectAll(true)
        XCTAssertEqual(v.selectedText, doc.copy())
        v.show(doc, source: true, style: style, anchor: nil)
        XCTAssertTrue(v.tiles.values.allSatisfy { $0.inkContainer == nil })
    }
}

extension RenderingTests {
    @MainActor func testReferenceDensityPreservesGraphemesAndCopyDuringReflow() throws {
        let v = reader()
        defer { v.closeDocument() }
        for (unit, limit) in [
            ("项[^a] ", 200),
            ("e\u{301} 👩🏽‍💻 العربية עברית *italic* 中文[^a] · ", 200),
            ("文本 \\[^a] 和 `[^a]` 参考[^a] ", 400),
            ("普通的段落包含 [资源](guide.md) 和 **强调**。", 520),
        ] {
            let raw = String(repeating: unit, count: 3000) + "\n\n[^a]: 文末"
            let doc = try parse(raw)
            var style = ReadingStyle()
            var reference = [NSRange]()
            let hits = Search.matches(in: doc.body, query: "[1]")
            for width: CGFloat in [800, 420, 680] {
                style.width = width
                v.show(doc, source: false, style: style, anchor: nil)
                let slices = v.model.pieces.filter { $0.block == 0 }.map(\.range)
                if reference.isEmpty { reference = slices }
                XCTAssertEqual(slices, reference)
                XCTAssertTrue(slices.dropLast().allSatisfy { ($0.length >= limit - 55) && $0.length <= limit + 8 })
                var end = 0
                for r in slices {
                    XCTAssertEqual(r.location, end)
                    XCTAssertEqual(doc.body.rangeOfComposedCharacterSequences(for: r), r)
                    end = NSMaxRange(r)
                }
                XCTAssertEqual(end, NSMaxRange(doc.blocks[0].range))
                for hit in hits {
                    XCTAssertEqual(v.model.index(hit.location), v.model.index(NSMaxRange(hit) - 1))
                }
                v.selectAll(true)
                XCTAssertEqual(v.selectedText, doc.copy())
                v.base = 0
                v.focus = 0
            }
        }
    }
}
