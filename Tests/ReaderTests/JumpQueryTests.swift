import Foundation
import XCTest

@testable import ReaderCore

final class JumpQueryTests: XCTestCase {
    private func snapshot(_ body: String) throws -> Snapshot {
        try MarkdownAdapter.parse(Source(Data(body.utf8), url: URL(fileURLWithPath: "/fixture.md")))
    }
    func testNestedDuplicateNamesAndUnicode() throws {
        let doc = try snapshot("# A\n\n## Café 中文\n\n### Cafe\u{301} 中文\n\n# B\n\n## ＣＡＦÉ 中文\n")
        let headings = doc.headings
        XCTAssertEqual(try JumpQuery.resolve("  café 中文  ", headings: headings, lines: 1), .matches([1, 2, 4]))
        XCTAssertEqual(headings.indices.map(doc.headingParentIndex), [nil, 0, 1, nil, 3])
        XCTAssertEqual(doc.headingParent(1)?.title, "A")
        XCTAssertEqual(doc.headingParent(2)?.id, headings[1].id)
        XCTAssertEqual(doc.headingParent(4)?.title, "B")
        XCTAssertNil(doc.headingParent(0))
        XCTAssertNil(doc.headingParent(-1))
        XCTAssertNil(doc.headingParent(20))
        XCTAssertEqual(try JumpQuery.resolve("unavailable", headings: headings, lines: 1), .matches([]))
        XCTAssertEqual(try JumpQuery.resolve("   ", headings: headings, lines: 1), .all)
    }
    func testExplicitLinesAndLiteralNumbers() throws {
        let source = try snapshot("# 129\n\n# :guide")
        func resolve(_ input: String) throws -> JumpQuery {
            try JumpQuery.resolve(input, headings: source.headings, lines: 3)
        }
        XCTAssertEqual(try resolve("129"), .matches([0]))
        XCTAssertEqual(try resolve(":guide"), .matches([1]))
        XCTAssertEqual(try resolve("： 03"), .line(2))
        XCTAssertEqual(try resolve(":1"), .line(0))
        for bad in [":", ":0", ":4", ":" + String(repeating: "9", count: 200)] {
            XCTAssertEqual(try resolve(bad), .invalidLine)
        }
    }
    func testLongSourcePreviewNeverSplitsEncoding() throws {
        let raw =
            "\u{feff}  标题 \r\n" + String(repeating: "x", count: 639) + String(repeating: "🦋", count: 100000)
            + "\n\nEnd\n"
        let source = try Source(Data(raw.utf8), url: URL(fileURLWithPath: "/test.md"))
        XCTAssertEqual(source.previewLine(0), "标题")
        XCTAssertEqual(source.previewLine(1), String(repeating: "x", count: 639) + "…")
        XCTAssertEqual(source.previewLine(2), "")
        XCTAssertEqual(source.previewLine(3), "End")
        XCTAssertEqual(source.previewLine(4), "")
        XCTAssertEqual(source.previewLine(-1), "")
        XCTAssertEqual(source.previewLine(5), "")
    }
    func testCancelDuringLargeHeadingScan() throws {
        let headings = (0..<20000).map { Heading(id: String($0), title: "match", level: 2, block: $0) }
        var checks = 0
        XCTAssertThrowsError(
            try JumpQuery.resolve(
                "match", headings: headings, lines: 50000,
                cancelled: {
                    checks += 1
                    return checks > 3
                })
        ) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertEqual(checks, 4)
    }
}
