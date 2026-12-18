import Foundation
import XCTest

@testable import ReaderCore

final class LinePositionsTests: XCTestCase {
    private let url = URL(fileURLWithPath: "/tmp/line-positions.md")

    func testPageEscapesDoNotShiftFollowingPages() throws {
        var expected = [Int]()
        var positions = LinePositions()
        for page in 0..<64 {
            let base = page * 200000
            for i in 0..<256 {
                let boundary = [1, 2, 128, 254, 255, 256][page % 6]
                let value = i == 0 ? base : base + 65535 + i - boundary
                positions.append(value)
                expected.append(value)
            }
        }
        XCTAssertEqual(Array(positions), expected)
        for (i, value) in expected.enumerated() {
            XCTAssertEqual(positions.floorIndex(value), i)
            XCTAssertEqual(positions.floorIndex(value - 1), max(i - 1, 0))
        }
        var subset = LinePositions()
        subset.append(0)
        subset.append(contentsOf: positions[0..<300])
        subset.append(contentsOf: positions[1528...])
        XCTAssertEqual(Array(subset), [0] + Array(expected.prefix(300)) + Array(expected.dropFirst(1528)))
    }

    func testLateUnicodeAfterASCIIAndSkippedBOM() throws {
        for i in [0, 1, 254, 255, 256, 257, 8191, 300000] {
            let prefix = String(repeating: "abc\r\n", count: i)
            let text = prefix + "👩🏽‍💻第1行\r\n\n汉字\n尾"
            let bytes = Data(("\u{feff}" + text).utf8)
            let source = try Source(bytes, url: url)
            let reused = try Source(bytes, url: url, digest: source.digest, reuse: source.index)
            for s in [source, reused] {
                XCTAssertEqual(s.lineBytes.count, i + 4)
                XCTAssertEqual(s.lineBytes[i], 5 * i)
                XCTAssertEqual(s.lineOffsets[i], 5 * i)
                let line = "👩🏽‍💻第1行\r\n"
                XCTAssertEqual(s.lineBytes[i + 1], 5 * i + line.utf8.count)
                XCTAssertEqual(s.lineOffsets[i + 1], 5 * i + line.utf16.count)
                XCTAssertEqual(s.previewLine(i), "👩🏽‍💻第1行")
                XCTAssertEqual(s.previewLine(i + 1), "")
                XCTAssertEqual(s.previewLine(i + 3), "尾")
                XCTAssertEqual(s.utf16(try XCTUnwrap(s.lineBytes.last)), s.lineOffsets.last)
            }
        }
    }

    func testMaximumLinesFitPackedIndexAndOneMoreIsRejected() throws {
        for token in ["\n", "字\n", "🧭\r\n"] {
            let bytes = Data(String(repeating: token, count: 599999).utf8)
            let source = try Source(bytes, url: url)
            XCTAssertEqual(source.lineBytes.count, 600000)
            XCTAssertEqual(source.lineOffsets.last, 599999 * token.utf16.count)
            XCTAssertLessThanOrEqual(source.index.cost, PackedSnapshot.indexLimit)
            if token == "\n" { XCTAssertEqual(source.index.cost, source.lineBytes.byteCost) }
            XCTAssertThrowsError(try Source(bytes + Data([10]), url: url)) {
                guard case Failure.complexity = $0 else { return XCTFail("Expected the line limit") }
            }
        }
    }

    func testPackedSourceRevalidatesDigestBeforeReusingCoordinates() throws {
        let prefix = String(repeating: "汉🚀\n", count: 520000)
        let data = Data(prefix.utf8)
        let s = try Source(data, url: url)
        let copy = try Source(data, url: url, digest: s.digest, reuse: s.index)
        XCTAssertEqual(copy.lineBytes, s.lineBytes)
        XCTAssertEqual(copy.lineOffsets, s.lineOffsets)
        XCTAssertNotEqual(copy.revision, s.revision)
        var changed = data
        changed[7] = 32
        let reference = try Source(changed, url: url)
        let next = try Source(changed, url: url, digest: reference.digest, reuse: s.index)
        XCTAssertEqual(next.lineBytes.count + 1, s.lineBytes.count)
        XCTAssertEqual(next.lineBytes, reference.lineBytes)
        XCTAssertEqual(next.lineOffsets, reference.lineOffsets)
    }

    func testLongLinesDivergeInByteAndUTF16Space() throws {
        var input = ""
        var bytes = [0]
        var units = [0]
        var b = 0
        var u = 0
        for i in 0..<1025 {
            let value = i % 256 == 95 ? String(repeating: "字", count: 30000)
                : (i % 256 == 180 ? String(repeating: "🧭", count: 24000) : "a")
            input += value + "\n"
            b += value.utf8.count + 1
            u += value.utf16.count + 1
            bytes.append(b)
            units.append(u)
        }
        let source = try Source(Data(input.utf8), url: url)
        XCTAssertEqual(Array(source.lineBytes), bytes)
        XCTAssertEqual(Array(source.lineOffsets), units)
        for i in bytes.indices { XCTAssertEqual(source.utf16(bytes[i]), units[i]) }
    }

