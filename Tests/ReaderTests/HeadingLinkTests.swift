import CryptoKit
import Foundation
import XCTest

@testable import ReaderCore

final class HeadingLinkTests: XCTestCase {
    private let url = URL(fileURLWithPath: "/tmp/outline/guide.md")

    private func parse(_ raw: String) throws -> Snapshot {
        try MarkdownAdapter.parse(Source(Data(raw.utf8), url: url))
    }

    func testEncodedDuplicateAnchorsAndEmptyFragment() throws {
        let doc = try parse("start\n\n# 🧭\n\n## !!!\n\n# 重复 标题！\n\n## 重复 标题\n\n### 重复 标题-1")
        XCTAssertEqual(doc.headings.map(\.id), ["", "-1", "重复-标题", "重复-标题-1", "重复-标题-1-1"])
        XCTAssertEqual(doc.fragmentPosition(""), 0)
        XCTAssertNil(doc.fragmentPosition("%3F"))
        XCTAssertNil(doc.fragmentPosition("missing"))
        XCTAssertEqual(doc.fragmentPosition("-1"), doc.blocks[doc.headings[1].block].range.location)
        XCTAssertEqual(doc.fragmentPosition("重复%20标题！"), doc.targets["重复-标题"])
        let fragment = "%E9%87%8D%E5%A4%8D-%E6%A0%87%E9%A2%98-1"
        let link = "other%23document.md#" + fragment
        XCTAssertEqual(Paths.resolve(link, relativeTo: url)?.lastPathComponent, "other#document.md")
        XCTAssertEqual(doc.fragmentPosition(try XCTUnwrap(Paths.fragment(link))), doc.targets["重复-标题-1"])
        XCTAssertNil(doc.fragmentPosition(fragment.replacingOccurrences(of: "%", with: "%25")))
        XCTAssertEqual(Paths.fragment("a.md#\u{301}note#part"), "\u{301}note#part")
        XCTAssertEqual(Paths.fragment("a.md#"), "")
        XCTAssertNil(Paths.fragment("a%23b.md"))
    }

    func testLongLinkNamesAndOldSessionIDsSurvivePacket() throws {
        for n in [510, 511, 512, 513, 8191, 8192, 8193, 65536] {
            let title = String(repeating: "a", count: n)
            let doc = try parse("before\n\n# \(title)\n\n## \(title)\n\n# \(title)\n\nend")
            let packet = try SnapshotPacket()
            try packet.encode(doc)
            for d in [doc, try packet.decode(doc.source)] {
                for i in 0..<3 {
                    let heading = d.headings[i]
                    let suffix = i == 0 ? "" : "-\(i)"
                    let p = d.blocks[heading.block].range.location
                    XCTAssertEqual(heading.id, MarkdownAdapter.slug(title) + suffix)
                    XCTAssertEqual(d.fragmentPosition(heading.id), p)
                    XCTAssertEqual(d.fragmentPosition(title + suffix), p)
                    XCTAssertEqual(d.fragmentPosition(title.uppercased() + suffix), p)
                }
                XCTAssertNil(d.fragmentPosition(title + "-3"))
            }
        }
    }

