import AppKit
import ReaderCore
import XCTest

@testable import ReaderRendering

extension RenderingTests {
    @MainActor func testScrollToShortFinalSectionReportsLastHeadingWithoutMovingAnchor() throws {
        let tail = "## Earlier\n\nShort paragraph.\n\n## Last\n\nEnd."
        let doc = try parse("# Start\n\n" + String(repeating: "Text.\n\n", count: 160) + tail)
        let previous = doc.headings[1].block
        let last = doc.headings[2].block
        for raw in [false, true] {
            let v = reader()
            defer { v.closeDocument() }
            var block = -1
            var progress = 0.0
            v.onPosition = { _, index, ratio in block = index; progress = ratio }
            v.show(doc, source: raw, style: ReadingStyle(), anchor: nil)
            v.bottom()
            XCTAssertTrue(v.isAtEnd)
            XCTAssertEqual(block, last)
            XCTAssertEqual(progress, 1)
            XCTAssertNil(v.visibleAnchor?.navigation)
            XCTAssertNotNil(v.tiles[v.model.at(v.viewport.minY + 1)])
            let saved = try XCTUnwrap(v.visibleAnchor)
            XCTAssertLessThan(try XCTUnwrap(v.coordinates).restore(saved),
                              raw ? doc.source.utf16(doc.blocks[last].source.lowerBound) : doc.blocks[last].range.location)
            v.move(v.viewport.minY - 12)
            XCTAssertEqual(v.page.frame.height - v.viewport.maxY, 12, accuracy: 1)
            XCTAssertLessThan(progress, 1)
            XCTAssertLessThan(block, last)
            v.move(v.page.frame.height)
            XCTAssertEqual(block, last)
            v.goToHeading(previous)
            XCTAssertTrue(v.isAtEnd)
            XCTAssertEqual(block, previous)
            XCTAssertEqual(v.visibleAnchor?.navigation, true)
            v.bottom()
            XCTAssertEqual(block, last)
            v.show(try parse(tail), source: raw, style: ReadingStyle(), anchor: nil)
            XCTAssertEqual(progress, 0)
            XCTAssertEqual(block, 0)
        }
    }

    @MainActor func testBottomSkipsCollapsedDetailsHeading() throws {
        let body = "# Start\n\n" + String(repeating: "Text.\n\n", count: 80)
            + "## Visible\n\n<details><summary>More</summary>\n\n## Inside\n\nText.\n\n</details>\n\nTail."
        let doc = try parse(body)
        let v = reader()
        defer { v.closeDocument() }
        var block = -1
        v.onPosition = { _, index, _ in block = index }
        v.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        let last = try XCTUnwrap(doc.headings.last)
        let fold = try XCTUnwrap(doc.blocks[last.block].folds.first)
        v.bottom()
        XCTAssertEqual(block, doc.headings[1].block)
        v.toggle(fold)
        v.bottom()
        XCTAssertEqual(block, last.block)
        v.toggle(fold)
        v.bottom()
        XCTAssertEqual(block, doc.headings[1].block)
    }

    @MainActor func testHeadingIdentityAtBottomAndAfterManualScroll() throws {
        let body = (0...75).map { "## 重复标题\n\n自然段 \($0)" }.joined(separator: "\n\n")
        let doc = try parse(body)
        let v = reader()
        var reported = -1
        v.onPosition = { _, block, _ in reported = block }
        v.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        let last = try XCTUnwrap(doc.headings.last)
        for n in [20, 74, 75, 73, 75] {
            let h = doc.headings[n]
            v.goToHeading(h.block)
            let saved = try XCTUnwrap(v.visibleAnchor)
            XCTAssertEqual(saved.headings.first, h.id)
            XCTAssertEqual(saved.navigation, true)
            XCTAssertEqual(doc.restore(saved), doc.blocks[h.block].range.location)
            XCTAssertEqual(reported, h.block)
            let tile = try XCTUnwrap(v.tiles[v.model.index(doc.restore(saved))])
            XCTAssertTrue(v.viewport.intersects(tile.frame))
        }
        let stored = try JSONEncoder().encode(XCTUnwrap(v.visibleAnchor))
        v.closeDocument()
        let anchor = try JSONDecoder().decode(ReaderCore.Anchor.self, from: stored)
        v.show(doc, source: false, style: ReadingStyle(), anchor: anchor)
        v.setFrameSize(NSSize(width: 640, height: 280))
        XCTAssertEqual(reported, last.block)
        XCTAssertEqual(v.visibleAnchor?.headings.first, last.id)
        XCTAssertTrue(try XCTUnwrap(v.tiles[v.model.index(doc.restore(anchor))]).frame.intersects(v.viewport))
        v.move(0)
        XCTAssertEqual(v.visibleAnchor?.headings.first, doc.headings.first?.id)
        XCTAssertNil(v.visibleAnchor?.navigation)
        XCTAssertEqual(reported, 0)
        v.closeDocument()
    }

