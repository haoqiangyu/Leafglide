import AppKit
import XCTest

@testable import ReaderCore
@testable import ReaderRendering

extension RenderingTests {
    @MainActor func testFormulaDensityLimitsViewportWorkAndKeepsEveryCharacter() throws {
        let source = (0..<450).map { "$\\frac{a_{\($0)}}{b_{\($0)}}$ 👩🏽‍💻 " }.joined() + "终"
        for prefix in ["", "# ", "> ", "1. "] {
            let doc = try parse(prefix + source)
            let view = reader()
            defer { view.closeDocument() }
            view.show(doc, source: false, style: ReadingStyle(), anchor: nil)
            let pieces = view.model.pieces
            XCTAssertEqual(doc.objects.count, 450)
            XCTAssertGreaterThan(pieces.count, 50)
            var start = 0
            for piece in pieces {
                XCTAssertEqual(piece.range.location, start)
                XCTAssertGreaterThan(piece.range.length, 0)
                XCTAssertEqual(doc.body.rangeOfComposedCharacterSequences(for: piece.range), piece.range)
                start = NSMaxRange(piece.range)
                let spans = doc.blocks[piece.block].visibleSpans(in: piece.range)
                let count = spans.filter {
                    if case .math = $0.style { return true }
                    return false
                }.count
                XCTAssertLessThanOrEqual(count, 8)
            }
            XCTAssertEqual(start, doc.body.length)
            for j in [0, 224, 449] {
                let (target, tex) = doc.objects[j]
                view.jump(to: target.location, flash: false)
                let tile = try XCTUnwrap(view.tiles[view.model.index(target.location)])
                let text = try XCTUnwrap(tile.texts.first)
                XCTAssertEqual(text.formula(at: target.location), tex)
                let rect = text.convert(text.rect(at: target.location), to: view.page)
                XCTAssertTrue(rect.intersects(view.viewport))
                XCTAssertTrue(text.accessibilityLabel()?.contains(tex) == true)
                XCTAssertLessThan(view.tiles.count, 40)
                XCTAssertTrue(view.usesTextKit2)
            }
            view.selectAll(true)
            XCTAssertEqual(view.selectedText, doc.copy())
        }
    }

    @MainActor func testFormulaDensityCopyUsesOriginalParagraphAfterReuse() throws {
        let terms = (0..<1600).map { "x_{\($0)}" }
        let raw = "$before$\n\n" + terms.map { "$\($0)$" }.joined(separator: " 和 ") + "\n\n$after$"
        let doc = try parse(raw)
        let view = reader()
        defer { view.closeDocument() }
        view.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        let mid = doc.objects[876].0.location
        view.jump(to: mid, flash: false)
        let run = try XCTUnwrap(view.tiles[view.model.index(mid)]?.texts.first)
        XCTAssertLessThan(run.spans.count, 64)
        var pending: (() -> String)?
        view.onLargeCopy = { pending = $0 }
        view.onCopy = { _ in XCTFail("Large formula paragraph copied synchronously") }
        run.copyTeX()
        view.show(try parse("New $y$"), source: false, style: ReadingStyle(), anchor: nil)
        XCTAssertEqual(try XCTUnwrap(pending)(), terms.joined(separator: "\n"))
    }

    @MainActor func testFormulaDensitySearchThroughThemeAndWidthChanges() throws {
        let source = String(repeating: "文 $x$ $x^2$ e\u{301} ![图](p.png) $y$ ", count: 150)
        let doc = try parse(source)
        let view = reader()
        defer { view.closeDocument() }
        let c = ReadingCoordinates(doc, source: false)
        let hits = c.matches(query: "公式", chinese: true)
        XCTAssertEqual(hits.count, 450)
        for width: CGFloat in [400, 1200] {
            var style = ReadingStyle()
            style.size = width == 400 ? 20 : 16
            style.dark = width == 400
            view.setFrameSize(NSSize(width: width, height: 650))
            view.show(doc, source: false, style: style, anchor: nil, restore: true)
            view.search(hits, index: 311, jump: true)
            let p = hits[311].location
            let text = try XCTUnwrap(view.tiles[view.model.index(p)]?.texts.first)
            XCTAssertEqual(text.formula(at: p), "y")
            XCTAssertEqual(doc.copy(hits[311]), "y")
            XCTAssertTrue(text.convert(text.rect(at: p), to: view.page).intersects(view.viewport))
            XCTAssertEqual(
                view.model.pieces.map { doc.body.substring(with: $0.range) }.joined(), doc.body as String)
        }
    }

