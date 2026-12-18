import AppKit
import XCTest

@testable import ReaderCore
@testable import ReaderPreview
@testable import ReaderRendering

extension DocumentTests {
    func testHTMLTargetsInTextTablesAndBlocks() throws {
        let doc = try parse("""
            Header 🐦 <A HREF="#api" title="name='false' >" NAME='api' ID="中文 ?#">#</A> public

            | API | Kind |
            | --- | --- |
            | <a id=route></a>path | <kbd id="key">⌘</kbd> |

            <div id="box"><p id='topic'>Inside</p><a name="end">Closing</a></div>
            """)
        let packet = try SnapshotPacket()
        try packet.encode(doc)
        for d in [doc, try packet.decode(doc.source)] {
            for (fragment, text) in [("api", "#"), ("%E4%B8%AD%E6%96%87%20%3F%23", "#"), ("route", "path"),
                                     ("key", "⌘"), ("box", "Inside"), ("topic", "Inside"), ("end", "Closing")] {
                XCTAssertEqual(d.fragmentPosition(fragment), d.body.range(of: text).location, fragment)
            }
            XCTAssertNil(d.fragmentPosition("false"))
            XCTAssertNil(d.fragmentPosition("API"))
            XCTAssertNil(d.fragmentPosition(":i:box"))
            XCTAssertFalse(d.copy().contains("中文"))
            XCTAssertEqual(d.blocks.flatMap(\.spans).compactMap { span -> String? in
                if case .link(let dest) = span.style { return dest }
                return nil
            }, ["#api"])
        }
    }

    func testHTMLAnchorOnlyLinesAndRealLinks() throws {
        let doc = try parse("""
            <a name="start"></a>

            # Top

            <a name='second'></a>
            <a id='alias'>[Actual](guide.md)</a> <a name='third'>plain</a>

            <a id="four"></a>

            Text
            """)
        XCTAssertEqual(doc.copy(), "Top\nActual plain\nText")
        XCTAssertEqual(doc.blocks.count, 3)
        for (s, p) in [("start", 0), ("second", 4), ("alias", 4), ("third", 11), ("four", 17)] {
            XCTAssertEqual(doc.fragmentPosition(s), p, s)
        }
        XCTAssertEqual(doc.blocks.flatMap(\.spans).compactMap { span -> String? in
            if case .link(let dest) = span.style { return dest }
            return nil
        }, ["guide.md"])
        let preview = try MarkdownAdapter.preview(doc.source) { false }
        XCTAssertEqual(preview.copy(), doc.copy())
        XCTAssertNil(preview.fragmentPosition("alias"))
    }

    func testDuplicateHTMLAnchorsCannotRenameHeadingsOrBreakFootnotes() throws {
        let d = try parse("""
            <a id="heading">One</a> <a name="X">Two</a> <a id="X">Three</a> <a id="X">Four</a>

            # Heading

            # Heading

            <a id="fn-1">Wrong</a> <a id=":fn-1">Other</a> Look[^n]

            [^n]: Definition
            """)
        XCTAssertEqual(d.headings.map(\.id), ["heading", "heading-1"])
        XCTAssertEqual(d.fragmentPosition("heading"), d.body.range(of: "Heading").location)
        XCTAssertEqual(d.fragmentPosition("X"), d.body.range(of: "Three").location)
        XCTAssertEqual(d.fragmentPosition(":fn-1"), d.body.range(of: "Other").location)
        let notes = d.blocks.flatMap(\.spans).filter { if case .footnote = $0.style { return true }; return false }
        XCTAssertEqual(notes.count, 2)
        var trail = FootnoteTrail()
        XCTAssertEqual(trail.follow(try XCTUnwrap(notes.first), in: d), notes.last?.range.location)
        XCTAssertEqual(d.fragmentPosition("fn-1"), notes.last?.range.location)
    }

    func testLiteralAndInertHTMLCannotCreateDestinations() throws {
        let d = try parse("""
            \u{60}<a id="code">\u{60} <!-- <a name='comment'> -->

            <script><a id='hidden'>inside</a></script>

            <div title="id='other'"><iframe><a name='frame'></a></iframe></div>

            <a NAME="case" NAME="bad">Visible</a>
            """)
        for name in ["code", "comment", "hidden", "other", "frame", "bad"] {
            XCTAssertNil(d.fragmentPosition(name), name)
        }
        XCTAssertEqual(d.fragmentPosition("case"), d.body.range(of: "Visible").location)
    }

    func testLongAndPercentEncodedHTMLFragments() throws {
        let long = String(repeating: "组合", count: 20_000)
        let d = try parse("前文 <a name='\(long)'>长名</a> <a id='a%23'>字面值</a> <a id='a#'>井号</a>")
        XCTAssertEqual(d.fragmentPosition(long), d.body.range(of: "长名").location)
        XCTAssertEqual(d.fragmentPosition("a%2523"), d.body.range(of: "字面值").location)
        XCTAssertEqual(d.fragmentPosition("a%23"), d.body.range(of: "井号").location)
        XCTAssertTrue(d.targets.keys.allSatisfy { $0.utf8.count <= HeadingSlug.maxID })
    }

