import AppKit
import ReaderCore
import XCTest

@testable import ReaderRendering

extension SearchTests {
    func testSparseMultilingualSearchKeepsEveryOriginalGraphemeRange() {
        let gap = String(repeating: "مرحبا\tかな שלום 中한 1️⃣ 👩🏽‍💻\r\n", count: 340)
        for split in [" ", "\n", "\t", "\r\n", " \u{301}", "\u{0600} ", "　"] {
            let prefix = String(repeating: "ب", count: 1940)
            let text =
                (prefix + split + gap + " Straße e\u{301}clair " + gap + split + "STRASSE Éclair") as NSString
            for term in ["strasse", "ÉCLAIR", "Straße e\u{301}", "שלום 中", "かな", "中한", "🧑🏼‍🚀", "missing"] {
                for exact in [true, false] {
                    let expected = reference(text, term, exact: exact)
                    var first = [NSRange]()
                    let hits = Search.matches(
                        in: text, query: term, exactCase: exact, first: { first.append($0) })
                    XCTAssertEqual(Array(hits), expected, term)
                    XCTAssertEqual(first, Array(expected.prefix(1)))
                }
            }
        }
    }

    func testUnicodeSearchAtWindowEdgesAndShortTails() {
        for length in [1981, 1982, 1983, 1984, 2047, 2048, 4096, 8192, 8193, 16383] {
            for suffix in ["\u{301}", "1️⃣", "K", "ﬃ", "文\u{fe00}", "𝟘"] {
                let line = String(repeating: "ע", count: length) + " " + suffix
                let text = (line + line + " ① １ 1 1\u{200d} " + suffix) as NSString
                for term in [suffix, "1", "K", "ffi", "文", " ①", "\u{301}"] {
                    let hits = Search.matches(in: text, query: term)
                    XCTAssertEqual(Array(hits), reference(text, term, exact: false), "\(length) \(term)")
                }
            }
        }
    }

    func testCancelSearchAcrossWordSeparators() {
        let text = String(repeating: "文書 שלום 世界 👩🏽‍💻 ", count: 10000) as NSString
        var polls = 0
        let result = Search.matches(
            in: text, query: "absent",
            cancelled: {
                polls += 1
                return polls == 10
            })
        XCTAssertTrue(result.isEmpty)
        XCTAssertEqual(polls, 10)
    }
}

extension RenderingTests {
    func testHighlightCacheHasBoundedGeometryAndDistinctKeys() {
        var cache = HighlightCache()
        func key(_ n: Int, _ width: CGFloat = 800, _ length: Int = 2) -> HighlightCache.Key {
            let range = NSRange(location: n, length: 520)
            return .init(
                range: range, width: width, height: 120,
                matches: [NSRange(location: n, length: length)])
        }
        let rects = Array(repeating: NSRect(x: 0, y: 1, width: 3, height: 10), count: 300)
        cache.insert(rects, for: key(0))
        XCTAssertEqual(cache[key(0)], rects)
        XCTAssertNil(cache[key(0, 700)])
        XCTAssertNil(cache[key(0, 800, 1)])
        for n in 1..<300 {
            cache.insert(rects, for: key(n))
            XCTAssertLessThanOrEqual(cache.cost, 8192)
        }
        XCTAssertNil(cache[key(0)])
        XCTAssertEqual(cache[key(299)], rects)
        cache.insert(Array(repeating: .zero, count: 1100), for: key(300))
        XCTAssertNil(cache[key(300)])
    }

