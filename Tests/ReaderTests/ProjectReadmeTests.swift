import Foundation
import XCTest

@testable import ReaderCore

extension DocumentTests {
    func testReadmeCommentsDoNotChangeOutlineOrLeakIntoSearch() throws {
        let text = """
            # 介绍 <!-- omit in toc -->

            <div><!-- <img src='bad'>unpublished<a name='hidden'> --><span id='label'>正文</span></div>

            ## 介绍 <!-- 请勿展示 -->

            A<!-- editorial -->B and `<!-- code -->`

            <pre><!-- code --></pre>

            <!-- unclosed
            Keep me
            """
        let d = try parse(text)
        XCTAssertEqual(d.headings.map(\.title), ["介绍", "介绍"])
        XCTAssertEqual(d.headings.map(\.id), ["介绍", "介绍-1"])
        XCTAssertEqual(d.fragmentPosition("介绍-"), d.headingPosition("介绍"))
        XCTAssertEqual(d.fragmentPosition("介绍--1"), d.headingPosition("介绍-1"))
        XCTAssertEqual(d.fragmentPosition("label"), d.body.range(of: "正文").location)
        XCTAssertNil(d.fragmentPosition("hidden"))
        for query in ["unpublished", "editorial", "omit in toc", "请勿展示"] {
            XCTAssertTrue(Search.matches(in: d.body, query: query).isEmpty)
            XCTAssertTrue(d.source.text.contains(query))
        }
        XCTAssertTrue(d.copy().contains("AB and <!-- code -->"))
        XCTAssertTrue(d.copy().contains("<pre><!-- code --></pre>"))
        XCTAssertTrue(d.copy().contains("<!-- unclosed\nKeep me"))
        XCTAssertEqual(d.source.text, text)
        XCTAssertFalse(d.blocks.flatMap(\.spans).contains { if case .image = $0.style { return true }; return false })
    }

    func testReadmeFragmentSpacingMustFollowARealHeading() throws {
        let d = try parse("# Try It 🤗\n\n## Doc-\n\n### Start\n\n## Start <!-- note -->\n\n# Help 🤗\n\n# Help")
        XCTAssertEqual(d.fragmentPosition("try-it"), d.headingPosition("try-it-"))
        XCTAssertNil(d.fragmentPosition("doc"))
        XCTAssertNil(d.fragmentPosition("start-"))
        XCTAssertEqual(d.fragmentPosition("help"), d.headingPosition("help"))
        XCTAssertNotEqual(d.fragmentPosition("help"), d.headingPosition("help-"))
        let html = try parse("# Try It 🤗\n\n<span id='try-it'>named</span>")
        XCTAssertEqual(html.fragmentPosition("try-it"), html.body.range(of: "named").location)
        XCTAssertNil(try parse("<span id='x-'>Y</span>").fragmentPosition("x"))
    }

