import AppKit
import ReaderCore
import XCTest

@testable import ReaderRendering

extension RenderingTests {
    func testDiagramCacheUsesExactCodeAndAppearance() {
        var style = ReadingStyle()
        let code = "flowchart LR\nA[é] --> B"
        let initial = Mermaid.cacheKey(code, style, 800, 2)
        XCTAssertNotEqual(initial, Mermaid.cacheKey(code + " ", style, 800, 2))
        XCTAssertNotEqual(initial, Mermaid.cacheKey(code.decomposedStringWithCanonicalMapping, style, 800, 2))
        XCTAssertNotEqual(initial, Mermaid.cacheKey(code, style, 800, 1))
        XCTAssertNotEqual(initial, Mermaid.cacheKey(code, style, 801, 2))
        style.remote.toggle()
        XCTAssertEqual(initial, Mermaid.cacheKey(code, style, 800, 2))
        style.size += 2
        XCTAssertNotEqual(initial, Mermaid.cacheKey(code, style, 800, 2))
        style.size -= 2
        style.font = "Georgia"
        XCTAssertNotEqual(initial, Mermaid.cacheKey(code, style, 800, 2))
        style.font = ""
        style.dark.toggle()
        XCTAssertNotEqual(initial, Mermaid.cacheKey(code, style, 800, 2))
        XCTAssertFalse(initial.contains("flowchart"))
    }

    @MainActor func testTwoInlineFormulaLabelsAndPositions() throws {
        let doc = try parse(#"First $a^2$ and \(\frac{x}{y}\) end"#)
        let view = reader()
        view.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        defer { view.closeDocument() }
        let run = try XCTUnwrap(view.tiles[0]?.texts.first)
        XCTAssertEqual(run.accessibilityLabel(), #"First a^2 and \frac{x}{y} end"#)
        var values = [String]()
        view.onCopy = { values.append($0) }
        var enlarged = 0
        view.onImage = { _ in enlarged += 1 }
        var count = 0
        run.original.enumerateAttribute(.attachment, in: NSRange(location: 0, length: run.original.length)) {
            obj, range, _ in
            guard let a = obj as? NSTextAttachment else { return }
            count += 1
            XCTAssertNotNil(a.image)
            XCTAssertGreaterThan(a.bounds.height, 0)
            XCTAssertLessThanOrEqual(a.bounds.minY, 0)
            XCTAssertGreaterThanOrEqual(run.frame.height, a.bounds.height)
            let index = run.range.location + range.location
            XCTAssertEqual(run.formula(at: index), run.formula(at: index + 1))
            run.activate(index)
        }
        XCTAssertEqual(count, 2)
        XCTAssertEqual(enlarged, 2)
        XCTAssertTrue(values.isEmpty)
        XCTAssertNil(run.formula(at: 0))
        run.copyTeX()
        XCTAssertEqual(values.last, "a^2\n\\frac{x}{y}")
        XCTAssertEqual(doc.copy(), run.accessibilityLabel())
        XCTAssertTrue(view.usesTextKit2)
    }

    @MainActor func testDisplayAndInlineMathAccessibilitySurviveReflow() throws {
        let doc = try parse("# 结果 $x$ 与 $y$\n\n\\[\\sqrt{x}\\]\n\n$$\\sum_{i=1}^n i$$\n\n$5 and $10\n\n`$z$`")
        let view = reader()
        for dark in [false, true] {
            var s = ReadingStyle()
            s.dark = dark
            s.size = dark ? 22 : 16
            view.show(doc, source: false, style: s, anchor: nil, restore: true)
            let labels = view.tiles.values.flatMap(\.texts).compactMap { $0.accessibilityLabel() }
            XCTAssertTrue(labels.contains("标题 1 · 结果 x 与 y"), "\(labels)")
            XCTAssertTrue(labels.contains(#"\sqrt{x}"#))
            XCTAssertTrue(labels.contains(#"\sum_{i=1}^n i"#))
            XCTAssertTrue(doc.copy().contains("$5 and $10"))
            XCTAssertTrue(doc.copy().contains("$z$"))
        }
        view.closeDocument()
    }

    @MainActor func testZoomInlineExpressionPreservesWidthAndCopy() throws {
        let tex = String(repeating: "x+", count: 100) + "y"
        let doc = try parse("Before $" + tex + "$ after")
        let view = reader()
        defer { view.closeDocument() }
        view.setFrameSize(NSSize(width: 400, height: 500))
        let style = ReadingStyle()
        view.show(doc, source: false, style: style, anchor: nil)
        let run = try XCTUnwrap(view.tiles[0]?.texts.first)
        let attachment = try XCTUnwrap(
            run.original.attribute(.attachment, at: 7, effectiveRange: nil) as? NSTextAttachment)
        let preview = try XCTUnwrap(run.formulaPreview(tex))
        let original = try XCTUnwrap(attachment.image)
        XCTAssertGreaterThan(original.size.width, view.frame.width)
        XCTAssertLessThan(attachment.bounds.width, view.frame.width)
        XCTAssertEqual(preview.size.width, original.size.width + 48)
        XCTAssertNotNil(preview.tiffRepresentation)
        XCTAssertEqual(doc.copy(), "Before " + tex + " after")
        XCTAssertNil(run.formulaPreview(#"\unknown{}"#))
    }
}
