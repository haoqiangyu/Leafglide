import AppKit
import XCTest

@testable import ReaderCore
@testable import ReaderRendering

extension DocumentTests {
    func testImageSearchFollowsAltWhileCopyUsesFilename() throws {
        let raw = """
            无![](p/vault731.png)图 ![vault731.png](p/q.png) <img src="p/vault731.png">
            $x$ ![👩🏽‍💻](p/vault731.png) <img src="p/q.png" alt="731">
            """
        let doc = try parse(raw)
        let packet = try SnapshotPacket()
        try packet.encode(doc)
        for snapshot in [doc, try packet.decode(doc.source)] {
            let c = ReadingCoordinates(snapshot, source: false)
            let source = ReadingCoordinates(snapshot, source: true)
            XCTAssertEqual(snapshot.imageFallbacks.count, 2)
            XCTAssertTrue(snapshot.copy().contains("无vault731.png图 vault731.png vault731.png"))
            XCTAssertEqual(c.matches(query: "731", chinese: true).count, 2)
            let name = c.matches(query: "vault731.png", chinese: true)
            XCTAssertEqual(name.count, 1)
            XCTAssertEqual(try XCTUnwrap(name.first).location, ("无vault731.png图 " as NSString).length)
            XCTAssertTrue(c.matches(query: "无图", chinese: true).isEmpty)
            XCTAssertTrue(c.matches(query: "无vault731.png图", chinese: true).isEmpty)
            XCTAssertEqual(c.matches(query: "👩", chinese: true).map(snapshot.copy), ["👩🏽‍💻"])
            XCTAssertEqual(c.matches(query: "公式", chinese: true).map(snapshot.copy), ["x"])
            XCTAssertEqual(source.matches(query: "vault731.png", chinese: true).count, 4)
        }
    }

    func testDenseImageSearchSurvivesCompressedTabRestore() throws {
        let raw =
            String(repeating: "![](731.png)", count: 6000)
            + "731.png ![](dir/1)111 $x$ ![Données](x) 末"
        let doc = try parse(raw)
        let packed = try XCTUnwrap(PackedSnapshot(doc, cancelled: { false }))
        let restored = try XCTUnwrap(packed.restore(doc.source, cancelled: { false }))
        XCTAssertEqual(restored.imageFallbacks.count, 2)
        let read = ReadingCoordinates(restored, source: false)
        let hit = try XCTUnwrap(read.matches(query: "731", chinese: true).first)
        XCTAssertEqual(hit.location, 6000 * 7)
        XCTAssertEqual(
            read.matches(query: "11", chinese: true).first?.location,
            NSMaxRange(try XCTUnwrap(restored.imageFallbacks.last)))
        XCTAssertEqual(
            read.matches(query: "Equation donne\u{301}es", chinese: false).map(restored.copy), ["x Données"])
        XCTAssertEqual(restored.copy(), doc.copy())
    }

    func testCompressedSearchAcrossImageBoundaries() throws {
        let raw =
            String(repeating: "1", count: 8193) + "![](1)"
            + String(repeating: "1", count: 24576) + "![](1)" + String(repeating: "1![](1)", count: 256)
        let doc = try parse(raw)
        let c = ReadingCoordinates(doc, source: false)
        var first = [NSRange]()
        let hits = c.matches(query: "1", chinese: true, first: { first.append($0) })
        XCTAssertEqual(hits.count, 8193 + 24576 + 256)
        XCTAssertEqual(first, [NSRange(location: 0, length: 1)])
        XCTAssertEqual(hits[8193].location, 8194)
        XCTAssertEqual(hits.last?.location, doc.body.length - 2)
        XCTAssertLessThan(hits.storageBytes, 32000)
        XCTAssertEqual(c.matches(query: "11", chinese: true).count, 4096 + 12288)
        XCTAssertEqual(doc.imageFallbacks.count, 258)
        let hidden = Set(doc.imageFallbacks.map(\.location))
        XCTAssertFalse(hits.contains { hidden.contains($0.location) })
    }

