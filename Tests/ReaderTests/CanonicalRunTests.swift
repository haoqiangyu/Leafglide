import Foundation
import XCTest

@testable import ReaderCore

extension SearchTests {
    func testAlignedPagePairsArePositiveSystemMatches() throws {
        for value in 0..<256 {
            let a = String(Unicode.Scalar(value)!)
            let b = String(Unicode.Scalar(value ^ 0x20)!)
            let ok = try Search.aligned(a as NSString, start: 0, query: b, exact: false, cancelled: { false })
            if ok {
                XCTAssertNotNil(a.range(of: b, options: [.caseInsensitive, .widthInsensitive]), "\(value)")
                XCTAssertEqual((a as NSString).range(of: b, options: .caseInsensitive), NSRange(location: 0, length: 1))
            }
            XCTAssertFalse(try Search.aligned(a as NSString, start: 0, query: b, exact: true, cancelled: { false }))
        }
        for i in [2047, 2048, 8191, 8192] {
            let a = String(repeating: "中", count: i) + "👩🏽‍💻\nRésumé ÀÉ × ÷ e\u{301}"
            let b = a.uppercased()
            XCTAssertTrue(try Search.aligned(("--" + a) as NSString, start: 2, query: b, exact: false, cancelled: { false }))
            XCTAssertFalse(try Search.aligned(("--" + a) as NSString, start: 2, query: b, exact: true, cancelled: { false }))
            XCTAssertFalse(try Search.aligned(a as NSString, start: 1, query: b, exact: false, cancelled: { false }))
        }
    }

    func testWholeRangeAndSuffixPreserveOtherPossibleMatches() throws {
        let run = String(repeating: "é中", count: 8300)
        for (raw, query) in [(run, run.uppercased()), ("ß" + run + "!", "SS" + run),
                             ("👩🏽‍💻" + run, "💻" + run), ("𝄞" + run, run.uppercased()),
                             ("e\u{301}" + run, "é" + run + "x"), (run + "×", run + "÷")] {
            let text = raw as NSString
            for exact in [true, false] {
                let expected = reference(text, query, exact: exact)
                XCTAssertEqual(Array(Search.matches(in: text, query: query, exactCase: exact)), expected)
            }
            let headings = [Heading(id: "1", title: raw, level: 1, block: 0)]
            let match = raw.range(of: query, options: [.caseInsensitive, .widthInsensitive]) != nil
            XCTAssertEqual(try JumpQuery.resolve(query, headings: headings, lines: 1), .matches(match ? [0] : []))
        }
    }

    func testAlignedComparisonCanCancelInsideMillionUnitMatch() throws {
        let text = String(repeating: "🧭ÆÉ", count: 275000)
        let query = String(repeating: "🧭æé", count: 275000)
        var checks = 0
        func stop() -> Bool {
            checks += 1
            return checks >= 50
        }
        let hits = Search.matches(in: text as NSString, query: query, first: { _ in XCTFail() }, cancelled: stop)
        XCTAssertTrue(hits.isEmpty)
        XCTAssertEqual(checks, 50)
        checks = 0
        let headings = [Heading(id: "1", title: text, level: 1, block: 0)]
        XCTAssertThrowsError(try JumpQuery.resolve(query, headings: headings, lines: 1, cancelled: stop)) {
            XCTAssertTrue($0 is CancellationError)
        }
        XCTAssertEqual(checks, 50)
    }

    func testReplayPreservesStableOrderAndSourceOffsets() throws {
        // A starter and its marks may share the same precomposed scalar.
        // Include non-BMP marks, equal classes, a following expansion and EOF.
        let forms = ["\u{300}", "\u{301}", "\u{315}", "\u{327}", "\u{5b8}", "\u{1d16d}", "\u{345}", "\u{f71}"]
        for n in [510, 511, 512, 513, 514, 2047, 2048, 8193, 32769] {
            let input = "Ǻ" + (0..<n).map { forms[($0 * 7 + $0 / 15) % forms.count] }.joined()
            let raw = input + "𝄞ß" + input
            let text = raw as NSString
            var expected = [(value: UInt32, location: Int, ccc: UInt8)]()
            var offset = 0
            var first = 0
            for scalar in raw.unicodeScalars {
                for unit in String(scalar).decomposedStringWithCanonicalMapping.unicodeScalars {
                    let ccc = unit.properties.canonicalCombiningClass.rawValue
                    if ccc == 0 {
                        expected[first...].sort { $0.ccc < $1.ccc }
                        first = expected.count + 1
                    }
                    expected.append((unit.value, offset, ccc))
                }
                offset += scalar.utf16.count
            }
            expected[first...].sort { $0.ccc < $1.ccc }
            var stream = Search.CanonicalStream(text, 0..<text.length, options: [])
            for want in expected {
                let unit = try XCTUnwrap(stream.next { false })
                if unit.value != want.value || unit.position != want.location {
                    return XCTFail("Difference in a run of \(n) marks at \(want.location)")
                }
            }
            XCTAssertNil(try stream.next { false })
        }
    }

    func testLongRunPrefixAndBarrierCannotHideAnAdjacentMatch() throws {
        let marks = String(repeating: "\u{301}\u{300}", count: 30000) + "\u{327}\u{5b8}\u{327}"
        let prefix = "a" + marks + "b\n"
        let text = prefix as NSString
        for n in [0, 1, 2, 5, 511] {
            var stream = Search.CanonicalStream(text, 0..<text.length, options: [], maxMarks: n)
            let leading = [0x5b8, 0x327, 0x327] + (0..<512).map { $0.isMultiple(of: 2) ? 0x301 : 0x300 }
            let expected: [UInt32] = [97] + leading.prefix(n).map { UInt32($0) } + [.max, 98, 10]
            var actual = [UInt32]()
            while let item = try stream.next({ false }) { actual.append(item.value) }
            XCTAssertEqual(actual, expected)
        }
        for n in [64, 17000] {
            let word = String(repeating: "ü", count: n)
            let source = (prefix + word + "\n" + prefix + word) as NSString
            let length = prefix.utf16.count
            let expected = [NSRange(location: length, length: n), NSRange(location: length * 2 + n + 1, length: n)]
            XCTAssertEqual(Array(Search.matches(in: source, query: word.uppercased())), expected)
        }
    }

    func testRunCancellationDuringCollectionAndReplay() throws {
        let source = ("é" + String(repeating: "\u{301}\u{327}", count: 32768)) as NSString
        for (limit, check) in [(0, 5), (512, 5), (512, 23), (512, 44)] {
            var stream = Search.CanonicalStream(source, 0..<source.length, options: [], maxMarks: limit)
            var checks = 0
            XCTAssertThrowsError(try {
                while try stream.next({ checks += 1; return checks >= check }) != nil {}
            }()) { XCTAssertTrue($0 is CancellationError) }
            XCTAssertEqual(checks, check)
        }
    }
}
