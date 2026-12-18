import Foundation
import XCTest

@testable import ReaderCore

extension SearchTests {
    func testLongNeedlesAcrossPagesAndCodeUnitThresholds() {
        for m in [129, 257, 8191, 8192, 8193, 65535, 65536, 65537, 131073] {
            let padding = String(repeating: "汉", count: m - 1)
            let needle = padding + "Z"
            let head = String(repeating: "汉", count: 65523)
            let hay = (head + padding + "z" + needle + padding + "X") as NSString
            let first = NSRange(location: 65523, length: m)
            let second = NSRange(location: NSMaxRange(first), length: m)
            var calls = [NSRange]()
            let hits = Search.matches(in: hay, query: needle, first: { calls.append($0) })
            XCTAssertEqual(calls, [first])
            XCTAssertEqual(Array(hits), [first, second])
            XCTAssertEqual(Array(Search.matches(in: hay, query: needle, exactCase: true)), [second])
        }
    }

    func testPastedRowsAndComplexNeighborsUseOriginalCoordinates() {
        let line = String(repeating: "A\t二 中\r\n", count: 40)
        let mixed = "👩🏽‍💻 ß e\u{301} " + String(repeating: "·", count: 4100)
        let text = (line + mixed + "\n" + line + line + mixed + line) as NSString
        for q in [line, line + "👩🏽‍💻", "\nA", "\r", "\r\n", "\t二", "中\r\nA", "SS É"] {
            for exact in [true, false] {
                let expected = reference(text, q, exact: exact)
                XCTAssertTrue(Search.matches(in: text, query: q, exactCase: exact).elementsEqual(expected))
            }
        }
        let long = String(repeating: "ABC汉", count: 17000)
        let head = "👩🏽‍💻\tß\n"
        let raw = (head + long + "\n" + head + long.lowercased() + "\n🧭") as NSString
        let first = NSRange(location: head.utf16.count, length: long.utf16.count)
        let next = NSRange(location: NSMaxRange(first) + 1 + head.utf16.count, length: first.length)
        XCTAssertEqual(Array(Search.matches(in: raw, query: long)), [first, next])
        XCTAssertEqual(Array(Search.matches(in: raw, query: long, exactCase: true)), [first])
    }

    func testLongQueryCancellationDuringSetupAndScan() {
        let body = String(repeating: "汉", count: 1 << 20) as NSString
        for n in [512, 65536, 65537, 131072] {
            let needle = String(repeating: "汉", count: n)
            var checks = 0
            let stopped = Search.matches(in: body, query: needle + "z", cancelled: {
                checks += 1
                return checks == 5
            })
            XCTAssertEqual(checks, 5)
            XCTAssertTrue(stopped.isEmpty)
            var abort = false
            let cancelled = Search.matches(in: body, query: needle, first: { _ in abort = true }, cancelled: { abort })
            XCTAssertTrue(abort)
            XCTAssertTrue(cancelled.isEmpty)
        }
    }
}

extension SearchTests {
    func testCriticalCutsAndPeriodsMatchFoundation() {
        var seed: UInt64 = 7
        func random(_ n: Int) -> Int {
            seed = seed &* 6364136223846793005 &+ 1
            return Int(seed >> 32) % n
        }
        let bytes = Array("AaBbCc".utf8)
        func sample(_ size: Int) -> String {
            String(decoding: (0..<size).map { _ in bytes[random(6)] }, as: UTF8.self)
        }
        for i in 0..<12000 {
            var q = sample(random(34) + 1)
            if i.isMultiple(of: 5) { q = String(repeating: q, count: random(4) + 1) }
            let text = ("--" + sample(random(100)) + q.uppercased() + q + q.lowercased() + "--") as NSString
            let exact = i.isMultiple(of: 2)
            var ranges = [NSRange]()
            let complete = Search.largeMatches(
                text, within: 2..<(text.length - 2), pattern: q as NSString, exact: exact,
                cancelled: { false }, record: { ranges.append($0) })
            XCTAssertTrue(complete)
            XCTAssertEqual(ranges, reference(text, q, exact: exact))
        }
    }
}

extension DocumentTests {
    func testPastedTextInTableFormulaAndFoldedDetails() throws {
        let phrase = String(repeating: "中a", count: 200)
        let table = "| 名称 | 内容 |\n| --- | --- |\n| 记录 | \(phrase) |\n\n"
        let formula = "\(phrase) $x+y$ \(phrase)"
        let text = "# Header\n\n" + String(repeating: "多语言一段\n\n", count: 1800) + table
            + "<details><summary>折叠</summary>\n\n" + formula + "\n\n</details>"
        let doc = try parse(text)
        let body = ReadingCoordinates(doc, source: false)
        let raw = ReadingCoordinates(doc, source: true)
        let hits = body.matches(query: phrase, chinese: true)
        XCTAssertEqual(hits.count, 3)
        XCTAssertEqual(hits.map(doc.copy), [phrase, phrase, phrase])
        let projected = body.matches(query: phrase + " 公式 " + phrase, chinese: true)
        let hit = try XCTUnwrap(projected.first)
        XCTAssertEqual(projected.count, 1)
        let expected = phrase + " x+y " + phrase
        XCTAssertEqual(doc.copy(hit), expected)
        XCTAssertEqual(doc.copyUTF8(hit), Data(expected.utf8))
        XCTAssertEqual(raw.matches(query: formula, chinese: true).count, 1)
        XCTAssertTrue(body.matches(query: formula, chinese: true).isEmpty)
        XCTAssertEqual(body.matches(query: "记录\t" + phrase, chinese: true).count, 1)
    }
}

extension SearchTests {
    func testPunctuationAndCaseExpansionAcrossLongRuns() {
        let unit = "记录，测试。「中文」——：ＡＢＣ １２３ 〇 㐀"
        let text = (String(repeating: unit + "\n", count: 280)
            + String(repeating: "É Straße 今天：晴。（20℃）\n", count: 250)) as NSString
        for q in ["记录，测试。", "「中文」——：", "ａｂｃ", "１２３", "晴。", "㐀", "STRASSE 今天：", "〇"] {
            for exact in [false, true] {
                let actual = Search.matches(in: text, query: q, exactCase: exact)
                XCTAssertTrue(actual.elementsEqual(reference(text, q, exact: exact)), q)
            }
        }
        let word = String(repeating: "使用说明，测试「引号」！\r\n", count: 16)
        for offset in [1, 90, 202, 401] {
            let prefix = String(repeating: "a", count: 8192 - offset)
            let value = [prefix, word, "Straße ", word, "SS ", word, "ß ", word, "é"].joined() as NSString
            for query in [word, word + "ss", "SS " + word, "strasse " + word] {
                for exact in [false, true] {
                    XCTAssertTrue(Search.matches(in: value, query: query, exactCase: exact)
                        .elementsEqual(reference(value, query, exact: exact)))
                }
            }
        }
    }
}