    @MainActor func testFormulaDensityCopyInOneCell() throws {
        let doc = try parse("| A | B |\n| --- | --- |\n| $x$ $y$ | $z$ |")
        let view = reader()
        defer { view.closeDocument() }
        view.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        let p = try XCTUnwrap(doc.objects.first?.0.location)
        let row = try XCTUnwrap(view.tiles[view.model.index(p)])
        let cell = try XCTUnwrap(row.texts.first { NSLocationInRange(p, $0.range) })
        var copied: String?
        view.onCopy = { copied = $0 }
        cell.copyTeX()
        XCTAssertEqual(copied, "x\ny")
    }
}

extension RenderingTests {
    @MainActor func testFormulaDensityReuseRequiresTheSameTeXAndSurroundingText() throws {
        let raw =
            String(repeating: "$x$ ", count: 100)
            + String(repeating: "$y$ ", count: 100) + String(repeating: "$x$!", count: 100)
        let doc = try parse(raw)
        let view = reader()
        view.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        defer { view.closeDocument() }
        let block = doc.blocks[0]
        let run = try XCTUnwrap(view.tiles[0]?.texts.first)
        func rebind(_ i: Int) -> Bool {
            let next = view.model.pieces[view.model.index(doc.objects[i].0.location)].range
            return run.moveIdenticalText(to: next, spans: block.visibleSpans(in: next))
        }
        XCTAssertTrue(rebind(60))
        let p = run.range.location
        XCTAssertFalse(rebind(150))
        XCTAssertFalse(rebind(250))
        XCTAssertEqual(run.range.location, p)
        XCTAssertEqual(run.formula(at: p), "x")
        var copied = ""
        view.onCopy = { copied = $0 }
        var zoomed = false
        view.onImage = { _ in zoomed = true }
        run.activate(p)
        XCTAssertTrue(zoomed)
        XCTAssertEqual(copied, "")
        XCTAssertEqual(run.accessibilityLabel(), doc.copy(run.range))
        view.selectAll(true)
        XCTAssertFalse(rebind(30))
    }

    @MainActor func testFormulaDensityFailedExpressionsKeepSourceAndRecover() throws {
        let invalid = #"\unknown{x}"#
        let doc = try parse(String(repeating: "$\(invalid)$ ", count: 650) + "\n\nValid $x^2$ after")
        let view = reader()
        view.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        defer { view.closeDocument() }
        XCTAssertEqual(doc.objects.count, 651)
        let tile = try XCTUnwrap(view.tiles[0])
        let messages = tile.subviews.compactMap { $0 as? SourceNotice }
        XCTAssertEqual(messages.count, 1)
        let errors = try XCTUnwrap(messages.first).preview.string.components(separatedBy: "\n")
        XCTAssertTrue(errors.allSatisfy { $0 == invalid })
        XCTAssertEqual(errors.count, tile.texts.flatMap(\.spans).count)
        XCTAssertLessThan(errors.count, 20)
        XCTAssertEqual(doc.copy(doc.objects[210].0), invalid)
        let target = try XCTUnwrap(doc.objects.last?.0.location)
        view.jump(to: target, flash: false)
        let text = try XCTUnwrap(view.tiles[view.model.index(target)]?.texts.first)
        XCTAssertEqual(text.formula(at: target), "x^2")
        XCTAssertNotNil(
            text.original.attribute(.attachment, at: target - text.range.location, effectiveRange: nil))
    }

    @MainActor func testFormulaDensityVectorOutputSurvivesCacheReuse() throws {
        let resources = Resources()
        for dark in [false, true] {
            var style = ReadingStyle()
            style.dark = dark
            let tex = #"\frac{\sqrt{x_i^2+1}}{y_i+1}"#
            let formula = try XCTUnwrap(resources.formula(tex, style, false))
            let image = formula.image
            XCTAssertEqual(image.cacheMode, .never)
            let initial = try XCTUnwrap(image.tiffRepresentation)
            let rep = try XCTUnwrap(NSBitmapImageRep(data: initial))
            var ink = 0
            for y in 0..<rep.pixelsHigh {
                for x in 0..<rep.pixelsWide {
                    if let color = rep.colorAt(x: x, y: y), color.alphaComponent > 0.5 { ink += 1 }
                }
            }
            XCTAssertGreaterThan(ink, 10)
            let next = try XCTUnwrap(resources.formula(tex, style, false))
            XCTAssertTrue(formula === next)
            XCTAssertEqual(next.image.cacheMode, .default)
            XCTAssertEqual(initial, next.image.tiffRepresentation)
            XCTAssertTrue(resources.formula(tex, style, true) !== next)
        }
    }
}