    func testSuffixConflictWithNaturalLongHeading() throws {
        let title = String(repeating: "说明", count: 100)
        for titles in [[title, title, title + "-1", title], [title, title + "-1", title, title + "-1"]] {
            let doc = try parse(titles.map { "# \($0)" }.joined(separator: "\n\n"))
            let expected = titles[1] == title ? ["", "-1", "-1-1", "-2"] : ["", "-1", "-2", "-1-1"]
            XCTAssertEqual(Set(doc.headings.map(\.id)).count, 4)
            for (i, suffix) in expected.enumerated() {
                let fragment = try XCTUnwrap((title + suffix).addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed))
                XCTAssertEqual(doc.fragmentPosition(fragment), doc.blocks[doc.headings[i].block].range.location)
            }
        }
    }

    func testSlugCompatibilityWithPreviousAlgorithm() {
        let valid = CharacterSet.alphanumerics.union(.nonBaseCharacters).union(CharacterSet(charactersIn: "_- "))
        func reference(_ title: String) -> String {
            let text = title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let raw = String(text.unicodeScalars.filter(valid.contains)).replacingOccurrences(of: " ", with: "-")
            if raw.utf8.count <= 512 { return raw }
            return "long-" + SHA256.hash(data: Data(raw.utf8)).map { String(format: "%02x", $0) }.joined()
        }
        for token in ["", "中文 😎 2026", "Hello!  -- World.", "Café e\u{301}", "AB_e", "Σος İ", "שָ", "Ａ！汉",
                      "e \u{301}!", "👩🏽‍💻", "🧭 Test # κ", " \t甲   乙 \n", "ｶﾞ", "👩‍👩‍👦‍👦"] {
            for n in [1, 2, 128, 1600] {
                let title = String(repeating: token, count: n)
                XCTAssertEqual(MarkdownAdapter.slug(title), reference(title), token)
            }
        }
    }
}

extension HeadingLinkTests {
    func testGoToHeadingWidthAndCaseAgainstFoundation() throws {
        let forms = [
            "ß", "SS", "ﬃ", "ffi", "Ç", "ｃ\u{327}", "z", "Ｚ", "Ａa", "ａ", "Ａ", "abc",
            "カ", "ｶ", "ｶﾞ", "ガ", "か\u{3099}", "ﾊﾟ", "パ", "カ\u{3099}", "　", " ", "가",
            "가", "e\u{301}", "é", "👩🏽‍💻", "㍍", "ẞ", "ø", "K", "中", "語", "Σ", "ς", "ᾡ", "Ω",
        ]
        var seed: UInt64 = 43
        func pick(_ n: Int) -> Int {
            seed = seed &* 6364136223846793005 &+ 1
            return Int(seed >> 32) % n
        }
        for i in 0..<2000 {
            let a = forms[pick(forms.count)]
            let b = forms[pick(forms.count)]
            let q = String(repeating: a, count: 16) + b
            let other = String(repeating: forms[pick(forms.count)], count: 16) + b
            let run = [q, q.uppercased(), q.lowercased(), q.folding(options: .widthInsensitive, locale: nil),
                       other, other, String(repeating: b, count: 20)][i % 7]
            let title = String(repeating: "X文", count: 96) + run + "end"
            let reference = title.range(of: q, options: [.caseInsensitive, .widthInsensitive]) != nil
            XCTAssertEqual(try Search.headingContains(title, query: q, cancelled: { false }), reference, "\(i) \(q)")
        }
    }

    func testCancelInsideSingleLargeHeading() throws {
        let title = String(repeating: "a", count: 500000) + "文"
        let headings = [Heading(id: "long", title: title, level: 1, block: 0)]
        for n in [512, 65536, 65537, 131073] {
            let query = String(repeating: "A", count: n)
            var checks = 0
            XCTAssertThrowsError(try JumpQuery.resolve(query + "z", headings: headings, lines: 1, cancelled: {
                checks += 1
                return checks >= 4
            })) { XCTAssertTrue($0 is CancellationError) }
            XCTAssertEqual(try JumpQuery.resolve(query + "文", headings: headings, lines: 1), .matches([0]))
        }
    }
}

extension HeadingLinkTests {
    func testOversizedPasteDoesNotSkipUnicodeExpansions() throws {
        let q = String(repeating: "s", count: 300)
        let titles = [String(q.prefix(299)), String(repeating: "ß", count: 150), q, String(repeating: "Ｓ", count: 300)]
        let headings = titles.enumerated().map { Heading(id: String($0), title: $1, level: 1, block: $0) }
        XCTAssertEqual(try JumpQuery.resolve(q, headings: headings, lines: 4), .matches([1, 2, 3]))
    }
}
