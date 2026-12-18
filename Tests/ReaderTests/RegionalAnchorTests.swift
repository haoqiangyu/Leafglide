import Foundation
import XCTest

@testable import ReaderCore

final class RegionalAnchorTests: XCTestCase {
    private func parse(_ text: String) throws -> Snapshot {
        try MarkdownAdapter.parse(Source(Data(text.utf8), url: URL(fileURLWithPath: "/tmp/position.md")))
    }

    func testHiddenDestinationsDisambiguateRenderedParagraphs() throws {
        let links = (0..<2000).map { "[阅读](https://example.org/\($0)/article)\n\n" }.joined()
        let old = try parse(links)
        let new = try parse(String(repeating: "新增内容\n\n", count: 1000) + links + "末尾修订")
        let target = 985
        let a = try XCTUnwrap(old.anchor(old.blocks[target].range.location + 1))
        XCTAssertEqual(new.restore(a), new.blocks[1000 + target].range.location + 1)
        let raw = ReadingCoordinates(old, source: true)
        let mark = raw.text.range(of: "/985/article").location + 3
        let recorded = try JSONEncoder().encode(raw.anchor(at: mark))
        XCTAssertFalse(String(decoding: recorded, as: UTF8.self).contains("example.org"))
        let next = ReadingCoordinates(new, source: true)
        XCTAssertEqual(next.restore(try JSONDecoder().decode(Anchor.self, from: recorded)),
                       next.text.range(of: "/985/article").location + 3)
    }

    func testBothEndsOfSameCodeBlockChange() throws {
        let content = (0..<4000).map { "entry \($0) " + String(repeating: "0", count: 55) + "🪴e\u{301}\n" }.joined()
        let old = try parse("```\n" + content + "```")
        let new = try parse("```\n" + String(repeating: "line\n", count: 1000) + content + "last\n```")
        for source in [true, false] {
            let a = ReadingCoordinates(old, source: source)
            let b = ReadingCoordinates(new, source: source)
            for i in [95, 2023, 3700] {
                let p = a.text.range(of: "entry \(i) ").location + 12
                for x in [p, p + 55, p + 56] {
                    let start = a.text.rangeOfComposedCharacterSequence(at: x).location
                    XCTAssertEqual(b.restore(a.anchor(at: x)), start + 5000)
                    XCTAssertEqual(a.restore(b.anchor(at: x + 5000)), start)
                }
            }
        }
    }

    func testBoundedShiftBothDirectionsAndLastCandidate() throws {
        let core = (0..<1024).map { "line \($0)\n" }.joined()
        let original = core as NSString
        for amount in [1, 2047, 65536, 65537] {
            let longer = (String(repeating: "a", count: amount) + core) as NSString
            for p in [0, 1, 512, original.length / 2, original.length] {
                let old = try XCTUnwrap(RegionalAnchor.local(original, at: p))
                let new = try XCTUnwrap(RegionalAnchor.local(longer, at: p + amount))
                XCTAssertEqual(old.localPosition(in: longer), amount <= 65536 ? p + amount : nil)
                // The window to the left may include the new prefix at the beginning of the document.
                if p >= 512 {
                    XCTAssertEqual(new.localPosition(in: original), amount <= 65536 ? p : nil)
                }
            }
        }
    }

    func testAmbiguousOrMissingWindowsDoNotSelectTheFirstOccurrence() throws {
        let run = String(repeating: "abcd", count: 4000)
        let a = try XCTUnwrap(RegionalAnchor.local(run as NSString, at: 8000))
        XCTAssertNil(a.localPosition(in: run as NSString))
        XCTAssertNil(a.localPosition(in: ""))
        XCTAssertNil(a.localPosition(in: String(repeating: "f", count: 5000) as NSString))
        XCTAssertNil(RegionalAnchor.local("a", at: 0))
        XCTAssertFalse(a.matches(run as NSString, at: Int.max))
        XCTAssertFalse(a.matches(run as NSString, at: Int.min))
    }

    func testDamagedRegionInSessionCannotIndexOutsideText() throws {
        let text = String(repeating: "q", count: 3000) as NSString
        for (p, leading) in [(Int.max, 0), (Int.min, 1), (100, -1), (100, Int.max)] {
            let data = try JSONSerialization.data(withJSONObject: ["position": p, "leading": leading, "hash": 0])
            let a = try JSONDecoder().decode(RegionalAnchor.self, from: data)
            XCTAssertNil(a.localPosition(in: text))
        }
    }

    func testSessionWithoutRegionsStillResolves() throws {
        let core = String(repeating: "🧭 first\n\n", count: 400) + "目标\n\n结尾"
        let old = try parse(core)
        let new = try parse("修订\n\n" + core + "\n\n附录")
        let data = try JSONEncoder().encode(old.anchor(old.body.range(of: "目标").location))
        var obj = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertNotNil(obj.removeValue(forKey: "blockRegion"))
        let a = try JSONDecoder().decode(Anchor.self, from: JSONSerialization.data(withJSONObject: obj))
        XCTAssertEqual(new.restore(a), new.body.range(of: "目标").location)
    }
}