    @MainActor func testHighlightCacheRestoresPixelsAndClearsAtLayoutBoundaries() throws {
        let restore = normalRenderingCaches()
        defer { restore() }
        let doc = try parse(String(repeating: "Straße STRASSE e\u{301} É ", count: 5000))
        let v = reader()
        var style = ReadingStyle()
        let window = NSWindow(contentRect: v.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = v.scrollView
        defer {
            v.closeDocument()
            window.contentView = nil
        }
        let hits = Search.matches(in: doc.body, query: "strasse")
        v.show(doc, source: false, style: style, anchor: nil)
        func render() throws -> Data {
            window.display()
            let run = try XCTUnwrap(v.tiles[0]?.texts.first)
            let r = NSRect(x: 0, y: 0, width: 350, height: 32).intersection(run.bounds)
            let image = try XCTUnwrap(run.bitmapImageRepForCachingDisplay(in: r))
            run.cacheDisplay(in: r, to: image)
            return try XCTUnwrap(image.representation(using: .png, properties: [:]))
        }
        let clean = try render()
        v.search(hits, index: 0, jump: true)
        let marked = try render()
        XCTAssertNotEqual(clean, marked)
        XCTAssertGreaterThan(v.highlightCache.cost, 0)
        try fillLayoutBudget()
        XCTAssertEqual(v.highlightCache.cost, 0)
        XCTAssertEqual(try render(), marked)
        v.search(hits, index: hits.count - 1, jump: true)
        window.display()
        XCTAssertNil(v.tiles[0])
        v.search(hits, index: 0, jump: true)
        XCTAssertEqual(try render(), marked)
        for event: DispatchSource.MemoryPressureEvent in [.warning, .critical] {
            Resources.shared.applyPressure(event)
            XCTAssertEqual(v.highlightCache.cost, 0)
            v.search(hits, index: hits.count - 1, jump: true)
            v.search(hits, index: 0, jump: true)
            XCTAssertEqual(try render(), marked)
            XCTAssertEqual(v.highlightCache.cost, 0)
            Resources.shared.applyPressure(.normal)
            v.search(hits, index: hits.count - 1, jump: true)
            v.search(hits, index: 0, jump: true)
            XCTAssertEqual(try render(), marked)
            XCTAssertGreaterThan(v.highlightCache.cost, 0)
        }
        v.search([], index: -1, jump: false)
        XCTAssertEqual(try render(), clean)
        style.size = 22
        v.show(doc, source: false, style: style, anchor: nil)
        XCTAssertEqual(v.highlightCache.cost, 0)
        v.search(hits, index: 0, jump: true)
        _ = try render()
        XCTAssertGreaterThan(v.highlightCache.cost, 0)
        v.show(doc, source: true, style: style, anchor: nil)
        XCTAssertEqual(v.highlightCache.cost, 0)
        v.show(doc, source: false, style: style, anchor: nil)
        v.search(hits, index: 0, jump: true)
        _ = try render()
        XCTAssertGreaterThan(v.highlightCache.cost, 0)
        v.show(try parse("other document"), source: false, style: style, anchor: nil)
        XCTAssertEqual(v.highlightCache.cost, 0)
        v.closeDocument()
        XCTAssertEqual(v.highlightCache.cost, 0)
    }

    @MainActor func testMixedHighlightOnLinksAndInlineCodeInBothThemes() throws {
        let doc = try parse(String(repeating: "[שלום](guide.md) `code` **文字** e\u{301}clair 👩🏽‍💻 ", count: 60))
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
            view.show(doc, source: false, style: style, anchor: nil, restore: true)
            window.display()
            let run = try XCTUnwrap(view.tiles[0]?.texts.first)
            let storage = try XCTUnwrap(run.textStorage)
            let hits = Search.matches(in: doc.body, query: "שלום")
            let code = Search.matches(in: doc.body, query: "code")
            func bitmap(_ rect: NSRect) throws -> Data {
                let b = try XCTUnwrap(run.bitmapImageRepForCachingDisplay(in: rect))
                run.cacheDisplay(in: rect, to: b)
                return try XCTUnwrap(b.representation(using: .png, properties: [:]))
            }
            let target = run.rect(at: hits[0].location)
            let before = try bitmap(target)
            let codeRect = run.rect(at: code[0].location)
            let codeImage = try bitmap(codeRect)
            view.search(hits, index: 0, jump: false)
            XCTAssertEqual(storage, run.original)
            let current = try bitmap(target)
            XCTAssertNotEqual(before, current)
            view.search(hits, index: 1, jump: false)
            XCTAssertNotEqual(try bitmap(target), current)
            XCTAssertEqual(run.rect(at: hits[0].location), target)
            var action = ""
            view.onLink = { action = $0 }
            run.activate(hits[0].location)
            XCTAssertEqual(action, "guide.md")
            view.interacting = true
            view.base = code[0].location
            view.focus = NSMaxRange(code[0])
            view.changedSelection()
            XCTAssertEqual(view.selectedText, "code")
            XCTAssertNotEqual(try bitmap(codeRect), codeImage)
            view.interacting = false
            view.focus = view.base
            view.changedSelection()
            view.search(code, index: 0, jump: false)
            XCTAssertNotEqual(try bitmap(codeRect), codeImage)
            XCTAssertNotEqual(
                storage.attribute(.backgroundColor, at: code[0].location, effectiveRange: nil) as? NSColor,
                style.tint)
            view.search([], index: -1, jump: false)
            XCTAssertEqual(try bitmap(codeRect), codeImage)
            XCTAssertEqual(try bitmap(target), before)
            XCTAssertTrue(view.usesTextKit2)
        }
    }
}