    func testReadmeEntityOffsetsAndRawHTMLBoundaries() throws {
        for ending in ["\n", "\r\n"] {
            let raw = #"""
                <div><span id="a&amp;b" style="color: red">中文&nbsp;🧭 &copy; A&amp;amp; &unknown; &lt;img src='no'&gt; A1</span>
                &#x1f9ea; &fjlig; &#128512; &NotEqualTilde; \\* A2 $xyz$ &#x754C; A3
                <a href="next.md?a=1&amp;b=2#end">A4</a>
                <img alt="甲 &amp; 乙" src="f&amp;g.png"></img></div>

                <pre>&nbsp; &amp; <span>Example</span></pre>
                """#.replacingOccurrences(of: "\n", with: ending)
            let d = try parse(raw)
            let packet = try SnapshotPacket()
            try packet.encode(d)
            for snapshot in [d, try packet.decode(d.source)] {
                let body = snapshot.copy()
                XCTAssertTrue(body.contains("中文\u{a0}🧭 © A&amp; &unknown; <img src='no'> A1"), body)
                XCTAssertTrue(body.contains("🧪 fj 😀 ≂\u{338}"), body)
                XCTAssertTrue(body.contains("甲 & 乙"))
                XCTAssertTrue(body.contains("<pre>&nbsp; &amp; <span>Example</span></pre>"))
                XCTAssertFalse(body.contains("</img>"))
                XCTAssertFalse(body.contains("style="))
                XCTAssertEqual(snapshot.fragmentPosition("a&b"), 0)
                let spans = snapshot.blocks.flatMap(\.spans)
                XCTAssertEqual(spans.compactMap { if case .image(let v) = $0.style { return v }; return nil }, ["f&g.png"])
                XCTAssertEqual(spans.compactMap { if case .link(let v) = $0.style { return v }; return nil }, ["next.md?a=1&b=2#end"])
                for key in ["A1", "A2", "A3", "A4", "🧭"] {
                    let s = (raw as NSString).range(of: key).location
                    let b = snapshot.body.range(of: key).location
                    XCTAssertEqual(snapshot.sourcePosition(b), s, key)
                    XCTAssertEqual(snapshot.position(sourceOffset: s), b, key)
                }
            }
        }
    }

    func testReadmeWrapperWhitespaceAndLineBreakOption() throws {
        let raw = "<span>\n  <a href='a.md'>链接</a>\n</span>\n<span>\n  <b>文字</b>\n</span>"
        let d = try parse(raw)
        XCTAssertEqual(d.copy().trimmingCharacters(in: .whitespacesAndNewlines), "链接 文字")
        XCTAssertEqual(d.sourcePosition(d.body.range(of: "文字").location), (raw as NSString).range(of: "文字").location)
        let full = try MarkdownAdapter.parse(d.source, preserveBreaks: true)
        XCTAssertTrue(full.copy().contains("链接\n\n\n  文字"))
        XCTAssertEqual(try parse("<center>正文<br>第二行</center>").copy(), "正文\n第二行\n")
    }

    func testReadmeDenseEntitiesHaveBoundedMappingAndCanCancel() throws {
        let raw = "<div>" + String(repeating: "&amp;&#x1f9ea;", count: 60_000) + " END</div>"
        let d = try parse(raw)
        XCTAssertEqual(d.copy(), String(repeating: "&🧪", count: 60_000) + " END\n")
        XCTAssertLessThan(d.blocks[0].mappings.count, 4000)
        XCTAssertEqual(d.sourcePosition(d.body.range(of: "END").location), (raw as NSString).range(of: "END").location)
        var checks = 0
        XCTAssertThrowsError(try MarkdownAdapter.parse(d.source, cancelled: { checks += 1; return checks >= 20 })) {
            XCTAssertTrue($0 is CancellationError)
        }
    }
}

extension DocumentTests {
    func testReadmeRawElementsAcrossParagraphsDoNotActivateContent() throws {
        for tag in ["table", "form", "iframe", "object", "pre", "script", "textarea", "style", "svg", "template"] {
            let raw = "<\(tag)>\n\n# 内部标题\n\n**保持** ![alt](private.png) <img src='file.png'>\n\n" +
                "[链接](page.md) $x$\n\n</\(tag)>"
            let full = "<details><summary>More</summary>\n\n" + raw + "\n\n</details>\n\n# After"
            let doc = try parse(full)
            XCTAssertTrue(doc.copy().contains(raw), tag)
            XCTAssertEqual(doc.headings.map(\.title), ["After"], tag)
            XCTAssertTrue(doc.objects.isEmpty, tag)
            XCTAssertTrue(doc.blocks.allSatisfy { b in
                b.spans.allSatisfy { span in
                    switch span.style {
                    case .image, .link, .math: return false
                    default: return true
                    }
                }
            }, tag)
            let hit = doc.body.range(of: "内部标题")
            XCTAssertEqual(doc.blocks[doc.block(at: hit.location)].folds, [0], tag)
            XCTAssertTrue(doc.blocks.last?.folds.isEmpty == true)
            let preview = try MarkdownAdapter.preview(doc.source, cancelled: { false })
            XCTAssertTrue(preview.copy().contains(raw), tag)
        }
    }

    func testReadmeRawNestedTablesPositionsAndUnmatchedTags() throws {
        let raw = "<TABLE data-s='>'>\n\n# First\n\n<table>inner</table>\n\n<!-- </table> -->\n\n" +
            "**Bold** 中文\n\n</TABLE>\n\n# 最后"
        let document = try parse(raw.replacingOccurrences(of: "\n", with: "\r\n"))
        XCTAssertEqual(document.headings.map(\.title), ["最后"])
        XCTAssertTrue(document.copy().contains("<!-- </table> -->\n\n**Bold** 中文"))
        for word in ["First", "中文", "最后"] {
            let s = (document.source.text as NSString).range(of: word).location
            let b = document.body.range(of: word).location
            XCTAssertEqual(document.sourcePosition(b), s, word)
            XCTAssertEqual(document.position(sourceOffset: s), b, word)
        }
        let open = try parse("<table>\n\n### Valid\n\n```html\n</table>\n```\n\n# Last")
        XCTAssertEqual(open.headings.map(\.title), ["Valid", "Last"])
    }
}

extension DocumentTests {
    func testReadmeHTMLHeadingWithLogoAndNavigation() throws {
        let input = """
            <h1 align="center" id="top">
              <img src="docs/icon.png" width="88" alt=""><br>
              Leafglide
            </h1>

            <p align="center">
              <a href="download">Download</a> ·
              <a href="guide.md">Guide</a>
            </p>

            <h2><strong>Build &amp; run</strong></h2>
            <H3>Details</H3>

            ## Details
            """
        for newline in ["\n", "\r\n"] {
            let raw = input.replacingOccurrences(of: "\n", with: newline)
            let doc = try parse(raw)
            let packet = try SnapshotPacket()
            try packet.encode(doc)
            for d in [doc, try packet.decode(doc.source), try MarkdownAdapter.preview(doc.source, cancelled: { false })] {
                XCTAssertEqual(d.headings.map(\.title), ["Leafglide", "Build & run", "Details", "Details"])
                XCTAssertEqual(d.headings.map(\.level), [1, 2, 3, 2])
                XCTAssertTrue(d.copy().contains("Download · Guide"), d.copy())
                XCTAssertFalse(d.copy().contains("</h1>"))
                XCTAssertEqual(d.blocks.flatMap(\.spans).compactMap {
                    if case .image(let path) = $0.style { return path }; return nil
                }, ["docs/icon.png"])
            }
            for d in [doc, try packet.decode(doc.source)] {
                XCTAssertEqual(d.htmlImageWidth(at: d.body.range(of: "icon.png").location), 88)
            }
            XCTAssertEqual(doc.fragmentPosition("top"), doc.headingPosition("leafglide"))
            for word in ["Leafglide", "Download", "Guide", "Build", "Details"] {
                let offset = (raw as NSString).range(of: word).location
                let rendered = doc.body.range(of: word).location
                XCTAssertEqual(doc.sourcePosition(rendered), offset, word)
                XCTAssertEqual(doc.position(sourceOffset: offset), rendered, word)
            }
        }
    }

    func testReadmeHTMLHeadingDoesNotActivateExamples() throws {
        let raw = "<pre><h1>A</h1></pre>\n\n```html\n<h2>B</h2>\n```\n\n<h6>C</h6>"
        let doc = try parse(raw)
        XCTAssertEqual(doc.headings.map(\.title), ["C"])
        XCTAssertTrue(doc.copy().contains("<h1>A</h1>"))
        XCTAssertTrue(doc.copy().contains("<h2>B</h2>"))
    }
}

extension DocumentTests {
    func testReadmeTranslationsInReaderAndQuickLook() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: root.appendingPathComponent("Resources/Languages.json"))
        let languages = ReaderLanguage.languages(try JSONSerialization.jsonObject(with: data))
        for language in languages {
            let path = language.code == "zh-Hans" ? "README.md" : "docs/README.\(language.code).md"
            let file = root.appendingPathComponent(path)
            let source = try Source(Data(contentsOf: file), url: file)
            for doc in [try MarkdownAdapter.parse(source), try MarkdownAdapter.preview(source, cancelled: { false })] {
                XCTAssertEqual(doc.headings.first?.title, "Leafglide", path)
                XCTAssertEqual(doc.headings.first?.level, 1, path)
                let body = doc.copy()
                XCTAssertFalse(body.contains("<h1") || body.contains("</h1>"), path)
                XCTAssertTrue(body.contains("brew install --cask haoqiangyu/tap/leafglide"), path)
                let pictures = doc.blocks.flatMap(\.spans).compactMap { span -> String? in
                    if case .image(let value) = span.style { return value }
                    return nil
                }
                XCTAssertTrue(pictures.contains { $0.hasSuffix("reading.png") }, path)
            }
        }
    }
}
