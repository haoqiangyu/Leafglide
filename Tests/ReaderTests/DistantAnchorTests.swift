import Foundation
import XCTest

@testable import ReaderCore

final class DistantAnchorTests: XCTestCase {
    private func parse(_ text: String, packet: Bool = false) throws -> Snapshot {
        let source = try Source(Data(text.utf8), url: URL(fileURLWithPath: "/tmp/bookmark.md"))
        if !packet { return try MarkdownAdapter.parse(source) }
        let data = try SnapshotPacket()
        try data.encode(MarkdownAdapter.parse(source, compact: true, indexAnchors: false))
        return try data.decode(source)
    }

    func testDistantRepeatedSectionAndRawLines() throws {
        let body = "# 文档\n\n## 主章节\n\n" + String(repeating: "重复🪴\n\n", count: 12000)
        let before = try parse(body + "最后一段")
        let after = try parse("```\n" + String(repeating: "new line\n", count: 16000) + "```\n\n" + body + "末尾改了")
        for source in [false, true] {
            let a = ReadingCoordinates(before, source: source)
            let b = ReadingCoordinates(after, source: source)
            let first = a.text.range(of: "主章节").location
            let shift = b.text.range(of: "主章节").location - first
            XCTAssertGreaterThan(shift, 65536)
            let firstRow = a.text.range(of: "重复").location
            let secondRow = a.text.range(of: "重复", range: NSRange(location: firstRow + 1, length: 20)).location
            for i in [1500, 5999, 10000] {
                let p = firstRow + i * (secondRow - firstRow) + 1
                let bookmark = try JSONDecoder().decode(Anchor.self, from: JSONEncoder().encode(a.anchor(at: p)))
                XCTAssertEqual(b.restore(bookmark), p + shift)
                XCTAssertEqual(a.restore(b.anchor(at: p + shift)), p)
            }
        }
    }

    func testTrailingWindowWithHiddenLinks() throws {
        let links = (0..<4000).map { "[Link](https://example.org/file/\($0))\n\n" }.joined()
        let a = try parse(links)
        let b = try parse("```\n" + String(repeating: "front\n", count: 30000) + "```\n\n" + links + "tail")
        let index = 2573
        let p = a.blocks[index].range.location + 2
        let q = b.blocks[index + 1].range.location + 2
        XCTAssertEqual(b.restore(a.anchor(p)), q)
        XCTAssertEqual(a.restore(b.anchor(q)), p)
        let rawA = ReadingCoordinates(a, source: true)
        let rawB = ReadingCoordinates(b, source: true)
        let hiddenA = rawA.text.range(of: "file/2573").location + 5
        let hiddenB = rawB.text.range(of: "file/2573").location + 5
        XCTAssertEqual(rawB.restore(rawA.anchor(at: hiddenA)), hiddenB)
        XCTAssertEqual(rawA.restore(rawB.anchor(at: hiddenB)), hiddenA)
    }

    func testBothWindowsExcludeAmbiguityAndCountOverlapOnce() throws {
        let text = String(repeating: "a", count: 2000) + "★" + String(repeating: "b", count: 2000)
        let a = try XCTUnwrap(RegionalAnchor.local(text as NSString, at: 2000))
        for length in [65536, 65537, 98304, 131072, 131073, 200000] {
            let padding = String(repeating: "x", count: length)
            let new = (padding + text) as NSString
            XCTAssertEqual(a.localPosition(in: new, original: 4001), length + 2000)
            let b = try XCTUnwrap(RegionalAnchor.local(new, at: length + 2000))
            XCTAssertEqual(b.localPosition(in: text as NSString, original: new.length), 2000)
            XCTAssertNil(a.localPosition(in: (text + padding + text) as NSString, original: 4001))
        }
        let half = String(repeating: "y", count: 40000)
        XCTAssertEqual(a.localPosition(in: (half + text + half) as NSString, original: 4001), 42000)
        XCTAssertNil(a.localPosition(in: (half + half + text) as NSString, original: Int.min))
        XCTAssertNil(a.localPosition(in: (half + half + text) as NSString, original: Int.max))
    }

    func testSectionIncludesLookaheadAndRejectsDamagedOffsets() throws {
        let common = "## Start\n\n" + String(repeating: "🪴e\u{301}", count: 2200)
        let before = ("abc" + common + "next") as NSString
        let p = before.length - 4
        let saved = AnchorIndex(before).edges(before, at: p, sectionStart: 3)
        let after = ("新" + common + "next!") as NSString
        let index = AnchorIndex(after)
        XCTAssertEqual(index.matchSection(saved, at: p, start: 1, in: after), p - 2)
        for edit in ["新" + common + "edit", "新" + common.replacingOccurrences(of: "Start", with: "Other") + "next"] {
            let changed = edit as NSString
            XCTAssertNil(AnchorIndex(changed).matchSection(saved, at: p, start: 1, in: changed))
        }
        for bad in [Int.min, -1, p + 1, Int.max] {
            var changed = saved
            changed.section = AnchorIndex.Section(offset: bad, hash: saved.section!.hash)
            XCTAssertNil(index.matchSection(changed, at: p, start: 1, in: after))
            XCTAssertNil(index.matchSection(saved, at: p, start: bad, in: after))
        }
    }

    func testLegacyRepeatedNeighborsUseSectionOnBothBlockStores() throws {
        let group = "## Local\n\n" + String(repeating: "repeat\n\n", count: 5)
        for packet in [false, true] {
            let doc = try parse(String(repeating: group, count: 2000), packet: packet)
            for i in [0, 7, 888, 1999] {
                let p = doc.blocks[doc.headings[i].block + 3].range.location + 2
                var bookmark = try XCTUnwrap(doc.anchor(p))
                bookmark.digest = nil
                bookmark.edges = nil
                bookmark.position = nil
                bookmark.blockRegion = nil
                bookmark.progress = i == 0 ? 1 : 0
                XCTAssertEqual(doc.restore(bookmark), p)
            }
        }
    }
}
