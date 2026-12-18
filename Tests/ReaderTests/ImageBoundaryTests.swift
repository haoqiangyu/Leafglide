import Foundation
import XCTest

@testable import ReaderCore

extension SearchTests {
    private func separated(_ chunks: [String]) throws -> ReadingCoordinates {
        var body = ""
        var gaps = [NSRange]()
        var offset = 0
        for chunk in chunks {
            let image = "hidden.png"
            gaps.append(NSRange(location: offset, length: image.utf16.count))
            offset += image.utf16.count + chunk.utf16.count
            body += image + chunk
        }
        let source = try Source(Data(), url: URL(fileURLWithPath: "/tmp/image.md"))
        let doc = Snapshot(source: source, body: body as NSString, blocks: BlockList([]),
                           headings: [], metadata: nil, targets: [:], objects: [],
                           imageFallbacks: gaps, indexAnchors: false)
        return ReadingCoordinates(doc, source: false)
    }

    private func compareGaps(_ chunks: [String], _ query: String, exact: Bool) throws {
        let c = try separated(chunks)
        var offset = 0
        var expected = [NSRange]()
        for chunk in chunks {
            offset += "hidden.png".utf16.count
            for match in reference(chunk as NSString, query, exact: exact) {
                expected.append(NSRange(location: offset + match.location, length: match.length))
            }
            offset += chunk.utf16.count
        }
        var first = [NSRange]()
        let all = c.matches(query: query, chinese: true, exactCase: exact, first: { first.append($0) })
        XCTAssertTrue(all.elementsEqual(expected), "\(query.prefix(40)), \(exact), \(all.count) vs \(expected.count)")
        XCTAssertEqual(first, Array(expected.prefix(1)))
    }

    func testDisjointQueryDoesNotLeakPrefixOrSkipCaseExpansions() throws {
        let q = String(repeating: "s", count: 512)
        let same = String(repeating: "ß", count: 256)
        let parts = [String(q.prefix(400)), String(q.suffix(112)), same,
                     "foo " + same, String(repeating: "ß", count: 512), q + "S", "s" + q + same]
        for exact in [false, true] {
            try compareGaps(parts, q, exact: exact)
            try compareGaps([String(repeating: "é", count: 512), "É" + String(repeating: "e\u{301}", count: 128)],
                            String(repeating: "E\u{301}", count: 129), exact: exact)
        }
    }

    func testImageGapSearchAroundShortRunThresholds() throws {
        for size in [127, 128, 255, 256, 257, 4095, 4096, 4097, 8192] {
            let q = String(repeating: "a", count: 61) + "bcD"
            let gap = String(repeating: "A", count: size - 64) + q.lowercased()
            try compareGaps([gap, q, gap + gap, q.uppercased(), "ß", gap], q, exact: false)
            try compareGaps([gap, q, gap + gap, q.uppercased(), "ß", gap], q, exact: true)
        }
    }

    func testRandomImageGapsAgainstIndependentFoundationResults() throws {
        let words = ["ab", "Straße", "Ä", "a\u{308}", "e\u{301}", "É", "SS", "ß", "ﬃ", "ffi",
                     "文", "👩🏽‍💻e", "K", "a1", "Ａ", "か\u{3099}", "가", "가", "Σ", "ς", "שָ"]
        var seed: UInt64 = 42
        func draw(_ n: Int) -> Int {
            seed = seed &* 6364136223846793005 &+ 1
            return Int(seed >> 32) % n
        }
        for _ in 0..<600 {
            let word = words[draw(words.count)]
            let q = String(repeating: word, count: 32 + draw(96))
            let pre = String(repeating: words[draw(words.count)], count: draw(100))
            let chunks = [q, pre, pre + q + pre, q.uppercased(),
                          q.decomposedStringWithCanonicalMapping, q.precomposedStringWithCanonicalMapping]
            for exact in [true, false] { try compareGaps(chunks, q, exact: exact) }
        }
    }

    func testHiddenImageNamesRemainSearchableOnlyInSource() throws {
        let target = String(repeating: "z", count: 8192) + "end"
        let md = String(repeating: "![](asset.png) x $y$ ", count: 1500) + "\n\n" + target
        let doc = try MarkdownAdapter.parse(Source(Data(md.utf8), url: URL(fileURLWithPath: "/tmp/gaps.md")))
        let packet = try SnapshotPacket()
        try packet.encode(doc)
        for version in [doc, try packet.decode(doc.source)] {
            let c = ReadingCoordinates(version, source: false)
            XCTAssertEqual(c.matches(query: target, chinese: true).map(version.copy), [target])
            XCTAssertEqual(c.matches(query: "公式", chinese: true).count, 1500)
            XCTAssertTrue(c.matches(query: "asset.png", chinese: false).isEmpty)
            XCTAssertTrue(c.matches(query: "Equation  x", chinese: false).isEmpty)
            XCTAssertEqual(ReadingCoordinates(version, source: true).matches(query: "asset.png", chinese: false).count, 1500)
            var stopped = false
            let hits = c.matches(query: "Equation", chinese: false, first: { _ in stopped = true }, cancelled: { stopped })
            XCTAssertTrue(stopped)
            XCTAssertTrue(hits.isEmpty)
        }
    }
}
