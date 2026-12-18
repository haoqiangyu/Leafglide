import XCTest

@testable import ReaderCore

final class SearchTests: XCTestCase {
    func reference(_ text: NSString, _ query: String, exact: Bool) -> [NSRange] {
        var ranges = [NSRange]()
        var cursor = 0
        while cursor < text.length {
            let r = text.range(
                of: query, options: exact ? [] : .caseInsensitive,
                range: NSRange(location: cursor, length: text.length - cursor))
            if r.location == NSNotFound { break }
            let expanded = text.rangeOfComposedCharacterSequences(for: r)
            ranges.append(expanded)
            cursor = NSMaxRange(expanded)
        }
        return ranges
    }
    func testPagedRangesMatchFoundation() {
        let repeated = String(repeating: "aA © K Straße STRASSE K 你好 e\u{301} É 👩🏽‍💻\r\n", count: 400)
        let prefix = String(repeating: "a", count: 8191)
        let text = [prefix, "e\u{301}", prefix, "👩🏽‍💻", repeated, prefix, prefix, "X"].joined() as NSString
        for query in ["a", "e", "é", "STRASSE", "k", "你", "\r", "\n", "X", " "] {
            for exact in [true, false] {
                let options = reference(text, query, exact: exact)
                var starts = [NSRange]()
                let found = Search.matches(in: text, query: query, exactCase: exact, first: { starts.append($0) })
                XCTAssertEqual(starts, Array(options.prefix(1)))
                XCTAssertEqual(found.count, options.count)
                XCTAssertTrue(found.elementsEqual(options), query)
                if let last = options.last { XCTAssertEqual(found.last, last) }
            }
        }
    }
    func testTenMillionHitsAndRandomAccess() {
        let n = 10 << 20
        let text = String(repeating: "x", count: n) as NSString
        let start = ProcessInfo.processInfo.systemUptime
        var latency = -1.0
        let found = Search.matches(
            in: text, query: "X",
            first: { _ in
                latency = ProcessInfo.processInfo.systemUptime - start
            })
        let time = ProcessInfo.processInfo.systemUptime - start
        print(
            "DENSE count \(found.count) indexBytes \(found.storageBytes) firstMs \(latency*1000) totalMs \(time*1000)"
        )
        XCTAssertEqual(found.count, n)
        XCTAssertLessThan(found.storageBytes, 3 << 20)
        for i in stride(from: n - 1, through: 0, by: -257) {
            XCTAssertEqual(found[i], NSRange(location: i, length: 1))
        }
        XCTAssertTrue(Search.matches(in: text, query: "X", exactCase: true).isEmpty)
        var abort = false
        let cancelled = Search.matches(in: text, query: "X", first: { _ in abort = true }, cancelled: { abort })
        XCTAssertTrue(abort)
        XCTAssertTrue(cancelled.isEmpty)
    }
    func testRegularAndIrregularPages() {
        let source =
            (String(repeating: "f ", count: 514) + String(repeating: "fff  xf ", count: 1300)
            + String(repeating: "f   ", count: 400)) as NSString
        let hits = Search.matches(in: source, query: "F")
        XCTAssertEqual(Array(hits), reference(source, "F", exact: false))
        XCTAssertEqual(hits.floorIndex(99) { $0.location }, 49)
    }
}
