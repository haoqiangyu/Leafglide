import AppKit
import XCTest

@testable import ReaderCore
@testable import ReaderRendering

extension RenderingTests {
    func testLongLineUnicodeOffsets() throws {
        let chunk = "e\u{301}👩🏽‍💻abc123汉字 שלום "
        let sample = String(repeating: chunk, count: 2300)
        let text = sample + "\r\nline\n" + sample
        let source = try Source(Data(text.utf8), url: URL(fileURLWithPath: "/example.md"))
        for base in ["", sample + "\r\nline\n"] {
            for n in stride(from: 0, through: 2300, by: 7) {
                XCTAssertEqual(
                    source.utf16(base.utf8.count + n * chunk.utf8.count),
                    base.utf16.count + n * chunk.utf16.count)
            }
        }
        XCTAssertEqual(source.utf16(text.utf8.count), text.utf16.count)
    }
    func testManyLinksAndDenseStyles() throws {
        let text = String(repeating: "[**link**](guide.md) *em* 0 ", count: 6500)
        let doc = try parse(text)
        let block = try XCTUnwrap(doc.blocks.first)
        XCTAssertEqual(block.spans.count, 19500)
        for offset in stride(from: 0, to: doc.body.length, by: 4251) {
            let r = NSRange(location: offset, length: 1400)
            let expected = block.spans.filter { NSIntersectionRange($0.range, r).length > 0 }
            XCTAssertEqual(block.visibleSpans(in: r).map(\.range), expected.map(\.range))
        }
        XCTAssertThrowsError(try parse(String(repeating: "(", count: 4100)))
        XCTAssertThrowsError(try parse(String(repeating: "> ", count: 120)))
    }
    @MainActor func testHugeCodeWrapAndCopy() throws {
        let value = String(repeating: "0AB汉👩🏽‍💻", count: 15000)
        let doc = try parse("```json\n" + value + "\n```")
        let view = reader()
        for source in [false, true] {
            view.show(doc, source: source, style: ReadingStyle(), anchor: nil)
            XCTAssertTrue(view.model.pieces.contains(where: \.softWrap))
            XCTAssertTrue(view.tiles.values.flatMap(\.texts).allSatisfy { $0.frame.width <= 1000 })
            XCTAssertLessThan(view.tiles.count, 12)
            view.selectAll(true)
            XCTAssertEqual(view.selectedText, source ? doc.source.text : value + "\n")
        }
    }
    @MainActor func testAlignedColumnsAndRevealLastCell() throws {
        let heading = "|" + String(repeating: " H |", count: 80)
        let divider = "|" + String(repeating: "---:|", count: 80)
        let line = "|" + String(repeating: " abc |", count: 79) + " last |"
        let doc = try parse(heading + "\n" + divider + "\n" + line)
        let view = reader()
        view.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        let pos = doc.body.range(of: "last").location
        view.jump(to: pos, flash: false)
        let tile = try XCTUnwrap(view.tiles[view.model.index(pos)])
        XCTAssertEqual(tile.texts.count, 1)
        let run = try XCTUnwrap(tile.texts.first)
        XCTAssertEqual(run.columns.count, 80)
        XCTAssertEqual(run.cellRange(at: pos), NSRange(location: pos, length: 4))
        let first = run.rect(at: run.columns[0].location)
        let final = run.rect(at: pos)
        XCTAssertGreaterThan(final.minX, 7000)
        XCTAssertEqual(first.minY, final.minY, accuracy: 2)
        XCTAssertGreaterThan(try XCTUnwrap(tile.slide).bounds.minX, 6000)
        view.cell = run.cellRange(at: pos)
        view.selectAll(false)
        XCTAssertEqual(view.selectedText, "last")
    }
    func testRangeCopyAcrossManyEnhancements() throws {
        let doc = try parse(String(repeating: "start $x$ $y$ end\n\n", count: 3000))
        let last = doc.blocks.last!
        XCTAssertEqual(doc.copy(last.range), "start x y end")
        XCTAssertEqual(doc.copy(NSRange(location: last.range.location + 6, length: 3)), "x y")
    }
}

extension RenderingTests {
    @MainActor func testLargeTableCopyAfterClosing() throws {
        let header = "| 编号 | 数据 |\r\n|---|---|\r\n"
        let text = header + String(repeating: "| 0 | 中文🦊 |\r\n", count: 20000) + "| 1 | 结束 |"
        let doc = try parse("# 前言\r\n\r\n" + text + "\r\n\r\n尾声")
        guard case .table(let grid) = doc.blocks[1].kind else { return XCTFail() }
        let view = reader()
        view.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        var prepare: (() -> String)?
        view.onLargeCopy = { prepare = $0 }
        view.onCopy = { _ in XCTFail("Synchronous copy") }
        view.copyTable(grid)
        view.closeDocument()
        let result = try XCTUnwrap(prepare)()
        XCTAssertTrue(result.utf8.elementsEqual(text.utf8))
        XCTAssertEqual(grid.byteCount, text.utf8.count)
    }
    func testUnmatchedMathDoesNotSwallowOtherTokens() throws {
        let prefix = String(repeating: "\\(aaaa", count: 1800)
        let text = prefix + " $y$ 中文\n\n\\(ok\\) and \\[a\\]\n\n\\[ incomplete $z$"
        let doc = try parse(text)
        let result = doc.copy()
        XCTAssertTrue(result.contains(" y 中文"))
        XCTAssertTrue(result.contains("ok and a"))
        XCTAssertTrue(result.hasSuffix("incomplete z"))
        XCTAssertEqual(doc.source.text, text)
    }
}

