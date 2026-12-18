import XCTest

@testable import ReaderCore
@testable import ReaderRendering

extension DocumentTests {
    func testFencedMathCannotCaptureFollowingParagraph() throws {
        let d = try parse(
            #"""
            ```js
            const s = "$$"
            ```

            $$a + b$$

            ~~~
            \[
            ~~~

            \[c+d\]

            Below $z$
            """#)
        XCTAssertEqual(d.objects.map { $0.1 }, ["a + b", "c+d", "z"])
        XCTAssertTrue(d.copy().contains(#"const s = "$$""#))
        XCTAssertTrue(d.copy().contains(#"\["#))
        XCTAssertFalse(d.copy().contains("\u{E000}"))
    }
    func testLiteralsAndLinkDestinationsAreNotFormulaText() throws {
        let d = try parse(
            #"""
            [item](https://example.org/$key$/docs) ![logo](pics/$variable$.png)
            <a href="https://example.org/$ref$">Open</a> and ``span
            $x$``

            Regular $y$.
            """#)
        var paths = [String]()
        for span in d.blocks.flatMap(\.spans) {
            switch span.style {
            case .link(let p), .image(let p): paths.append(p)
            default: break
            }
        }
        XCTAssertEqual(
            paths, ["https://example.org/$key$/docs", "pics/$variable$.png", "https://example.org/$ref$"])
        XCTAssertEqual(d.objects.map { $0.1 }, ["y"])
        XCTAssertTrue(d.copy().contains("span $x$"))
        XCTAssertFalse(d.copy().contains("\u{E001}"))
    }
    func testNoMetadataForRuleAndURL() throws {
        let raw = "---\nhttps://example.org/a\n---\n\nEnd"
        let d = try parse(raw)
        XCTAssertNil(d.metadata)
        XCTAssertTrue(d.copy().contains("https://example.org/a"))
        let nested = try parse("---\r\ntitle: 中文\r\ntags:\r\n  - test\r\n---\r\n\r\nBody")
        XCTAssertTrue(nested.metadata?.contains("中文") == true)
        XCTAssertEqual(nested.copy(), "Body")
    }
    func testDiagramInputPolicy() {
        let style = ReadingStyle()
        XCTAssertNil(Mermaid.rejection("%% comment\nflowchart LR\nA-->B", style))
        XCTAssertNotNil(Mermaid.rejection("graph TD\nclick A href \"https://example.org\"", style))
        XCTAssertNotNil(Mermaid.rejection("journey\n title Trip", style))
        XCTAssertNotNil(Mermaid.rejection("graph LR\n" + String(repeating: "A-->B\n", count: 1000), style))
    }
}
