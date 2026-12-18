import AppKit
import ReaderCore
import XCTest

@testable import ReaderRendering

extension RenderingTests {
    func testHistoryLineUsesExactSourceAnchorOnlyInMatchingRevision() throws {
        let doc = try parse("# 中文\r\n\r\n[标题](https://example.org) 👩🏽‍💻\r\n\r\n尾行")
        let raw = ReadingCoordinates(doc, source: true)
        let changed = try parse("前插\n" + doc.source.text)
        for (index, position) in doc.source.lineOffsets.enumerated() {
            let anchor = try XCTUnwrap(raw.anchor(at: position))
            XCTAssertEqual(anchor.sourceLine(in: doc.source), index + 1)
            XCTAssertNil(anchor.sourceLine(in: changed.source))
        }
        XCTAssertNil(doc.anchor(0)?.sourceLine(in: doc.source))
    }

    func testNearestHistoryResultUsesEarlierHitForTiesAcrossPackedPages() {
        let empty: SearchHits = []
        XCTAssertNil(empty.nearest(to: 5))
        let hits = Search.matches(in: String(repeating: "....next", count: 800) as NSString, query: "next")
        XCTAssertEqual(hits.nearest(to: .min), 0)
        XCTAssertEqual(hits.nearest(to: .max), 799)
        XCTAssertEqual(hits.nearest(to: 0), 0)
        XCTAssertEqual(hits.nearest(to: 10000), 799)
        for i in 0..<799 {
            let p = hits[i].location
            XCTAssertEqual(hits.nearest(to: p), i)
            XCTAssertEqual(hits.nearest(to: p + 4), i)
            XCTAssertEqual(hits.nearest(to: p + 5), i + 1)
        }
    }

    @MainActor func testHistoryPressureHandoffExpiresAtNextMainQueuePass() async {
        _ = NSApplication.shared
        let old = RunView.poolSuspended
        RunView.purge()
        RunView.poolSuspended = true
        defer {
            RunView.purge()
            RunView.poolSuspended = old
        }
        let views = (0..<40).map { _ in RunView.acquire() }
        RunView.beginLayout()
        for run in views { run.recycle() }
        RunView.endLayout(jump: true)
        XCTAssertEqual(RunView.pooledCount, 16)
        RunView.beginLayout()
        let taken = RunView.acquire()
        XCTAssertTrue(views.contains { $0 === taken })
        XCTAssertTrue(taken.string.isEmpty)
        taken.recycle()
        RunView.endLayout(jump: true)
        await withCheckedContinuation { done in
            DispatchQueue.main.async { done.resume() }
        }
        XCTAssertEqual(RunView.pooledCount, 0)
    }

    @MainActor func testHistoryRestoresFoldedDetailsAndDeferredReadingPosition() throws {
        let doc = try parse("# Start\n\n<details><summary>More</summary>\n\n## Next\n\nneedle\n\n</details>")
        let view = reader()
        defer { view.closeDocument() }
        view.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        let first = try XCTUnwrap(view.visibleAnchor)
        let hits = Search.matches(in: doc.body, query: "needle")
        view.search(hits, index: 0, jump: true)
        let last = try XCTUnwrap(view.visibleAnchor)
        let open = view.openFolds
        XCTAssertFalse(open.isEmpty)
        let size = view.frame.size
        for hidden in [false, true] {
            if hidden { view.setFrameSize(.zero) }
            XCTAssertEqual(view.restoreHistory(first, folds: []), doc.restore(first))
            XCTAssertTrue(view.openFolds.isEmpty)
            XCTAssertEqual(view.restoreHistory(last, folds: open), hits[0].location)
            if hidden { view.setFrameSize(size) }
            XCTAssertEqual(view.openFolds, open)
            XCTAssertEqual(doc.restore(view.visibleAnchor), hits[0].location)
            XCTAssertEqual(view.visibleAnchor?.navigation, true)
            XCTAssertEqual(view.matches.count, 1)
            XCTAssertNotNil(view.tiles[view.model.index(hits[0].location)])
        }
    }

    @MainActor func testHistoryKeepsSelectionAndRestoresUnwrappedLineInBothModes() throws {
        let line = "needle" + String(repeating: " abcde", count: 90) + " needle"
        let doc = try parse("~~~\n" + line + "\n~~~")
        let view = reader()
        defer { view.closeDocument() }
        for source in [false, true] {
            view.show(doc, source: source, style: ReadingStyle(), anchor: nil, restore: true)
            let coordinates = try XCTUnwrap(view.coordinates)
            let hits = coordinates.matches(query: "needle", chinese: false)
            XCTAssertEqual(hits.count, 2)
            let anchors = try hits.indices.map { i in
                view.search(hits, index: i, jump: true)
                return try XCTUnwrap(view.visibleAnchor)
            }
            view.base = NSMaxRange(hits[0])
            view.focus = hits[0].location
            view.changedSelection()
            for i in [0, 1, 0, 1] {
                let p = view.restoreHistory(anchors[i], folds: [])
                XCTAssertEqual(p, hits[i].location)
                XCTAssertEqual(hits.nearest(to: p), i)
                view.search(hits, index: i, jump: false)
                let tile = try XCTUnwrap(view.tiles[view.model.index(p)])
                let run = try XCTUnwrap(tile.texts.first(where: { NSLocationInRange(p, $0.range) }))
                XCTAssertTrue(run.visibleRect.intersects(run.rect(at: p)))
                XCTAssertEqual(view.selectedText, "needle")
                XCTAssertGreaterThan(view.base, view.focus)
            }
        }
    }

    @MainActor func testHistoryRelocatesAfterEditsAndKeepsKeyboardPosition() throws {
        let doc = try parse("# Title\n\noriginal paragraph\n\n## End\n\ntail")
        let view = reader()
        defer { view.closeDocument() }
        for source in [false, true] {
            view.show(doc, source: source, style: ReadingStyle(), anchor: nil, restore: true)
            view.goToHeading(try XCTUnwrap(doc.headings.last).block)
            let anchor = try XCTUnwrap(view.visibleAnchor)
            let revised = try parse(String(repeating: "new\n\n", count: 1000) + doc.source.text)
            view.show(revised, source: source, style: ReadingStyle(), anchor: nil)
            let pos = view.restoreHistory(anchor, folds: [])
            let text = try XCTUnwrap(view.coordinates?.text)
            XCTAssertEqual(pos, text.range(of: source ? "## End" : "End").location)
            XCTAssertEqual(view.focus, pos)
            XCTAssertEqual(view.base, pos)
            XCTAssertEqual(view.visibleAnchor?.headings.first, revised.headings.last?.id)
        }
    }
}
