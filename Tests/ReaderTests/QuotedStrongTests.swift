import XCTest

@testable import ReaderCore

extension DocumentTests {
    func testQuotedStrongInsideChineseProse() throws {
        let first = "“规划路线 → 记录沿途风景 → 整理旅行笔记”"
        let second = "“山间观星指南（Night Sky / Star Charts）”"
        let raw = "这是一个**\(first)**的过程：\n\n1. 查看“徒步地图”与**\(second)**，准备出发。"
        let source = try Source(Data(raw.utf8), url: path)
        for doc in [try parse(raw), try MarkdownAdapter.preview(source, cancelled: { false })] {
            XCTAssertFalse(doc.copy().contains("**"))
            let bold = doc.blocks.flatMap(\.spans).compactMap { span -> String? in
                guard case .strong = span.style else { return nil }
                return doc.body.substring(with: span.range)
            }
            XCTAssertEqual(bold, [first, second])
        }
    }

    func testQuotedStrongOnSparseLinesKeepsSourcePositions() throws {
        let padding = String(repeating: "普通段落。\n\n", count: 7000)
        let text = padding + "这是**「重点」**和**“引文”**。\n\n" + padding
        let doc = try parse(text)
        XCTAssertTrue(doc.copy().contains("这是「重点」和“引文”。"))
        let range = doc.body.range(of: "引文")
        XCTAssertNotEqual(range.location, NSNotFound)
        XCTAssertEqual(doc.sourcePosition(range.location), (text as NSString).range(of: "引文").location)
    }

    func testQuotedStrongPreservesLiteralsAndNestedFormatting() throws {
        let raw = #"""
            正文**“带[链接](guide.md)和 `code`”**结束

            `正文**“代码”**结束` 和 正文\*\*“转义”\*\*结束

            ```
            正文**“示例”**结束
            ```
            """#
        let doc = try parse(raw)
        XCTAssertEqual(doc.source.text, raw)
        XCTAssertTrue(doc.copy().contains("正文“带链接和 code”结束"))
        XCTAssertTrue(doc.copy().contains("正文**“代码”**结束 和 正文**“转义”**结束"))
        XCTAssertTrue(doc.copy().contains("正文**“示例”**结束"))
        XCTAssertTrue(doc.blocks[0].spans.contains { if case .link("guide.md") = $0.style { return true }; return false })
    }
}
