import Foundation
import XCTest

@testable import ReaderCore

final class AnchorIndexTests: XCTestCase {
    private func parse(_ text: String) throws -> Snapshot {
        try MarkdownAdapter.parse(Source(Data(text.utf8), url: URL(fileURLWithPath: "/tmp/anchors.md")))
    }

    func testBatchedHashMatchesScalarUTF16IncludingPartialGroups() throws {
        let source = String(repeating: "Markdown👩🏽‍💻字e\u{301}\n", count: 205)
        let text = source as NSString
        let units = Array(source.utf16)
        let index = AnchorIndex(text)
        func scalar(_ input: ArraySlice<UInt16>) -> UInt64 {
            input.reduce(0) { ($0 &* 0x9E37_79B1_85EB_CA87) &+ (UInt64($1) + 1) }
        }
        for start in [0, 1, 2, 3, 4, 993, 1022, 1023, 1024, 1025, 2049, units.count - 3, units.count] {
            let mark = index.edges(text, at: start)
            XCTAssertEqual(mark.prefix, scalar(units[..<min(start + 32, units.count)]))
            XCTAssertEqual(mark.suffix, scalar(units[start...]))
        }
    }

    func testWorkerSkipsIndexAndPacketReceiverBuildsIt() throws {
        let old = try parse("# 原始\n\n" + String(repeating: "abcd\n\n", count: 5000))
        let worker = try MarkdownAdapter.parse(old.source, compact: true, indexAnchors: false)
        let p = 1234
        XCTAssertNil(worker.anchor(p)?.edges)
        let packet = try SnapshotPacket()
        try packet.encode(worker)
        let reader = try packet.decode(old.source)
        let saved = try XCTUnwrap(reader.anchor(p))
        XCTAssertNotNil(saved.edges)
        XCTAssertEqual(saved, old.anchor(p))
        let changed = try parse(String(repeating: "前置\n\n", count: 500) + old.source.text)
        XCTAssertEqual(changed.restore(saved), p + changed.body.length - old.body.length)
    }

    func testSparsePrefixSuffixAcrossCheckpointBoundaries() throws {
        // Vary both length and alignment. Includes offsets at a checkpoint,
        // immediately next to it, within a partial final chunk and at EOF.
        for length in [0, 1, 31, 32, 33, 1023, 1024, 1025, 8193] {
            let text = String(repeating: "a", count: length)
            let original = text as NSString
            let index = AnchorIndex(original)
            let prepended = ("新👩🏽‍💻" + text) as NSString
            let appended = (text + "后") as NSString
            let front = AnchorIndex(prepended)
            let back = AnchorIndex(appended)
            for pos in Set([0, length / 2, length, 1023, 1024, 1025, 8192]) where pos <= length {
                let edges = index.edges(original, at: pos)
                if pos < length {
                    XCTAssertEqual(front.match(edges, at: pos, in: prepended), pos + prepended.length - length)
                }
                if length > 0 {
                    XCTAssertEqual(back.match(edges, at: pos, in: appended), pos)
                }
                XCTAssertNil(index.match(edges, at: -1, in: original))
                XCTAssertNil(index.match(edges, at: Int.max, in: original))
            }
        }
    }

    func testAnchorSurvivesMultipleEditsAroundIdenticalParagraphs() throws {
        let first = "Left A\n\nprevious\n\n重复段落\n\nnext\n\nRight A\n\n"
        let second = "Left B\n\nprevious\n\n重复段落\n\nnext\n\nRight B\n\n"
        let original = try parse("# Log\n\n" + first + second)
        let oldLocation = original.body.range(of: "重复段落", options: .backwards).location + 2
        let saved = try XCTUnwrap(original.anchor(oldLocation))
        let revised = second.replacingOccurrences(of: "previous", with: "yesterday")
            .replacingOccurrences(of: "next", with: "tomorrow")
        let updated = try parse(
            "# Log\n\n" + String(repeating: "新增\n\n", count: 500) + first + revised
                + String(repeating: "附录\n\n", count: 4000))
        XCTAssertEqual(updated.restore(saved), updated.body.range(of: "重复段落", options: .backwards).location + 2)
    }

    func testLegacyBookmarkHasNoDependencyOnNewFields() throws {
        let before = try parse("# Note\n\nfirst\n\nreader\n\nlast")
        let anchor = try XCTUnwrap(before.anchor(before.body.range(of: "reader").location + 3))
        var object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(anchor)) as? [String: Any])
        for key in ["edges", "earlier", "later", "position", "digest", "navigation"] {
            object.removeValue(forKey: key)
        }
        let legacy = try JSONDecoder().decode(Anchor.self, from: JSONSerialization.data(withJSONObject: object))
        let after = try parse("front\n\n" + before.source.text)
        XCTAssertEqual(after.restore(legacy), after.body.range(of: "reader").location + 3)
    }

    func testGraphemeBoundariesWhenSuffixJoinsPriorText() throws {
        let before = try parse("原文👩🏽‍💻e\u{301}尾巴")
        let after = try parse("修改后的👨‍👩🏽‍💻e\u{301}尾巴")
        let old = before.body.range(of: "👩🏽‍💻")
        let combined = after.body.range(of: "👨‍👩🏽‍💻")
        for p in old.location..<NSMaxRange(old) {
            let anchor = try XCTUnwrap(before.anchor(p))
            XCTAssertEqual(before.restore(anchor), old.location)
            XCTAssertEqual(after.restore(anchor), combined.location)
        }
        let mark = before.body.range(of: "e\u{301}")
        XCTAssertEqual(before.restore(before.anchor(mark.location + 1)), mark.location)
        XCTAssertEqual(before.restore(before.anchor(Int.max)), before.body.length)
        XCTAssertEqual(before.restore(before.anchor(Int.min)), 0)
    }

    func testUnchangedSuffixWithinLongCodeAndRepeatedRows() throws {
        let groups = [
            ("```text\n", "entry\n", "added\n", "```\n\nend"),
            ("| Key | Value |\n| --- | --- |\n", "| same | 123 |\n", "| added | 456 |\n", "\nend"),
        ]
        for (start, row, new, end) in groups {
            let rows = String(repeating: row, count: 5000)
            let before = try parse(start + rows + end)
            let after = try parse(start + String(repeating: new, count: 1000) + rows + end)
            let delta = after.body.length - before.body.length
            for percent in 1...99 {
                let target = before.body.length * percent / 100
                let saved = try XCTUnwrap(before.anchor(target))
                XCTAssertEqual(after.restore(saved), target + delta)
                XCTAssertEqual(before.restore(after.anchor(target + delta)), target)
            }
        }
    }

    func testRepeatedTitlesKeepOccurrenceAfterPrependAndAppend() throws {
        let source = "# 总览\n\n" + String(repeating: "## 通知\n\n成功\n\n", count: 1800)
        let before = try parse(source)
        let above = try parse(String(repeating: "## 通知\n\n新增\n\n", count: 250) + source)
        let below = try parse(source + "\n\n" + String(repeating: "末尾\n\n", count: 500))
        for index in stride(from: 1, to: 1800, by: 29) {
            let target = before.blocks[before.headings[index].block].range.location
            let saved = try XCTUnwrap(before.anchor(target))
            let reloaded = try JSONDecoder().decode(Anchor.self, from: JSONEncoder().encode(saved))
            XCTAssertEqual(
                above.restore(reloaded), above.blocks[above.headings[index + 250].block].range.location)
            XCTAssertEqual(below.restore(reloaded), target)
        }
    }
}
