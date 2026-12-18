import XCTest

@testable import ReaderCore

extension SearchTests {
    private func compare(_ text: NSString, _ query: String, _ exact: Bool) {
        let expected = reference(text, query, exact: exact)
        var starts = [NSRange]()
        let actual = Search.matches(in: text, query: query, exactCase: exact, first: { starts.append($0) })
        XCTAssertEqual(starts, Array(expected.prefix(1)))
        if !actual.elementsEqual(expected) {
            let i = zip(actual, expected).prefix(while: { $0 == $1 }).count
            XCTFail(
                "query \(query), exact \(exact), at \(i), got \(Array(actual.dropFirst(i).prefix(2))) expected \(Array(expected.dropFirst(i).prefix(2)))"
            )
        }
    }

    func testWindowOverlaps() {
        for word in ["ababa", "Aa", "xyz", "中文", "sS", "GLIDE-END", String(repeating: "a", count: 127) + "b"] {
            for i in 0...word.utf16.count {
                let line = String(repeating: "z", count: 8192 - i) + word + word.lowercased() + word + "e\u{301}"
                compare(line as NSString, word, i.isMultiple(of: 2))
            }
        }
        for n in [4096, 4097, 8192, 16385] {
            let text = (String(repeating: "a", count: n - 1) + "b") as NSString
            for m in [1, 3, 127, 128] {
                compare(text, String(repeating: "a", count: m) + "B", false)
            }
        }
    }

    func testUnicodeRunEdges() {
        var seed: UInt64 = 42
        func roll(_ count: Int) -> Int {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1
            return Int((seed >> 32) % UInt64(count))
        }
        let parts = [
            "ß", "ﬃ", "ſ", "K", "É", "e\u{301}", "👩🏽‍💻", "1️⃣", "文\u{fe00}", "\r\n", "\u{0600}", "\u{301}", "\u{200d}",
            "𠀀",
        ]
        let runs = ["1e", "aAa", "SS", "ffI", "K", "中文", "文a", "a", "e", "SE", "eS"]
        let text =
            (0..<950).map { _ in
                parts[roll(parts.count)] + String(repeating: runs[roll(runs.count)], count: roll(45))
            }.joined() as NSString
        for query in runs + ["aA", "S", "文", "É", "1", "a1", "eK", "sss", "aSS", "ssA", "ssSSE"] {
            for exact in [true, false] { compare(text, query, exact) }
        }
    }

    func testFullPagesWithIrregularTail() {
        let run = String(repeating: "aA", count: 4096)
        for tail in ["a", "a\u{301}", "aAaaBaaaCX", "👩🏽‍💻"] {
            let text = (run + tail + run + tail) as NSString
            compare(text, "a", false)
            compare(text, "a", true)
        }
    }

    func testPackedIrregularMillions() {
        let n = 1_048_575
        let hits = Search.matches(in: String(repeating: "aAaaBaaaCX", count: n) as NSString, query: "a")
        XCTAssertEqual(hits.count, n * 7)
        XCTAssertLessThanOrEqual(hits.storageBytes, 16 << 20)
        let offsets = [0, 1, 2, 3, 5, 6, 7]
        for i in stride(from: hits.count - 1, through: 0, by: -257) {
            let location = 10 * (i / 7) + offsets[i % 7]
            XCTAssertEqual(hits[i], NSRange(location: location, length: 1))
            XCTAssertEqual(hits.floorIndex(location) { $0.location }, i)
        }
    }

    func testPackedPagesAcrossStorageBoundaries() {
        let unit = "ée\u{301}XXéX"
        let n = 90_001
        let hits = Search.matches(in: String(repeating: unit, count: n) as NSString, query: "é")
        XCTAssertEqual(hits.count, n * 3)
        guard hits.count == n * 3 else { return }
        let offsets = [0, 1, 5]
        for i in hits.indices {
            let expected = NSRange(location: (i / 3) * 7 + offsets[i % 3], length: i % 3 == 1 ? 2 : 1)
            if hits[i] != expected {
                XCTFail("Incorrect range at \(i)")
                return
            }
        }
    }

    func testVariableWidthsAndUnorderedLiterals() {
        let text = String(repeating: "Straße STRASSE e\u{301} É ", count: 1723) as NSString
        for term in ["strasse", "É", "ß"] { compare(text, term, false) }
        let a = NSRange(location: Int(UInt32.max), length: Int(UInt32.max))
        let b = NSRange(location: 0, length: 0)
        let c = NSRange(location: 1, length: 2)
        let mixed: SearchHits = [a, b, c, b, a]
        XCTAssertEqual(Array(mixed), [a, b, c, b, a])
    }

    func testCancelledBetweenWindows() {
        let text = String(repeating: "ababa", count: 50000) as NSString
        for query in ["ababa", "never", "a"] {
            var checks = 0
            let hits = Search.matches(
                in: text, query: query,
                cancelled: {
                    checks += 1
                    return checks >= 5
                })
            XCTAssertEqual(checks, 5)
            XCTAssertTrue(hits.isEmpty)
        }
    }

    func testGrowingUnicodeWindowsAndDigitNeighbors() {
        let text = String(repeating: "العربية 1 café ０ e\u{301} 👩🏽‍💻 ０ １ ① 𝟙 ١ १ ", count: 1000) as NSString
        for q in ["1", "É", "١", "0", "café", "العربية", "①", "not present"] {
            for exact in [true, false] { compare(text, q, exact) }
        }
        for length in [2046, 2047, 2048, 2049, 4095, 8191, 8192, 8193, 16383, 16384] {
            let a = String(repeating: "א", count: length)
            let body = ["", "1️⃣a", "1\u{301}", "e\u{301}1", "SAß1\u{200d}a", "1"].joined(separator: a) as NSString
            for q in ["1", "É", "SASS", "a", "1a"] { compare(body, q, false) }
        }
    }

    func testCancellationDuringLongMiss() {
        let body = String(repeating: "👩🏽‍💻", count: 80000) as NSString
        var checks = 0
        let result = Search.matches(
            in: body, query: "你好É",
            cancelled: {
                checks += 1
                return checks >= 4
            })
        XCTAssertTrue(result.isEmpty)
        XCTAssertEqual(checks, 4)
    }

}