    func testImageFallbackAtTextWindowBoundary() throws {
        for pad in [32765, 32768, 32771] {
            let raw =
                "前 $x$ " + String(repeating: "文", count: pad)
                + "![](a731.png)![](b731.png) 后 $y$ 731"
            let doc = try parse(raw)
            let read = ReadingCoordinates(doc, source: false)
            XCTAssertEqual(doc.imageFallbacks.count, 1)
            XCTAssertEqual(read.matches(query: "731", chinese: true).first?.location, doc.body.length - 3)
            XCTAssertEqual(read.matches(query: "公式", chinese: true).map(doc.copy), ["x", "y"])
            XCTAssertEqual(read.matches(query: "后 公式 731", chinese: true).map(doc.copy), ["后 y 731"])
        }
    }
}

extension RenderingTests {
    @MainActor func testDenseImageLayoutCoversEverySpanOnce() throws {
        let item = "![图](https://example.invalid/a.png)"
        for prefix in ["", "# ", "> ", "- "] {
            let doc = try parse(prefix + String(repeating: item, count: 1800))
            let view = reader()
            defer { view.closeDocument() }
            view.show(doc, source: false, style: ReadingStyle(), anchor: nil)
            let pieces = view.model.pieces
            XCTAssertEqual(pieces.first?.range.location, 0)
            XCTAssertEqual(pieces.last.map { NSMaxRange($0.range) }, doc.body.length)
            XCTAssertTrue(
                zip(pieces, pieces.dropFirst()).allSatisfy {
                    NSMaxRange($0.0.range) == $0.1.range.location
                })
            let starts = doc.blocks.flatMap(\.spans).compactMap { span -> Int? in
                if case .image = span.style { return span.range.location }
                return nil
            }
            XCTAssertEqual(starts.count, 1800)
            XCTAssertEqual(Set(starts.map(view.model.index)).count, 1800)
            for index in [0, 1350, 500, 1799] {
                view.jump(to: starts[index], flash: false)
                XCTAssertLessThan(view.tiles.count, 40)
                XCTAssertNotNil(view.tiles[view.model.index(starts[index])])
            }
            view.selectAll(true)
            XCTAssertEqual(view.selectedText, doc.copy())
        }
    }

    @MainActor func testInlineImageCutsKeepGraphemeAndMixedText() throws {
        let doc = try parse("Start ![e](x)![\u{301}](y)![✌🏽](z) and **bold** $x$ ![🧭](q) end")
        let view = reader()
        defer { view.closeDocument() }
        view.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        for p in view.model.pieces {
            XCTAssertGreaterThan(p.range.length, 0)
            XCTAssertEqual(doc.body.rangeOfComposedCharacterSequences(for: p.range), p.range)
        }
        XCTAssertEqual(view.model.pieces.map { doc.body.substring(with: $0.range) }.joined(), doc.body as String)
    }

    @MainActor func testImageResizeKeepsJumpButReleasesOnScroll() throws {
        let doc = try parse(String(repeating: "![图](media.png)", count: 220))
        let view = reader()
        defer { view.closeDocument() }
        view.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        for inset: CGFloat in [20, 178] {
            view.jump(to: 120, y: inset, flash: false)
            let i = view.model.index(120)
            let previous = try XCTUnwrap(view.tiles[i - 1])
            let y = view.model.top(i) - view.viewport.minY
            for h: CGFloat in [64, 410, 128] {
                previous.setFrameSize(NSSize(width: previous.frame.width, height: h))
                view.resized(previous)
                XCTAssertEqual(view.model.top(i) - view.viewport.minY, y, accuracy: 1)
                XCTAssertTrue(view.visibleAnchor?.navigation == true)
            }
            view.move(view.viewport.minY + 43)
            XCTAssertFalse(view.visibleAnchor?.navigation == true)
        }
    }
}
