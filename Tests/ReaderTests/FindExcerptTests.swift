import Foundation
import XCTest

@testable import ReaderCore

final class FindExcerptTests: XCTestCase {
    func coordinates(_ text: String, source: Bool = false) throws -> ReadingCoordinates {
        let value = try Source(Data(text.utf8), url: URL(fileURLWithPath: "/tmp/leaf-excerpt.md"))
        return ReadingCoordinates(try MarkdownAdapter.parse(value), source: source)
    }
    func testReadingAndSourceWindows() throws {
        let text = "# 地图\r\n\r\n## 更新\r\n\r\n[桥梁](private-target) **Café** 👩🏽‍💻 此处"
        for source in [false, true] {
            let model = try coordinates(text, source: source)
            let hits = model.matches(query: "CAFE\u{301}", chinese: true)
            let e = try XCTUnwrap(model.excerpt(for: XCTUnwrap(hits.first), chinese: true))
            XCTAssertEqual(e.section, source ? "第 5 行" : "更新")
            XCTAssertEqual(e.match, "Café")
            XCTAssertTrue(e.after.contains("👩🏽‍💻"))
            if !source { XCTAssertEqual(e.before, "桥梁 ") }
            XCTAssertNil(model.excerpt(for: NSRange(location: NSNotFound, length: 8), chinese: false))
            XCTAssertNil(model.excerpt(for: NSRange(location: 1, length: Int.max), chinese: false))
        }
    }
    func testTableAndMediaLabels() throws {
        let model = try coordinates(
            """
            | 文档 | 备注 |
            | --- | --- |
            | 手册 | 章节 |
            | 指南 | 操作 |

            费用 $x+secret$ 计算

            ~~~mermaid
            graph LR
            a --> b
            ~~~
            """)
        let header = try XCTUnwrap(model.matches(query: "文档", chinese: true).first)
        XCTAssertEqual(model.excerpt(for: header, chinese: true)?.section, "表头 · 第 1 行")
        XCTAssertEqual(model.excerpt(for: header, chinese: false)?.section, "Table header · Row 1")
        for (term, label) in [("指南", "指南"), ("公式", "公式"), ("图表", "Mermaid 图表")] {
            let hit = try XCTUnwrap(model.matches(query: term, chinese: true).first)
            let e = try XCTUnwrap(model.excerpt(for: hit, chinese: true))
            XCTAssertEqual(e.match, label)
            XCTAssertFalse((e.before + e.match + e.after).contains("secret"))
            if term == "指南" {
                XCTAssertEqual(e.section, "表格 · 第 3 行")
                XCTAssertTrue(e.after.contains(" · 操作"))
            }
        }
    }
    func testHugeLineLongHitAndDenseResults() throws {
        let text = String(repeating: "a", count: 1_000_000)
        let model = try coordinates(text, source: true)
        let hits = model.matches(query: "a", chinese: false)
        XCTAssertEqual(hits.count, 1_000_000)
        for i in [0, 256, 500_000, 999_999] {
            let e = try XCTUnwrap(model.excerpt(for: hits[i], chinese: false))
            XCTAssertEqual(e.match, "a")
            XCTAssertLessThanOrEqual(e.before.count + e.after.count, 62)
            XCTAssertEqual(e.section, "Line 1")
        }
        let e = try XCTUnwrap(model.excerpt(for: NSRange(location: 5, length: 900_000), chinese: false))
        XCTAssertLessThan(e.match.count, 55)
        XCTAssertTrue(e.match.hasSuffix("…"))
        XCTAssertEqual(e.after, "")
    }
}