    @MainActor func testInactiveCacheChargesLineStorageAndEvictsByCost() throws {
        let cache = SnapshotCache()
        let data = Data(("~~~\n" + String(repeating: "字\n", count: 470000) + "~~~\n").utf8)
        for i in 0..<5 {
            let path = url.appendingPathExtension(String(i))
            let doc = try MarkdownAdapter.parse(Source(data, url: path))
            let cost = try XCTUnwrap(doc.inactiveCost)
            XCTAssertGreaterThanOrEqual(cost, doc.source.index.cost + data.count * 2 + doc.body.length * 2)
            cache.store(doc, preserve: false)
            XCTAssertEqual(cache.count, min(i + 1, 3))
            XCTAssertLessThanOrEqual(cache.totalCost, 48 << 20)
        }
        XCTAssertNil(cache.take(url.appendingPathExtension("1"), preserve: false))
        let last = try XCTUnwrap(cache.take(url.appendingPathExtension("4"), preserve: false))
        XCTAssertEqual(last.source.previewLine(469999), "字")
        cache.applyPressure(.critical)
        XCTAssertEqual(cache.totalCost, 0)
        cache.store(last, preserve: false)
        XCTAssertEqual(cache.count, 0)
    }
}

extension LinePositionsTests {
    func testRealPacketWithHalfMillionMixedLinesRestoresFinalLineAndCopy() throws {
        let text = "~~~\n" + String(repeating: "字🚀\n", count: 520000) + "end🧭\n~~~\n"
        let bytes = Data(text.utf8)
        let source = try Source(bytes, url: url)
        let document = try MarkdownAdapter.parse(source)
        let packed = try XCTUnwrap(PackedSnapshot(document, cancelled: { false }))
        let index = try XCTUnwrap(packed.index)
        XCTAssertLessThanOrEqual(index.cost, 3 << 20)
        let current = try Source(bytes, url: url, digest: source.digest, reuse: index)
        let restored = try XCTUnwrap(packed.restore(current, cancelled: { false }))
        let row = 520001
        XCTAssertEqual(restored.source.previewLine(row), "end🧭")
        XCTAssertEqual(restored.source.lineBytes[row], 4 + 520000 * 8)
        XCTAssertEqual(restored.source.lineOffsets[row], 4 + 520000 * 4)
        let hit = restored.body.range(of: "end🧭")
        XCTAssertNotEqual(hit.location, NSNotFound)
        XCTAssertEqual(restored.copyUTF8(hit), Data("end🧭".utf8))
        XCTAssertEqual(restored.sourcePosition(hit.location), document.sourcePosition(hit.location))
    }

    @MainActor func testInactiveBudgetEvictsBeforeTheThirdEntryWhenNeeded() throws {
        let cache = SnapshotCache()
        let input = Data("𝄞".utf8)
        // Model many references sharing a long destination. The accounting
        // must be conservative even if Swift coalesces equal String storage.
        let destination = String(repeating: "x", count: 1800)
        let spans = (0..<10000).map { Span(range: NSRange(location: $0, length: 1), style: .link(destination)) }
        let range = NSRange(location: 0, length: spans.count)
        let block = Block(range: range, source: 0..<input.count, kind: .paragraph, spans: spans,
                          folds: [], mappings: [], fingerprint: 0, spanGroups: Block.spanGroups(spans))
        let body = String(repeating: "A", count: spans.count) as NSString
        for n in 0..<3 {
            let source = try Source(input, url: url.appendingPathExtension(String(n)))
            let snapshot = Snapshot(source: source, body: body, blocks: BlockList([block]), headings: [],
                                    metadata: nil, targets: [:], objects: [])
            XCTAssertGreaterThan(try XCTUnwrap(snapshot.inactiveCost), 16 << 20)
            cache.store(snapshot, preserve: false, allowPacking: false)
            XCTAssertLessThanOrEqual(cache.totalCost, 48 << 20)
        }
        XCTAssertEqual(cache.count, 2)
        XCTAssertNil(cache.take(url.appendingPathExtension("0"), preserve: false))
        XCTAssertNotNil(cache.take(url.appendingPathExtension("1"), preserve: false))
    }
}

extension LinePositionsTests {
    func testPageSearchFindsRightmostDuplicateAndHandlesArbitraryOffsets() {
        var seed: UInt64 = 112
        func pick(_ size: Int) -> Int {
            seed = seed &* 6364136223846793005 &+ 1
            return Int(seed >> 32) % size
        }
        var reference = [Int](repeating: 0, count: 1025)
        var index = LinePositions()
        for value in reference { index.append(value) }
        for i in 1...30000 {
            let step = i.isMultiple(of: 470) ? 65535 + pick(20000) : pick(200)
            let next = reference.last! + step
            reference.append(next)
            index.append(next)
        }
        for offset in [Int.min, -1, 0, 1, 65535, reference.last!, Int.max] {
            XCTAssertEqual(index.floorIndex(offset), reference.floorIndex(offset))
        }
        for _ in 0..<120000 {
            let offset = pick(reference.last! + 500)
            XCTAssertEqual(index.floorIndex(offset), reference.floorIndex(offset))
        }
    }
}
