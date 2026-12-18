import AppKit
import XCTest

@testable import ReaderCore
@testable import ReaderRendering

extension DocumentTests {
    func testCopyUTF8MatchesPlainTextAcrossObjectAndUnicodeBoundaries() throws {
        let doc = try parse(
            "\u{feff}中👩🏽‍💻 e\u{301} $x+1$ \r\n\r\n```mermaid\r\ngraph TD;A-->B\r\n```\r\n\r\n![叶](img.png) $y$")
        XCTAssertGreaterThanOrEqual(doc.objects.count, 2)
        for start in 0...doc.body.length {
            for end in start...doc.body.length {
                let range = NSRange(location: start, length: end - start)
                XCTAssertEqual(doc.copyUTF8(range), Data(doc.copy(range).utf8), "\(range)")
            }
        }
    }

    func testCopyUTF8StreamingCancellationAndSurrogateAtChunkLimit() throws {
        for raw in [
            String(repeating: "x", count: 65535) + "🌱" + String(repeating: "叶子", count: 50000),
            String(repeating: "$x$ ", count: 1500),
        ] {
            let doc = try parse(raw)
            let range = NSRange(location: 0, length: doc.body.length)
            XCTAssertEqual(doc.copyUTF8(range), Data(doc.copy().utf8))
            var polls = 0
            XCTAssertNil(doc.copyUTF8(range) {
                polls += 1
                return polls >= 3
            })
        }
    }
}

extension RenderingTests {
    @MainActor func testLargeSelectAllKeepsGlyphStorageAcrossThemesAndModes() throws {
        let doc = try parse(String(repeating: "正文 **加粗** abc אבג `value` 0123 👩🏽‍💻\n\n", count: 500))
        let view = reader()
        let window = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = view.scrollView
        defer {
            view.closeDocument()
            window.contentView = nil
        }
        for dark in [false, true] {
            var style = ReadingStyle()
            style.dark = dark
            for source in [false, true] {
                view.show(doc, source: source, style: style, anchor: nil, restore: true)
                window.display()
                let run = try XCTUnwrap(view.tiles[0]?.texts.first)
                let storage = try XCTUnwrap(run.textStorage)
                let before = NSAttributedString(attributedString: storage)
                func paths() -> Int {
                    window.display()
                    CATransaction.flush()
                    return run.subviews.flatMap { $0.layer?.sublayers ?? [] }
                        .compactMap { ($0 as? CAShapeLayer)?.path }.filter { !$0.isEmpty }.count
                }
                XCTAssertEqual(paths(), 0)
                view.selectAll(true)
                XCTAssertGreaterThan(paths(), 0)
                XCTAssertEqual(storage, before)
                XCTAssertEqual(view.selectedText, source ? doc.source.text : doc.copy())
                view.focus = view.base
                view.changedSelection()
                XCTAssertEqual(paths(), 0)
                XCTAssertEqual(storage, before)
            }
        }
    }
}
