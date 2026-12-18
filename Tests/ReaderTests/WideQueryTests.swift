import Foundation
import XCTest

@testable import ReaderCore

extension SearchTests {
    func testLongMixedPastesWithOffsetsAndTwoAdjacentMatches() throws {
        for (unit, pasted, n) in [
            ("é", "E\u{301}", 8192), ("é", "E\u{301}", 32768), ("👩🏽‍💻", "👩🏽‍💻", 9400),
            ("ß", "SS", 33000), ("ﬃ", "FFI", 5600), ("가", "가", 32768),
            ("é\u{327}", "E\u{327}\u{301}", 22000), ("文Σ", "文ς", 8400),
        ] {
            let original = "q" + String(repeating: unit, count: n) + "z"
            let query = "Q" + String(repeating: pasted, count: n) + "Z"
            let prefix = String(repeating: ".", count: 8191)
            let document = (prefix + original + original + "☘") as NSString
            let first = NSRange(location: 8191, length: original.utf16.count)
            let expected = [first, NSRange(location: NSMaxRange(first), length: first.length)]
            var published = [NSRange]()
            let all = Search.matches(in: document, query: query, first: { published.append($0) })
            XCTAssertEqual(published, [first])
            XCTAssertEqual(Array(all), expected, unit)
            XCTAssertEqual(Array(all), reference(document, query, exact: false))
            XCTAssertTrue(Search.matches(in: document, query: query, exactCase: true).isEmpty)
            XCTAssertEqual(document.substring(with: first), original)
        }
    }

    func testMixedQueryCancellationBeforeAndAfterFirstResult() throws {
        let unit = String(repeating: "e\u{301}", count: 66000)
        let q = String(repeating: "É", count: 65536) + "Z"
        let text = (unit + "z") as NSString
        let headings = [Heading(id: "1", title: text as String, level: 1, block: 0)]
        for threshold in [5, 20, 33] {
            var count = 0
            func stop() -> Bool {
                count += 1
                return count >= threshold
            }
            XCTAssertThrowsError(try JumpQuery.resolve(q, headings: headings, lines: 1, cancelled: stop)) {
                XCTAssertTrue($0 is CancellationError)
            }
            XCTAssertEqual(count, threshold)
            count = 0
            XCTAssertTrue(Search.matches(in: text, query: q, cancelled: stop).isEmpty)
            XCTAssertEqual(count, threshold)
        }
        var first = false
        let hits = Search.matches(in: text, query: q, first: { _ in first = true }, cancelled: { first })
        XCTAssertTrue(hits.isEmpty)
        XCTAssertTrue(first)
    }

    func testWideOutlineInputAgainstSystemCaseAndWidthRules() throws {
        let options: NSString.CompareOptions = [.caseInsensitive, .widthInsensitive]
        let tokens = ["ｶﾞ", "ガ", "ﾊﾟ", "パ", "é", "e\u{301}", "Ｚ", "z", "ᾡ", "ᾡ\u{5b8}", "👩🏽‍💻", "가", "가", "ß", "ﬃ"]
        let prefix = String(repeating: "a🧭", count: 5500)
        for token in tokens {
            let query = "`" + prefix + token + "END"
            let variations = [token, token.uppercased(), token.folding(options: options, locale: nil),
                              token.decomposedStringWithCanonicalMapping, "!", token + "X"]
            let titles = variations.map { "lead`" + prefix + $0 + "End" }
            let headings = titles.enumerated().map { Heading(id: String($0), title: $1, level: 1, block: $0) }
            let expected = titles.indices.filter { titles[$0].range(of: query, options: options) != nil }
            XCTAssertEqual(try JumpQuery.resolve(query, headings: headings, lines: titles.count), .matches(expected), token)
        }
    }

    func testRollingFilterDifferential() throws {
        let parts = [
            "Å", "é", "E\u{301}", "e\u{301}\u{327}", "ß", "ss", "ガ", "ｶﾞ", "K", "İ", "ffi", "ﬃ", "中",
            "a", "A", "ς", "가", "가", "👩🏽‍💻", "文\u{fe00}", "𠀀", "葛\u{e0100}", "q\u{200D}", "🧭", "İ", "1️⃣",
        ]
        var seed: UInt64 = 287
        func pick() -> String {
            seed = seed &* 6364136223846793005 &+ 1
            return parts[Int(seed >> 32) % parts.count]
        }
        for i in 0..<1000 {
            let raw = (0..<(i % 23 + 2)).map { _ in pick() }.joined()
            let q = [raw, raw.uppercased(), raw.decomposedStringWithCanonicalMapping][i % 3]
            let source = ["-", pick(), raw, "|", raw.uppercased(), "|", q, "|", raw.lowercased(), "-"].joined() as NSString
            let exact = i.isMultiple(of: 2)
            let options: NSString.CompareOptions = exact ? [] : [.caseInsensitive]
            let key = try Search.WidePattern(q, options: options, cancelled: { false })
            XCTAssertTrue(key.supported)
            var results = [NSRange]()
            let done = try key.scan(source, within: 0..<source.length, options: options, cancelled: { false }) { start, _ in
                let r = source.range(of: q, options: options.union(.anchored), range: NSRange(location: start, length: source.length - start))
                guard r.location == start else { return nil }
                let hit = source.rangeOfComposedCharacterSequences(for: r)
                results.append(hit)
                return NSMaxRange(hit)
            }
            XCTAssertTrue(done)
            XCTAssertEqual(results, reference(source, q, exact: exact), "\(i) \(q)")
        }
    }
}

extension SearchTests {
    func testPartialLatinExpansionsOnlyMatchCompleteSourceCharacters() throws {
        let parts = [("ß", "ss"), ("ẞ", "ss"), ("ﬀ", "ff"), ("ﬁ", "fi"), ("ﬂ", "fl"),
                     ("ﬃ", "ffi"), ("ﬄ", "ffl"), ("ﬅ", "st"), ("ﬆ", "st")]
        for (glyph, letters) in parts {
            for n in [32, 8300] {
                let word = String(repeating: glyph, count: n)
                let paste = String(repeating: letters, count: n)
                let whole = word + " " + word
                let source = (String(repeating: ".", count: 4097) + whole) as NSString
                let heading = Heading(id: "1", title: source as String, level: 1, block: 0)
                // Distinct leading and trailing separators prevent a costly
                // series of near misses even in the native reference.
                for q in [paste, "." + String(paste.dropFirst()) + " ", " " + String(paste.dropLast())] {
                    let expected = reference(source, q, exact: false)
                    XCTAssertEqual(Array(Search.matches(in: source, query: q)), expected, glyph)
                    let found = heading.title.range(of: q, options: [.caseInsensitive, .widthInsensitive]) != nil
                    XCTAssertEqual(try JumpQuery.resolve(q, headings: [heading], lines: 1), .matches(found ? [0] : []))
                }
            }
        }
        for n in [150, 33000] {
            let text = String(repeating: "ß", count: 2 * n) + " " + "S" + String(repeating: "ß", count: n)
            let query = String(repeating: "s", count: 2 * n + 1)
            let last = NSRange(location: 2 * n + 1, length: n + 1)
            XCTAssertEqual(Array(Search.matches(in: text as NSString, query: query)), [last])
        }
    }
}
