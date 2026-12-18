import AppKit
import ReaderCore
import XCTest

@testable import ReaderPreview
@testable import ReaderRendering

extension RenderingTests {
    @MainActor func testTextCheckingDisabledOnReadOnlyRunsAndAfterReuse() throws {
        let view = reader()
        defer { view.closeDocument() }
        let input = NSTextView(usingTextLayoutManager: true)
        let defaults = input.enabledTextCheckingTypes
        let literal = "Leafglide -- text... \"quoted\" isn't corrected."
        let doc = try parse([literal, "one | two\n--- | ---\n\(literal) | ok", "~~~swift\n\(literal)\n~~~"]
            .joined(separator: "\n\n"))
        for source in [false, true, false] {
            view.show(doc, source: source, style: ReadingStyle(), anchor: nil)
            let runs = view.tiles.values.flatMap { $0.texts }
            XCTAssertFalse(runs.isEmpty)
            for run in runs {
                let engine = try XCTUnwrap(run.textLayoutManager?.textContainer?.textView)
                XCTAssertEqual(engine.enabledTextCheckingTypes, 0)
                XCTAssertFalse(engine.isEditable || engine.allowsUndo || engine.isContinuousSpellCheckingEnabled)
                XCTAssertTrue(engine.isSelectable)
            }
            XCTAssertTrue(view.usesTextKit2)
            let first = try XCTUnwrap(view.tiles[0]?.texts.first)
            XCTAssertEqual(first.word(at: 3), NSRange(location: 0, length: 9))
            view.selectAll(true)
            XCTAssertTrue(view.selectedText.contains(literal))
            view.closeDocument()
        }
        XCTAssertEqual(input.enabledTextCheckingTypes, defaults)
        XCTAssertEqual(NSTextView(usingTextLayoutManager: true).enabledTextCheckingTypes, defaults)
    }

    @MainActor func testTextCheckingDoesNotChangeFallbackSourceOrNotices() throws {
        let view = reader()
        defer { view.closeDocument() }
        let doc = try parse("~~~mermaid\njourney\n~~~")
        view.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        let fallback = try XCTUnwrap(view.tiles[0]?.subviews.compactMap { $0 as? SourceNotice }.first)
        XCTAssertEqual(fallback.preview.enabledTextCheckingTypes, 0)
        XCTAssertTrue(fallback.preview.isSelectable)
        XCTAssertFalse(fallback.preview.isEditable)
        XCTAssertTrue(fallback.preview.string.hasPrefix("journey"))
        let credits = ThirdPartyView(chinese: false, url: nil)
        XCTAssertEqual(credits.text.enabledTextCheckingTypes, 0)
        XCTAssertTrue(credits.text.isSelectable)
        XCTAssertFalse(credits.text.isEditable)
        XCTAssertTrue(credits.filter.isEditable)
    }
}

extension QuickLookTests {
    @MainActor func testTextCheckingRemainsDisabledAcrossQuickLookRequests() throws {
        _ = NSApplication.shared
        let preview = LeafglidePreview()
        let view = try body(preview)
        for key in ["C01", "C02", "C01"] {
            show(file(key), in: preview)
            XCTAssertEqual(view.enabledTextCheckingTypes, 0)
            XCTAssertFalse(view.isEditable || view.isContinuousSpellCheckingEnabled)
            XCTAssertTrue(view.isSelectable)
            XCTAssertNotNil(view.textLayoutManager)
            view.setSelectedRange(NSRange(location: 0, length: 1))
            XCTAssertEqual(view.selectedRange().length, 1)
        }
    }
}