extension RenderingTests {
    @MainActor func testContinuationAndWordBoundaries() throws {
        let code = String(repeating: "A", count: 1880)
        let doc = try parse("```\n" + code + "\n```")
        let view = reader()
        for source in [false, true] {
            view.show(doc, source: source, style: ReadingStyle(), anchor: nil)
            let parts = view.model.pieces.filter { !source || $0.row == 1 }
            XCTAssertGreaterThan(parts.count, 1)
            XCTAssertTrue(parts.allSatisfy(\.softWrap))
            XCTAssertTrue(parts.allSatisfy { $0.range.length < 1000 })
        }
        let text = String(repeating: "hello there 👩🏽‍💻 e\u{301} and ", count: 490)
        let prose = try parse(text)
        view.show(prose, source: false, style: ReadingStyle(), anchor: nil)
        let segments = view.model.pieces.map { prose.body.substring(with: $0.range) }
        XCTAssertTrue(segments.dropLast().allSatisfy { $0.hasSuffix(" ") })
        XCTAssertEqual(segments.joined(), prose.body as String)
    }
}

extension RenderingTests {
    @MainActor func testLongURLAccessibleHintAndOriginal() throws {
        let url = "https://example.org/" + String(repeating: "🌿", count: 9000)
        let doc = try parse(url)
        let view = reader()
        view.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        let run = try XCTUnwrap(view.tiles[0]?.texts.first)
        let hint = try XCTUnwrap(run.textStorage?.attribute(.toolTip, at: 0, effectiveRange: nil) as? String)
        XCTAssertLessThan(hint.utf8.count, 1024)
        XCTAssertTrue(hint.hasSuffix("…"))
        let action = try XCTUnwrap(run.accessibilityCustomActions()?.first)
        XCTAssertLessThan(action.name.utf16.count, 300)
        XCTAssertEqual(doc.copy(), url)
        guard case .link(let target) = run.spans.first?.style else { return XCTFail() }
        XCTAssertEqual(target.utf8.count, url.utf8.count)
    }
}

extension RenderingTests {
    @MainActor func testZeroFrameRestore() throws {
        let doc = try fixture("C01")
        let view = reader()
        let size = view.frame.size
        view.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        for n in 1...10 {
            view.goToHeading(doc.headings[n * 3].block)
            let saved = try XCTUnwrap(view.visibleAnchor)
            view.setFrameSize(.zero)
            XCTAssertEqual(doc.restore(view.visibleAnchor), doc.restore(saved))
            view.setFrameSize(size)
            let current = try XCTUnwrap(view.visibleAnchor)
            XCTAssertEqual(doc.restore(current), doc.restore(saved))
            XCTAssertEqual(current.y, saved.y, accuracy: 1)
        }
        view.setFrameSize(.zero)
        let pos = doc.blocks[doc.headings[14].block].range.location
        view.show(doc, source: false, style: ReadingStyle(), anchor: doc.anchor(pos), restore: true)
        view.setFrameSize(size)
        XCTAssertEqual(doc.restore(view.visibleAnchor), pos)
    }
    func testSparseHeadingPathAndRepetitiveParagraphs() throws {
        let text = "# 书\n\n## 第一节\n\n相同\n\n段落\n\n相同\n\n## 第二节\n\n相同\n\n段落\n\n相同\n"
        let old = try parse(text)
        let anchor = try XCTUnwrap(old.anchor(old.body.range(of: "段落", options: .backwards).location))
        let inserted = try parse(
            text.replacingOccurrences(of: "## 第二节", with: String(repeating: "前置\n\n", count: 1000) + "## 第二节"))
        XCTAssertEqual(inserted.restore(anchor), inserted.body.range(of: "段落", options: .backwards).location)
        let flat = try parse(String(repeating: "## 重复\n\n", count: 18000) + "尾部")
        let end = try XCTUnwrap(flat.anchor(flat.body.length))
        XCTAssertEqual(end.headings, ["重复-17999"])
        XCTAssertEqual(flat.restore(end), flat.body.length)
        let saved = try JSONEncoder().encode(end)
        let restored = try JSONDecoder().decode(ReaderCore.Anchor.self, from: saved)
        XCTAssertEqual(flat.restore(restored), flat.body.length)
    }
}
