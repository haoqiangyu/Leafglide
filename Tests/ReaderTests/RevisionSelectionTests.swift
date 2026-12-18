import AppKit
import ReaderCore
import XCTest

@testable import ReaderRendering

extension RenderingTests {
    @MainActor func testRevisionHoldIncludesTrackingAndResetsOnReplacement() throws {
        let view = reader()
        defer { view.closeDocument() }
        let doc = try parse("before 🧭")
        view.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        XCTAssertFalse(view.isHoldingRevision)
        view.interacting = true
        XCTAssertTrue(view.isHoldingRevision)
        view.interacting = false
        view.selectAll(true)
        XCTAssertTrue(view.isHoldingRevision)
        view.show(try parse("after"), source: false, style: ReadingStyle(), anchor: nil)
        XCTAssertFalse(view.isHoldingRevision)
        XCTAssertTrue(view.selectedText.isEmpty)
        view.selectAll(true)
        view.closeDocument()
        XCTAssertFalse(view.isHoldingRevision)
    }

    @MainActor func testRevisionHeaderIndependentOfBodyAndValidatedOnReturn() throws {
        let field = "---\r\na: 👩🏽‍💻\r\n---\r\n"
        let doc = try parse(field + "body")
        let header = try XCTUnwrap(doc.frontMatterSource())
        let body = reader()
        let pane = reader()
        defer {
            body.closeDocument()
            pane.closeDocument()
        }
        body.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        pane.show(header, source: true, style: ReadingStyle(), anchor: nil)
        let range = (field as NSString).range(of: "👩🏽‍💻")
        pane.base = NSMaxRange(range)
        pane.focus = range.location
        XCTAssertTrue(pane.isHoldingRevision)
        XCTAssertFalse(body.isHoldingRevision)
        body.selectAll(true)
        let saved = try XCTUnwrap(pane.savedSelection(preserve: false))
        pane.closeDocument()
        XCTAssertTrue(body.isHoldingRevision)
        XCTAssertEqual(body.selectedText, "body")
        let same = try XCTUnwrap(parse(field + "other").frontMatterSource())
        pane.show(same, source: true, style: ReadingStyle(), anchor: nil)
        XCTAssertTrue(pane.restoreSelection(saved, preserve: false, reveal: true))
        XCTAssertEqual(pane.selectedText, "👩🏽‍💻")
        XCTAssertGreaterThan(pane.base, pane.focus)
        let changed = try XCTUnwrap(parse(field.replacingOccurrences(of: "a:", with: "b:")).frontMatterSource())
        pane.show(changed, source: true, style: ReadingStyle(), anchor: nil)
        XCTAssertFalse(pane.restoreSelection(saved, preserve: false, reveal: true))
        XCTAssertFalse(pane.isHoldingRevision)
    }

    @MainActor func testRevisionUnmappableSelectionCanBeRestoredWithoutRewriting() throws {
        let view = reader()
        defer { view.closeDocument() }
        let doc = try parse("left **中🧭** right")
        view.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        view.selectAll(true)
        let original = try XCTUnwrap(view.savedSelection(preserve: false))
        view.show(doc, source: true, style: ReadingStyle(), anchor: nil)
        XCTAssertFalse(view.isHoldingRevision)
        XCTAssertFalse(view.restoreSelection(original, preserve: false))
        view.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        XCTAssertTrue(view.restoreSelection(original, preserve: false))
        XCTAssertEqual(view.selectedText, "left 中🧭 right")
    }
}