    @MainActor func testAnchorSurvivesEditsAndModeChanges() throws {
        let filler = String(repeating: "text\n\n", count: 120)
        let text = "# 标题\n\n" + filler + "## **结尾** 👩🏽‍💻\n\n最后一行"
        let v = reader()
        let doc = try parse(text)
        let h = try XCTUnwrap(doc.headings.last)
        let style = ReadingStyle()
        v.show(doc, source: false, style: style, anchor: nil)
        v.goToHeading(h.block)
        for raw in [true, false, true, false] {
            v.show(doc, source: raw, style: style, anchor: v.visibleAnchor)
            XCTAssertEqual(v.visibleAnchor?.headings.first, h.id)
            XCTAssertEqual(doc.restore(v.visibleAnchor), doc.blocks[h.block].range.location)
        }
        let changed = try parse(String(repeating: "新增段落\n\n", count: 1000) + text)
        for version in [changed, doc] {
            let heading = try XCTUnwrap(version.headings.last)
            let old = try XCTUnwrap(v.visibleAnchor)
            v.show(version, source: false, style: style, anchor: old)
            let now = try XCTUnwrap(v.visibleAnchor)
            XCTAssertEqual(now.headings.first, heading.id)
            XCTAssertEqual(version.restore(now), version.blocks[heading.block].range.location)
            XCTAssertLessThanOrEqual(abs(now.y - old.y), 24)
        }
        v.closeDocument()
    }

    @MainActor func testJumpIntoDetailsAndCollapseWithActiveSearchHit() throws {
        let doc = try parse(
            """
            # 开头

            <details><summary>附录</summary>

            ## 隐藏章节

            target

            </details>

            尾声
            """)
        let v = reader()
        let heading = try XCTUnwrap(doc.headings.last)
        let id = try XCTUnwrap(doc.blocks[heading.block].folds.first)
        v.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        XCTAssertFalse(v.openFolds.contains(id))
        v.goToHeading(heading.block)
        XCTAssertTrue(v.openFolds.contains(id))
        XCTAssertEqual(v.visibleAnchor?.headings.first, heading.id)
        v.toggle(id)
        XCTAssertFalse(v.openFolds.contains(id))
        let hits = Search.matches(in: doc.body, query: "target")
        v.search(hits, index: 0, jump: true)
        XCTAssertTrue(v.openFolds.contains(id))
        XCTAssertEqual(doc.restore(v.visibleAnchor), hits[0].location)
        v.toggle(id)
        XCTAssertFalse(v.openFolds.contains(id))
        XCTAssertNil(v.visibleAnchor?.navigation)
        XCTAssertFalse(v.tiles.values.contains { $0.piece.block == heading.block })
        v.closeDocument()
    }

    @MainActor func testLegacyTopAnchorAndDeferredNavigation() throws {
        let doc = try fixture("C01")
        let old = try XCTUnwrap(doc.anchor(0))
        let payload = try JSONEncoder().encode(old)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: payload) as? [String: Any])
        XCTAssertNil(object["navigation"])
        let restored = try JSONDecoder().decode(ReaderCore.Anchor.self, from: payload)
        let v = reader()
        let frame = v.frame
        v.show(doc, source: false, style: ReadingStyle(), anchor: restored)
        XCTAssertNil(v.visibleAnchor?.navigation)
        let h = try XCTUnwrap(doc.headings.last)
        v.setFrameSize(.zero)
        v.goToHeading(h.block)
        XCTAssertEqual(v.visibleAnchor?.headings.first, h.id)
        v.setFrameSize(frame.size)
        XCTAssertEqual(v.visibleAnchor?.headings.first, h.id)
        XCTAssertEqual(doc.restore(v.visibleAnchor), doc.blocks[h.block].range.location)
        v.closeDocument()
    }
}