    func testLocalPathSeparatesQueryFromFragmentAndEncodedFilename() throws {
        let s = "../中文%20%25%23%3F.md?plain=1#API?field"
        XCTAssertEqual(Paths.resolve(s, relativeTo: path)?.path, "/tmp/中文 %#?.md")
        XCTAssertEqual(Paths.fragment(s), "API?field")
        XCTAssertEqual(Paths.resolve("?v=2#note", relativeTo: path), path)
        let web = "https://example.invalid/a?q=1&v=2#note"
        XCTAssertEqual(Paths.resolve(web, relativeTo: path)?.absoluteString, web)
        XCTAssertNil(Paths.resolve("file:///tmp/other.md?raw=true", relativeTo: path))
        XCTAssertNil(Paths.resolve("//example.invalid/a?raw=true", relativeTo: path))
    }
}

extension RenderingTests {
    @MainActor func testHTMLDestinationOpensOnlyItsAncestors() throws {
        let d = try parse("""
            <details><summary>Other</summary>hidden</details>
            <details id="outer"><summary id="summary">Start</summary><details><summary>Inner</summary><a name="api"></a>目标</details></details>
            """)
        let view = reader()
        defer { view.closeDocument() }
        view.show(d, source: false, style: ReadingStyle(), anchor: nil)
        XCTAssertEqual(d.fragmentPosition("summary"), d.body.range(of: "Start").location)
        let p = try XCTUnwrap(d.fragmentPosition("api"))
        XCTAssertEqual(p, d.body.range(of: "目标").location)
        XCTAssertTrue(view.openFolds.isEmpty)
        view.jump(to: p)
        XCTAssertEqual(view.openFolds, [1, 2])
        XCTAssertEqual(d.restore(try XCTUnwrap(view.visibleAnchor)), p)
        _ = view.restoreHistory(nil, folds: [])
        XCTAssertTrue(view.openFolds.isEmpty)
    }
}

extension QuickLookTests {
    func testLocalImageWithRepositoryQuery() throws {
        var preview = PreviewImages(document: file("C01"))
        guard case .thumbnail = preview.item("good.png?raw=true#preview") else { return XCTFail() }
        guard case .remote = preview.item("https://example.invalid/good.png?raw=true") else { return XCTFail() }
        XCTAssertEqual(preview.probes, 1)
    }
}

extension DocumentTests {
    func testHTMLAPIFormattingKeepsVisibleTextAndCharacterOffsets() throws {
        let raw = """
            [Jump](#curve)

            <a name="curve" href="#curve">#</a> <i>line</i>.<B id="method">curve</B>(<em>value</em>)

            <div><strong>一<em>二</em></strong> <del>old</del> <s>gone</s></div>
            """
        let d = try parse(raw)
        for doc in [d, try MarkdownAdapter.preview(d.source, cancelled: { false })] {
            XCTAssertEqual(doc.copy(), "Jump\n# line.curve(value)\n一二 old gone\n")
            let spans = doc.blocks.flatMap(\.spans)
            func labels(_ style: (Style) -> Bool) -> [String] {
                spans.filter { style($0.style) }.map { doc.body.substring(with: $0.range) }
            }
            XCTAssertEqual(labels { if case .strong = $0 { return true }; return false }, ["curve", "一二"])
            XCTAssertEqual(labels { if case .italic = $0 { return true }; return false }, ["line", "value", "二"])
            XCTAssertEqual(labels { if case .strike = $0 { return true }; return false }, ["old", "gone"])
            XCTAssertEqual(Search.matches(in: doc.body, query: "line.curve").count, 1)
        }
        let method = try XCTUnwrap(d.fragmentPosition("method"))
        XCTAssertEqual(d.sourcePosition(method), (raw as NSString).range(of: "curve</B>").location)
        XCTAssertEqual(d.position(sourceOffset: d.sourcePosition(method + 1)), method + 1)
    }

    func testInlineHTMLStylingIsInertInExamplesAndLimitedInDepth() throws {
        let raw = """
            \u{60}<b>literal</b>\u{60}

            <script><em id='bad'>example</em></script>

            ~~~html
            <strong id='hidden'>code</strong>
            ~~~

            </i>
            """
        let d = try parse(raw)
        for text in ["<b>literal</b>", "<em id='bad'>example</em>", "<strong id='hidden'>code</strong>", "</i>"] {
            XCTAssertTrue(d.copy().contains(text))
        }
        XCTAssertNil(d.fragmentPosition("bad"))
        XCTAssertNil(d.fragmentPosition("hidden"))
        XCTAssertThrowsError(try parse("<div>" + String(repeating: "<strong>", count: 81) + "text</div>"))
    }
}
