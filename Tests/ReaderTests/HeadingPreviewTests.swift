import Foundation
import XCTest

@testable import ReaderCore

final class HeadingPreviewTests: XCTestCase {
    private func heading(_ title: String) -> Heading {
        Heading(id: "a", title: title, level: 3, block: 0)
    }

    func testAlternatingOffsetsStayAlignedWithFilteredRows() throws {
        var titles = [Heading]()
        var indices = [Int]()
        for length in [0, 0, 0, 253, 254, 255, 256, 257, 0, 700, 700, 1] {
            titles.append(heading("skip"))
            indices.append(titles.count)
            titles.append(heading(String(repeating: "a", count: length) + "X \(length)"))
        }
        let (query, ranges) = try HeadingHighlights.resolve("x", headings: titles, lines: 1)
        XCTAssertEqual(query, .matches(indices))
        XCTAssertEqual(ranges.count, indices.count)
        for (row, index) in indices.enumerated().reversed() {
            let shown = try XCTUnwrap(ranges.preview(row: row, heading: titles[index]))
            XCTAssertEqual(shown.match, "X")
            XCTAssertTrue(titles[index].title.hasSuffix(shown.match + shown.after))
        }
        XCTAssertNil(ranges.preview(row: -1, heading: titles[1]))
        XCTAssertNil(ranges.preview(row: indices.count, heading: titles[1]))
        XCTAssertNil(ranges.preview(row: 4, heading: heading("short")))
    }

    func testNoExtraArraysForCommonPrefixOrLine() throws {
        let titles = Array(repeating: heading("章节 · 发布"), count: 8192)
        let hits = try HeadingHighlights.resolve(" 发布 ", headings: titles, lines: 2).highlights
        XCTAssertEqual(hits.count, titles.count)
        XCTAssertEqual(hits.storageBytes, 0)
        for input in ["   ", ":2", ":9", "不存在"] {
            let result = try HeadingHighlights.resolve(input, headings: titles, lines: 2)
            XCTAssertEqual(result.highlights.count, 0)
            XCTAssertEqual(result.query, try JumpQuery.resolve(input, headings: titles, lines: 2))
        }
        var checks = 0
        XCTAssertThrowsError(try HeadingHighlights.resolve("发布", headings: titles, lines: 2) {
            checks += 1
            return checks > 3
        }) { XCTAssertTrue($0 is CancellationError) }
    }

    func testRetainsOriginalSpellingAndFirstMatch() throws {
        let originals = ["café", "café", "ＣＡＦÉ", "CAFE\u{301}", "Café"]
        let titles = originals.map { heading("中" + $0 + " / end") }
        let matches = try HeadingHighlights.resolve("café", headings: titles, lines: 1).highlights
        for i in originals.indices {
            let preview = try XCTUnwrap(matches.preview(row: i, heading: titles[i]))
            XCTAssertEqual(Array(preview.match.utf8), Array(originals[i].utf8))
            XCTAssertEqual(preview.after, " / end")
        }
        let prefix = String(repeating: "👩🏽‍💻", count: 5000)
        let tail = String(repeating: "e\u{301}", count: 200)
        let flags = String(repeating: "🇨🇳🇺🇸", count: 90) + " A"
        for lead in ["", prefix, flags] {
            for word in ["ＣＡＦÉ", "CAFE\u{301}"] {
                let title = heading(lead + word + " and café " + tail)
                let hits = try HeadingHighlights.resolve("café", headings: [title], lines: 1).highlights
                let result = try XCTUnwrap(hits.preview(row: 0, heading: title))
                XCTAssertEqual(Array(result.match.utf8), Array(word.utf8))
                XCTAssertTrue(result.after.hasPrefix(" and café "))
                XCTAssertTrue(result.after.hasSuffix("…"))
                XCTAssertFalse((result.before + result.after).contains("\u{fffd}"))
                if !lead.isEmpty {
                    XCTAssertTrue(result.before.hasPrefix("…"))
                    XCTAssertGreaterThan(result.before.count, 1)
                    XCTAssertTrue(lead.hasSuffix(result.before.dropFirst()))
                    if lead == flags { XCTAssertEqual(result.before, "… A") }
                    else { XCTAssertTrue(result.before.dropFirst().allSatisfy { $0 == "👩🏽‍💻" }) }
                }
            }
        }
    }

    func testHugePastesClipOnlyThePreview() throws {
        for size in [500, 17_000, 70_000] {
            let word = String(repeating: "A", count: size)
            for lead in ["", "例子"] {
                let title = heading(lead + word)
                let hits = try HeadingHighlights.resolve(word.lowercased(), headings: [title], lines: 1).highlights
                let shown = try XCTUnwrap(hits.preview(row: 0, heading: title))
                XCTAssertEqual(shown.before, lead)
                XCTAssertEqual(shown.match, String(word.prefix(383)) + "…")
                XCTAssertTrue(shown.after.isEmpty)
            }
        }
    }

    func testFindSectionBoundsComposeAndPreservesSourceLine() throws {
        let cluster = "e" + String(repeating: "\u{301}", count: 511)
        for name in ["…", "中文", String(repeating: "日", count: 70), String(repeating: cluster, count: 60)] {
            let text = "引言\n\n## \(name)\n\nneedle\n"
            let doc = try MarkdownAdapter.parse(Source(Data(text.utf8), url: URL(fileURLWithPath: "/sample.md")))
            for source in [false, true] {
                let view = ReadingCoordinates(doc, source: source)
                let range = view.text.range(of: "needle")
                for cn in [false, true] {
                    let result = try XCTUnwrap(view.excerpt(for: range, chinese: cn))
                    let section = name.utf8.count > 1024 ? (cn ? "H2 · 第 3 行" : "H2 · Line 3")
                        : String(name.prefix(48)) + (name.count > 48 ? "…" : "")
                    XCTAssertEqual(result.section, source ? (cn ? "第 5 行" : "Line 5") : section)
                    XCTAssertEqual(result.match, "needle")
                }
            }
        }
    }
}
