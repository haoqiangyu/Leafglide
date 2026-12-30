import AppKit
import XCTest

@testable import ReaderCore
@testable import ReaderRendering

private let searchableGraph = "```mermaid\ngraph TD\nA-->SecretNode\n```\n"

extension DocumentTests {
    func testMediaLabelsAndPayloadsAreSearchable() throws {
        let doc = try parse("ƒ before $secretTex$ after\n\n$$z^2$$\n\n" + searchableGraph)
        let read = ReadingCoordinates(doc, source: false)
        let raw = ReadingCoordinates(doc, source: true)
        for secret in ["secretTex", "SecretNode"] {
            XCTAssertEqual(read.matches(query: secret, chinese: true).count, 1)
            XCTAssertEqual(raw.matches(query: secret, chinese: true).count, 1)
        }
        XCTAssertEqual(read.matches(query: "ƒ", chinese: true).map(doc.copy), ["ƒ"])
        XCTAssertEqual(read.matches(query: "公式", chinese: true).map(doc.copy), ["secretTex", "z^2"])
        XCTAssertEqual(read.matches(query: "EQUATION", chinese: false).map(doc.copy), ["secretTex", "z^2"])
        XCTAssertTrue(read.matches(query: "EQUATION", chinese: false, exactCase: true).isEmpty)
        XCTAssertTrue(raw.matches(query: "公式", chinese: true).isEmpty)
        for (label, zh) in [("公式", true), ("equation", false)] {
            let phrase = read.matches(query: "before \(label) after", chinese: zh)
            XCTAssertEqual(phrase.map(doc.copy), ["before secretTex after"])
        }
    }

    func testNodeMatchesMixedWithProseAndNumericFormulas() throws {
        let doc = try parse("登录 42\n\n~~~mermaid\ngraph TD\nA[用户登录]-->B[登录成功]\n~~~\n\n$x_{42}$ 登录")
        let read = ReadingCoordinates(doc, source: false)
        let hits = read.matches(query: "登录", chinese: true)
        XCTAssertEqual(hits.count, 3)
        let graph = try XCTUnwrap(hits.dropFirst().first)
        XCTAssertEqual(graph, doc.objects.first?.0)
        XCTAssertEqual(read.matches(query: "42", chinese: true).count, 2)
        let snippet = try XCTUnwrap(read.excerpt(for: graph, language: .chinese, query: "登录"))
        XCTAssertEqual(snippet.match, "登录")
        XCTAssertTrue(snippet.before.contains("用户"))
    }

    func testAtomicChartCanBeMatchedFromEitherEnd() throws {
        let doc = try parse(searchableGraph + "\n" + searchableGraph)
        for (query, zh) in [
            ("Mermaid 图表", true), ("图", true), ("Mermaid", true),
            ("diagram", false), ("M", false), ("a", false),
        ] {
            var first = [NSRange]()
            let hits = ReadingCoordinates(doc, source: false).matches(
                query: query, chinese: zh, first: { first.append($0) })
            XCTAssertEqual(Array(hits), doc.objects.map(\.0))
            XCTAssertEqual(first, [doc.objects[0].0])
            XCTAssertEqual(hits.map(doc.copy), doc.objects.map(\.1))
        }
    }

    func testMediaSearchWindowsPreserveUnicodeAndCompressedHits() throws {
        let row = "🧭 e\u{301} $x$ a $y$ ƒ 1\n\n"
        let doc = try parse(String(repeating: row, count: 6500))
        let c = ReadingCoordinates(doc, source: false)
        let hits = c.matches(query: "É Equation a equation ƒ", chinese: false)
        XCTAssertEqual(hits.count, 6500)
        XCTAssertTrue(hits.allSatisfy { doc.copy($0) == "e\u{301} x a y ƒ" })
        XCTAssertLessThan(hits.storageBytes, 4096)
        XCTAssertEqual(c.matches(query: "1", chinese: true).count, 6500)
        XCTAssertEqual(c.matches(query: "👩", chinese: true).count, 0)
        XCTAssertEqual(c.matches(query: "1\n🧭", chinese: true).count, 6499)
        var cancelled = false
        let stopped = c.matches(
            query: "公式", chinese: true, first: { _ in cancelled = true },
            cancelled: { cancelled })
        XCTAssertTrue(cancelled)
        XCTAssertTrue(stopped.isEmpty)
    }

    func testLongUnspacedRunKeepsPhraseAcrossWindow() throws {
        let doc = try parse(
            "先 $x$ 后 " + String(repeating: "漢", count: 32758)
                + "AbCdEfGhIjKlMnOp" + String(repeating: "語", count: 65536) + " $z$ 末")
        let c = ReadingCoordinates(doc, source: false)
        XCTAssertEqual(c.matches(query: "abcdefghijklmnop", chinese: false).map(doc.copy), ["AbCdEfGhIjKlMnOp"])
        XCTAssertEqual(c.matches(query: "公式", chinese: true).map(doc.copy), ["x", "z"])
    }

    func testMediaLabelsInsideTableAndFoldedDetails() throws {
        let doc = try parse(
            "| Math | Example |\n| --- | --- |\n| $ab$ | $cd$ |\n\n"
                + "<details><summary>Title</summary>\n\n" + searchableGraph + "\n</details>")
        let read = ReadingCoordinates(doc, source: false)
        XCTAssertEqual(read.matches(query: "公式", chinese: true).map(doc.copy), ["ab", "cd"])
        XCTAssertEqual(read.matches(query: "图表", chinese: true).count, 1)
    }
}

extension RenderingTests {
    @MainActor func testDiagramAndDisplayFormulaHighlightFollowsSearch() throws {
        let doc = try parse("$$z^2$$\n\n" + searchableGraph + "\n" + searchableGraph)
        let view = reader()
        view.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        let c = try XCTUnwrap(view.coordinates)
        let graphs = c.matches(query: "图表", chinese: true)
        XCTAssertEqual(graphs.count, 2)
        for i in [0, 1] {
            view.search(graphs, index: i, jump: true)
            let tile = try XCTUnwrap(view.tiles[view.model.index(graphs[i].location)])
            let mark = try XCTUnwrap(tile.mediaHighlight)
            XCTAssertTrue(mark.current)
            XCTAssertGreaterThan(mark.bounds.height, 10)
            XCTAssertNil(mark.hitTest(.zero))
            XCTAssertEqual(view.tiles.values.filter { $0.mediaHighlight?.current == true }.count, 1)
        }
        let math = c.matches(query: "公式", chinese: true)
        view.search(math, index: 0, jump: true)
        XCTAssertEqual(view.tiles.values.filter { $0.mediaHighlight?.current == true }.count, 1)
        view.search([], index: -1, jump: false)
        XCTAssertTrue(view.tiles.values.allSatisfy { $0.mediaHighlight == nil })
    }
}
