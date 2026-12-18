import XCTest

@testable import ReaderCore

extension DocumentTests {
    func testFrontMatterFailureKeepsProse() throws {
        for line in [
            "title: \"needle", "list: [needle, other", "name: {value: needle",
            "title: needle\n- ordinary paragraph", "title: needle\nbad: *missing",
            "- title: needle", "---\ntitle: needle", "title: needle\n  bad: value",
        ] {
            let raw = "---\n\(line)\n---\n\nEnd"
            let d = try parse(raw)
            let preview = try MarkdownAdapter.preview(d.source, cancelled: { false })
            for doc in [d, preview] {
                XCTAssertNil(doc.metadata, line)
                XCTAssertTrue(doc.copy().contains("needle"), line)
                XCTAssertEqual(Search.matches(in: doc.body, query: "needle").count, 1, line)
                XCTAssertTrue(doc.copy().hasSuffix("End"))
            }
        }
    }
    func testFrontMatterRoundTrip() throws {
        for line in [
            "tags: [\r\n  needle,\r\n  beta\r\n]", "{\"title\":\"needle\",\"labels\":[1,2]}",
            "\"a:b\": needle\r\nextra: &list [x, y]\r\nnames: *list",
            "text: |\r\n  needle $x$ [^a]\r\n  ---\r\nmore: 中文",
        ] {
            let header = "--- \r\n\(line)\r\n... \t\r\n"
            let raw = header + "# 正文 🧭\r\n\r\n$z$"
            let d = try parse("\u{feff}" + raw)
            let preview = try MarkdownAdapter.preview(d.source, cancelled: { false })
            for doc in [d, preview] {
                XCTAssertEqual(doc.metadata, header)
                XCTAssertEqual(doc.blocks.first?.source.lowerBound, header.utf8.count)
                XCTAssertFalse(doc.copy().contains("needle"))
                XCTAssertEqual(doc.objects.map { $0.1 }, ["z"])
                let source = ReadingCoordinates(doc, source: true)
                XCTAssertEqual(source.text as String, raw)
                XCTAssertEqual(Search.matches(in: source.text, query: "needle").count, 1)
            }
        }
    }
    func testFrontMatterBudgetIsNotEndOfFile() throws {
        let exact = "---\na: " + String(repeating: "🌱", count: 32762) + "b\n---"
        XCTAssertEqual(exact.utf16.count, 65536)
        XCTAssertEqual(try parse(exact).metadata?.utf16.count, exact.utf16.count)
        for suffix in ["suffix\nBody", "\nBody", " \nBody"] {
            XCTAssertTrue(try parse(exact + suffix).metadata == nil, suffix)
        }
    }
    func testFrontMatterSourceIsolation() throws {
        let value = String(repeating: "甲👩🏽‍💻e\u{301}", count: 4500)
        let header = "---\r\nname: \(value)\r\nfield: $x$ [^note]\r\n---\r\n"
        let doc = try parse(header + "正文")
        let pane = try XCTUnwrap(doc.frontMatterSource())
        XCTAssertNotEqual(pane.revision, doc.revision)
        XCTAssertEqual(pane.source.url, doc.source.url)
        XCTAssertTrue(pane.source.text.utf8.elementsEqual(header.utf8))
        XCTAssertEqual(pane.source.lineOffsets.last, header.utf16.count)
        XCTAssertTrue(pane.blocks.isEmpty && pane.objects.isEmpty && pane.metadata == nil)
        XCTAssertEqual(doc.copy(), "正文")
    }
    func testFrontMatterExcessNestingFallback() throws {
        // Consecutive '[' hits the Markdown chain guard before YAML sees it.
        let deep = String(repeating: "{k: ", count: 1500) + "needle" + String(repeating: "}", count: 1500)
        let doc = try parse("---\nkey: \(deep)\n---\n\nAfter")
        XCTAssertNil(doc.metadata)
        XCTAssertNil(doc.frontMatterSource())
        XCTAssertTrue(doc.copy().contains("needle"))
        XCTAssertTrue(doc.copy().hasSuffix("After"))
    }
    func testFrontMatterUnexpandedAliases() throws {
        var body = "key: &a0 [one, two]\n"
        for i in 1...40 {
            body += "key: &a\(i) [*a\(i - 1), *a\(i - 1)]\n"
        }
        let header = "---\n" + body + "---\n"
        let d = try parse(header + "After")
        XCTAssertEqual(d.metadata, header)
        XCTAssertEqual(d.copy(), "After")
    }
}