extension RenderingTests {
    @MainActor func testFormulaDensityClearsRetiredSurfacesAfterHeavyMath() throws {
        let restore = normalRenderingCaches()
        defer { restore() }
        let resources = Resources()
        let style = ReadingStyle()
        XCTAssertFalse(resources.clearMedia())
        XCTAssertNotNil(resources.formula("x", style, false))
        XCTAssertFalse(resources.clearMedia())
        let term = String(repeating: "x+", count: 36)
        for i in 0..<12 {
            XCTAssertNotNil(resources.formula(term + "y_{\(i)}", style, false))
        }
        XCTAssertTrue(resources.clearMedia())
        XCTAssertFalse(resources.clearMedia())

        RunView.purge()
        let doc = try parse("普通段落\n\n表达式 $x^2$")
        let view = reader()
        view.show(doc, source: false, style: style, anchor: nil)
        defer {
            view.closeDocument()
            RunView.purge()
        }
        let formula = try XCTUnwrap(view.tiles[1]?.texts.first)
        RunView.trim()
        XCTAssertEqual(formula.formula(at: doc.objects[0].0.location), "x^2")
        let ordinary = try XCTUnwrap(view.tiles[0]?.texts.first)
        view.closeDocument()
        RunView.trim()
        let next = [RunView.acquire(), RunView.acquire()]
        XCTAssertTrue(next.contains { $0 === ordinary })
        XCTAssertTrue(next.contains { $0 === formula })
        XCTAssertTrue(next.allSatisfy { $0.string.isEmpty && $0.original.length == 0 && $0.spans.isEmpty })
    }
}

extension RenderingTests {
    @MainActor func testLargeFormulaPreviewIsBoundedAndKeepsSourceActions() throws {
        let body = String(repeating: "a+b ", count: 120_000) + "z"
        for (prefix, suffix) in [("前🧭 $", "$ 后"), ("$$", "$$")] {
            let doc = try parse(prefix + body + suffix)
            let view = reader()
            defer { view.closeDocument() }
            var copied: (() -> String)?
            var shown = -1
            view.onCopy = { _ in XCTFail("Expected background copy") }
            view.onLargeCopy = { copied = $0 }
            view.onShowFormula = { shown = $0 }
            var style = ReadingStyle()
            style.chinese = false
            view.show(doc, source: false, style: style, anchor: nil)
            let tile = try XCTUnwrap(view.tiles[0])
            let box = try XCTUnwrap(tile.subviews.compactMap { $0 as? SourceNotice }.first)
            let label = box.preview
            XCTAssertLessThan(label.string.utf8.count, 1024)
            XCTAssertTrue(label.string.hasSuffix("…"))
            let range = try XCTUnwrap(doc.objects.first?.0)
            let buttons = box.subviews.compactMap { $0 as? ReadingAction }
            XCTAssertEqual(buttons.count, 2)
            for button in buttons {
                XCTAssertTrue(box.bounds.contains(button.frame))
                XCTAssertTrue(button.accessibilityPerformPress())
            }
            XCTAssertEqual(shown, range.location)
            XCTAssertEqual(doc.sourcePosition(shown), prefix == "$$" ? 0 : ("前🧭 " as NSString).length)
            XCTAssertTrue(copied?().utf8.elementsEqual(body.utf8) == true)
            if prefix != "$$" {
                let run = try XCTUnwrap(tile.texts.first)
                let hint = run.original.attribute(.toolTip, at: shown, effectiveRange: nil) as? String
                XCTAssertEqual(hint, label.string)
                XCTAssertEqual(run.accessibilityLabel(), "前🧭 " + label.string + " 后")
                copied = nil
                shown = -1
                run.activate(range.location)
                XCTAssertNil(copied)
                XCTAssertEqual(shown, range.location)
            }
            let ax = view.page.documentElement
            ax.setAccessibilitySelectedTextRange(range)
            shown = -1
            let actions = try XCTUnwrap(ax.accessibilityCustomActions())
            XCTAssertEqual(actions.first { $0.name == "View full formula source" }?.handler?(), true)
            XCTAssertEqual(shown, range.location)
            view.closeDocument()
            XCTAssertEqual(actions.first { $0.name == "View full formula source" }?.handler?(), false)
        }
    }
}
