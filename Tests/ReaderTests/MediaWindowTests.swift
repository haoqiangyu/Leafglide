import Foundation
import XCTest

@testable import ReaderCore

extension SearchTests {
    private func reading(_ body: String, _ objects: [NSRange], _ images: [NSRange] = []) throws -> ReadingCoordinates {
        let source = try Source(Data(), url: URL(fileURLWithPath: "/example.md"))
        return ReadingCoordinates(
            Snapshot(source: source, body: body as NSString, blocks: BlockList([]), headings: [],
                     metadata: nil, targets: [:], objects: objects.map { ($0, "hidden") },
                     imageFallbacks: images, indexAnchors: false), source: false)
    }

    func testMediaPrefixWithPartialNonoverlappingHit() throws {
        for n in 65531...65537 {
            let run = String(repeating: "a", count: n)
            let read = try reading(run + "ƒ" + run, [NSRange(location: n, length: 1)])
            for m in [1, 2, 3, 5, 129] {
                let q = String(repeating: "a", count: m)
                let hits = read.matches(query: q, chinese: false)
                XCTAssertEqual(hits.count, 2 * (n / m) + (m == 1 ? 1 : 0))
                XCTAssertEqual(hits[n / m - 1], NSRange(location: n / m * m - m, length: m))
                XCTAssertEqual(hits.last, NSRange(location: n + 1 + n / m * m - m, length: m))
                let cross = read.matches(query: q + "Equation" + q, chinese: false)
                XCTAssertEqual(Array(cross), [NSRange(location: n - m, length: m * 2 + 1)])
            }
        }
    }

    func testMediaSeamsInsideLabelsAndCombiningClusters() throws {
        let suffix = String(repeating: "🧭", count: 20000)
        for n in 32751...32772 {
            let left = String(repeating: "x", count: n) + "e\u{301}"
            let read = try reading(left + "Mermaidƒ" + suffix, [
                NSRange(location: n + 2, length: 7), NSRange(location: n + 9, length: 1),
            ])
            for (q, offset, size) in [
                ("ÉMermaid diagramEquation🧭", 0, 12), ("a", 2, 7),
                ("gramEq", 2, 8), ("iagramEquation", 2, 8), ("on🧭", 9, 3),
            ] {
                var first = [NSRange]()
                let hits = read.matches(query: q, chinese: false, first: { first.append($0) })
                XCTAssertEqual(first, [NSRange(location: n + offset, length: size)])
                XCTAssertEqual(hits.count, q == "a" ? 2 : 1)
                if q == "a" { XCTAssertEqual(hits.last, NSRange(location: n + 9, length: 1)) }
            }
            XCTAssertTrue(read.matches(query: "émermaid diagram", chinese: false, exactCase: true).isEmpty)
        }
    }

    func testDenseMediaNonOverlapAndFallbackBoundaries() throws {
        let n = 40001
        let run = String(repeating: "ƒ", count: n)
        let objects = (0..<n).map { NSRange(location: $0, length: 1) }
        let read = try reading(run + "xyxyx", objects, [NSRange(location: n + 1, length: 1)])
        for m in [2, 3, 11, 513] {
            let hits = read.matches(query: String(repeating: "Equation", count: m), chinese: false)
            XCTAssertEqual(hits.count, n / m)
            XCTAssertTrue(hits.enumerated().allSatisfy { $1 == NSRange(location: $0 * m, length: m) })
        }
        XCTAssertEqual(Array(read.matches(query: "xyx", chinese: true)), [NSRange(location: n + 2, length: 3)])
        var stop = false
        XCTAssertTrue(read.matches(query: "式公", chinese: true, first: { _ in stop = true },
                                   cancelled: { stop }).isEmpty)
        XCTAssertTrue(stop)
    }
}
