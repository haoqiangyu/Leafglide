import Foundation
import XCTest

@testable import ReaderCore

extension TableMemoryTests {
    private func prose(_ rows: Int) -> String {
        (0..<rows).map { "Long paragraph \($0). 👩🏾‍💻 e\u{301} 中文 섞어 쓰는 글。\n\n" }.joined()
    }

    private func input(_ value: String) throws -> Source {
        try Source(Data(value.utf8), url: URL(fileURLWithPath: "/paragraphs.md"))
    }

    private func prepare(_ source: Source) throws -> Protection {
        var guardText = try Protection(source)
        try guardText.compactLiterals(cancelled: { false })
        guardText.compactBlocks(source)
        return guardText
    }

    func testMixedBlocksRebaseLiteralOffsetsAfterEarlierRowsAndParagraphs() throws {
        // The escaping line after this table is larger than the parser's
        // entire compacted prefix. Never index compacted bytes with its old offset.
        let grid = "| A | B |\n| --- | --- |\n" + String(repeating: "| left | 右边 |\n", count: 16000)
        let escaped = String(repeating: #"a\*b&amp;"#, count: 4200)
        let raw =
            "---\ntitle: 一\n---\n\n$x$\n\n" + prose(800) + grid + "\n" + escaped
            + "\n\n" + prose(1200) + "# 上下文\n\n[^b]\n\n[^b]: $end$"
        for delimiter in ["\n", "\r\n"] {
            let source = try input(raw.replacingOccurrences(of: "\n", with: delimiter))
            let p = try prepare(source)
            XCTAssertEqual(p.decodedLines.count, 1)
            XCTAssertEqual(p.paragraphs.count, 2)
            XCTAssertEqual(p.restoredCount, 1998)
            XCTAssertEqual(p.plainRows.count, 1)
            XCTAssertLessThan(p.text.utf8.count, try XCTUnwrap(p.decodedLines.keys.first))
            try check(source, requirePlain: true)
            let doc = try MarkdownAdapter.parse(source)
            XCTAssertTrue(doc.copy().contains(String(repeating: "a*b&", count: 4200)))
            XCTAssertNotNil(doc.targets["fn-1"])
        }
    }

    func testRestoreShortAndLongPlainParagraphsAroundFormatting() throws {
        let inserts = [
            "www.example.org", "https://host/path", "a@host.org", "x **bold**", "a_b_c",
            "a\nb", "> 引用", "    code", "1. 任务", "说明  ", "x\u{a0}y", "x|y\n---|---\n1|2",
            "text $a$", "前[^b]", "A &amp; B", "a\rnew", "A `code`", "A <em>strong</em>",
        ]
        let short = String(repeating: "a\n\n树\n\n!", count: 5)
        let body = inserts.map { _ in prose(240) }.enumerated().map { i, text in
            text + inserts[i] + "\n\n" + short + "\n\n"
        }.joined()
        let source = try input(body + "# End\n\nGLIDE-END")
        XCTAssertGreaterThan(try prepare(source).restoredCount, 4000)
        try check(source)
        let doc = try MarkdownAdapter.parse(source)
        XCTAssertEqual(Search.matches(in: doc.body, query: "GLIDE-END").count, 1)
    }

    func testUnverifiedParagraphsInHTMLAndFencesAreNeverDropped() throws {
        let middle = "\n" + prose(4400)
        for raw in ["~~~text\n" + middle + "~~~", "<pre>\n" + middle + "</pre>"] {
            let source = try input(raw + "\n\n# Next")
            XCTAssertEqual(try prepare(source).restoredCount, 0)
            var passes = 0
            let doc = try MarkdownAdapter.parse(source, compact: true, beforeMarkdown: { passes += 1 })
            XCTAssertEqual(passes, 1)
            XCTAssertTrue(doc.copy().contains("Long paragraph 4399."))
            try check(source)
        }
    }

    func testAmbiguousLiteralGroupFallsBackWithoutChangingTheRest() throws {
        let source = try input("<pre> example\n\n" + prose(4400) + "</pre>\n\n# Heading\n\nVisible")
        XCTAssertGreaterThan(try prepare(source).restoredCount, 4000)
        var passes = 0
        let doc = try MarkdownAdapter.parse(source, compact: true, beforeMarkdown: { passes += 1 })
        XCTAssertEqual(passes, 2)
        XCTAssertTrue(doc.copy().hasSuffix("Heading\nVisible"))
        try check(source)
    }

    func testParagraphsWithReferenceDefinitionsRetainReferenceBudget() throws {
        let link = String(repeating: "a", count: 1000)
        let source = try input(
            prose(5000) + String(repeating: "[go][ref]\n\n", count: 220)
                + "[ref]: https://example.org/" + link)
        XCTAssertTrue(try prepare(source).paragraphs.isEmpty)
        try check(source)
        let doc = try MarkdownAdapter.parse(source)
        XCTAssertFalse(doc.copy().contains("[go][ref]"))
    }

    func testParagraphBudgetsAndCancellationApplyToRestoredBlocks() throws {
        let source = try input(prose(13000))
        let p = try prepare(source)
        XCTAssertEqual(p.restoredCount, 12999)
        XCTAssertThrowsError(try MarkdownAdapter.preview(source, cancelled: { false })) {
            XCTAssertEqual($0 as? Failure, .complexity)
        }
        var entered = false
        var checks = 0
        XCTAssertThrowsError(
            try MarkdownAdapter.parse(
                source, compact: true, beforeMarkdown: { entered = true },
                cancelled: {
                    if entered { checks += 1 }
                    return checks == 1000
                }
            )
        ) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertEqual(checks, 1000)
    }

    func testPlainParagraphMappingAndAnchorsAfterEarlyEdit() throws {
        let original = prose(7000)
        let doc = try MarkdownAdapter.parse(input(original + "GLIDE-END"))
        let updated = try MarkdownAdapter.parse(
            input(
                String(repeating: "插入行\n\n", count: 500)
                    + original + "GLIDE-END"))
        let place = doc.body.range(of: "paragraph 6020").location
        XCTAssertNotEqual(place, NSNotFound)
        let bytePosition = (original as NSString).range(of: "paragraph 6020").location
        XCTAssertEqual(doc.sourcePosition(place), bytePosition)
        XCTAssertEqual(doc.position(sourceOffset: bytePosition), place)
        let anchor = try XCTUnwrap(doc.anchor(place))
        XCTAssertEqual(updated.restore(anchor), updated.body.range(of: "paragraph 6020").location)
    }
}

extension TableMemoryTests {
    func testSmallProseGroupsDoNotTriggerASecondTreeWalkForLargeTables() throws {
        let table = "| one | 二 |\n| --- | --- |\n" + String(repeating: "| item | 内容 |\n", count: 8500)
        let source = try input(prose(10) + table + "\n" + prose(20) + table + "\n## 末尾")
        let compact = try prepare(source)
        XCTAssertTrue(compact.paragraphs.isEmpty)
        XCTAssertEqual(compact.restoredCount, 0)
        XCTAssertEqual(compact.plainRows.count, 2)
        var passes = 0
        let doc = try MarkdownAdapter.parse(source, compact: true, beforeMarkdown: { passes += 1 })
        XCTAssertEqual(passes, 1)
        XCTAssertEqual(doc.blocks.count, 33)
        try check(source, requirePlain: true)
    }
}
