import AppKit
import XCTest

@testable import ReaderCore
@testable import ReaderRendering

extension RenderingTests {
    @MainActor func testFragmentHintsAndCursorGeometryOnReuse() throws {
        let view = reader()
        defer { view.closeDocument() }
        let doc = try parse("[one](guide.md)[二](second.md) $x^2$[^1]\n\nplain text\n\n[^1]: note")
        view.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        let run = try XCTUnwrap(view.tiles[0]?.texts.first)
        XCTAssertTrue(run.linkRegions.isEmpty)
        XCTAssertFalse(run.mouseDownCanMoveWindow)
        XCTAssertTrue(run.clipsToBounds)
        let hints = run.hints
        let tips = hints.map { hint in
            run.view(
                run, stringForToolTip: hint.tag, point: NSPoint(x: hint.rect.midX, y: hint.rect.midY),
                userData: nil)
        }
        XCTAssertEqual(Array(tips.prefix(3)), ["one\n→ guide.md", "二\n→ second.md", "放大公式\nx^2"])
        XCTAssertEqual(Set(tips).count, 4, "\(tips)")
        XCTAssertEqual(hints.count, 4)
        XCTAssertFalse(tips.contains(""))
        XCTAssertTrue(hints.allSatisfy { run.bounds.contains($0.rect) && !$0.rect.isEmpty })
        XCTAssertEqual(Set(hints.map(\.tag)).count, hints.count)
        XCTAssertEqual(run.accessibilityValue() as? String, doc.copy(run.range))
        let plain = view.model.pieces[view.model.index(doc.body.range(of: "plain text").location)]
        run.configure(view, plain, plain.range, run.frame.width)
        XCTAssertTrue(run.hints.isEmpty)
        XCTAssertEqual(run.accessibilityValue() as? String, run.string)
        for hint in hints {
            XCTAssertEqual(run.view(run, stringForToolTip: hint.tag, point: .zero, userData: nil), "")
        }
    }

    @MainActor func testFormulaInkInDirectFragmentDrawing() throws {
        let view = reader()
        let window = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = view.scrollView
        defer {
            view.closeDocument()
            window.contentView = nil
        }
        let doc = try parse("before $\\frac{a+b}{c}$ after")
        for dark in [false, true] {
            var style = ReadingStyle()
            style.dark = dark
            view.show(doc, source: false, style: style, anchor: nil, restore: true)
            window.display()
            let run = try XCTUnwrap(view.tiles[0]?.texts.first)
            let span = try XCTUnwrap(doc.objects.first).0
            let rect = run.rect(at: span.location).insetBy(dx: 2, dy: 2)
            XCTAssertGreaterThan(rect.width, 4)
            let bitmap = try XCTUnwrap(run.bitmapImageRepForCachingDisplay(in: rect))
            run.cacheDisplay(in: rect, to: bitmap)
            var pixels = 0
            for y in 0..<bitmap.pixelsHigh {
                for x in 0..<bitmap.pixelsWide {
                    if let color = bitmap.colorAt(x: x, y: y), color.alphaComponent > 0.3 {
                        pixels += 1
                    }
                }
            }
            XCTAssertGreaterThan(pixels, 10)
            XCTAssertLessThan(pixels, bitmap.pixelsWide * bitmap.pixelsHigh)
        }
    }
}
