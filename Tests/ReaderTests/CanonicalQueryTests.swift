import Foundation
import XCTest

@testable import ReaderCore

extension SearchTests {
    func testCanonicalQueriesAcrossScriptsAndPageEdges() {
        let samples = [
            "ᾡ", "ᾠ", "ß", "ss", "SS", "ẞ", "ﬃ", "ffi", "K", "k", "É", "é", "e\u{301}",
            "e\u{301}\u{327}", "é\u{327}", "e\u{327}\u{301}", "É\u{327}", "i", "İ", "I\u{307}", "i\u{307}",
            "ı", "I", "ΐ", "Σ", "ς", "σ", "👩🏽‍💻", "👩", "💻", "👩🏽", "🦊", "👩‍👩‍👧", "文\u{fe00}", "文",
            "葛\u{e0100}", "𠀀", "ㄅ", "가", "가", "ａ", "Ａ", "a", "👋🏽", "Å", "Å", "ᾶ", "1️⃣", "1", "x",
            "ָב", " שלום ", "كَ", "か", "が", "か\u{3099}", "Ø", "○", "▶️", "▶", "각", "각", "a\u{34f}",
            "q\u{200D}", "🧭", "文", "あ", "Ā", "\u{600}W",
        ]
        func compare(_ body: NSString, _ query: String, _ exact: Bool) {
            var first = [NSRange]()
            let hits = Search.matches(in: body, query: query, exactCase: exact, first: { first.append($0) })
            let expected = reference(body, query, exact: exact)
            XCTAssertEqual(first, Array(expected.prefix(1)))
            XCTAssertTrue(hits.elementsEqual(expected), query)
        }
        let lead = String(repeating: "X", count: 4187)
        let pad = String(repeating: "Yo ", count: 22)
        for v in samples {
            let body = (lead + samples.map { v + " " + pad + $0 }.joined(separator: "\n")) as NSString
            for q in [v + " " + pad + v, pad + v, v + " " + pad] {
                for exact in [false, true] { compare(body, q, exact) }
            }
        }
        var seed: UInt64 = 23
        func choose(_ n: Int) -> Int {
            seed = seed &* 6364136223846793005 &+ 1
            return Int(seed >> 32) % n
        }
        for i in 0..<9000 {
            let q = (0..<(i < 6500 ? 60 : 4 + choose(10))).map { _ in samples[choose(samples.count)] }.joined()
            let prefix = String(repeating: "文", count: 4050 + choose(100))
            let texts = [
                q, q.uppercased(), q.lowercased(), q.precomposedStringWithCanonicalMapping,
                q.decomposedStringWithCanonicalMapping,
            ]
            compare((prefix + texts.joined(separator: " / ") + "☁️") as NSString, q, i.isMultiple(of: 2))
        }
    }
}

extension SearchTests {
    func testGreekCaseMappingWithAdjacentCombiningMarks() {
        let word = String(repeating: "语言 ", count: 32) + "ᾠ\u{5b8}ב"
        let text = (String(repeating: " ", count: 5000) + word + " " + word.decomposedStringWithCanonicalMapping) as NSString
        let expected = reference(text, word, exact: false)
        XCTAssertEqual(expected.count, 2)
        XCTAssertTrue(Search.matches(in: text, query: word).elementsEqual(expected))
    }

    func testCanonicalSearchSurrogateBoundariesAndCancellation() {
        let original = String(repeating: "👩🏽‍💻 e\u{301} ﬃ ", count: 24)
        let query = String(repeating: "👩🏽‍💻 É FFI ", count: 24)
        let text = (String(repeating: "x", count: 8191) + String(repeating: original, count: 400)) as NSString
        let found = Search.matches(in: text, query: query)
        XCTAssertEqual(found.count, 400)
        XCTAssertTrue(found.elementsEqual(reference(text, query, exact: false)))
        XCTAssertEqual(found.last?.length, original.utf16.count)
        XCTAssertLessThan(found.storageBytes, 1024)
        XCTAssertTrue(Search.matches(in: text, query: query, exactCase: true).isEmpty)
        var checks = 0
        let abort = Search.matches(in: text, query: query + "missing", cancelled: {
            checks += 1
            return checks >= 6
        })
        XCTAssertEqual(checks, 6)
        XCTAssertTrue(abort.isEmpty)
    }

    func testNativeVerificationRejectsHitsInsideExpansions() {
        for glyph in ["ß", "ﬃ", "가", "e\u{301}"] {
            let text = String(repeating: glyph, count: 5000) as NSString
            for q in [String(repeating: "s", count: 65), String(repeating: "ffi", count: 33) + "ff",
                      String(repeating: "É", count: 80), String(repeating: "가", count: 70)] {
                XCTAssertTrue(Search.matches(in: text, query: q).elementsEqual(reference(text, q, exact: false)))
            }
        }
    }
}

extension DocumentTests {
    func testCanonicalHitsMapBackToTableCopyAndFormulaSource() throws {
        let original = String(repeating: "Straße e\u{301}", count: 10)
        let needle = String(repeating: "STRASSE É", count: 10)
        let text = String(repeating: "正文\n\n", count: 3500)
            + "| 字段 | 内容 |\n|---|---|\n| id | \(original) |\n\n"
            + "<details><summary>文字</summary>\n\n\(original) $alpha$ \(original)\n\n</details>"
        let doc = try parse(text)
        let body = ReadingCoordinates(doc, source: false)
        let all = body.matches(query: needle, chinese: true)
        XCTAssertEqual(all.count, 3)
        for hit in all {
            XCTAssertEqual(hit.length, original.utf16.count)
            XCTAssertEqual(doc.copyUTF8(hit), Data(original.utf8))
        }
        let hits = body.matches(query: needle + " 公式 " + needle, chinese: true)
        XCTAssertEqual(hits.count, 1)
        let expected = original + " alpha " + original
        XCTAssertEqual(doc.copyUTF8(try XCTUnwrap(hits.first)), Data(expected.utf8))
    }
}
