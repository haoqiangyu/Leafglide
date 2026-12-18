import Foundation
import XCTest

@testable import ReaderCore

final class NamedAnchorIndexTests: XCTestCase {
    func testPackedNamePreservesStringPacketFormat() throws {
        let source = try Source(Data("<a id='章节🧭'>Read</a>".utf8), url: URL(fileURLWithPath: "/test.md"))
        let d = try MarkdownAdapter.parse(source)
        XCTAssertEqual(d.namedAnchors.count, 1)
        XCTAssertEqual(d.targetCount, 1)
        let legacy = Snapshot(source: d.source, body: d.body, blocks: d.blocks, headings: d.headings,
                              metadata: d.metadata, targets: d.targets, objects: d.objects)
        func bytes(_ doc: Snapshot) throws -> Data {
            let packet = try SnapshotPacket()
            try packet.encode(doc)
            var data = Data()
            packet.send { data.append(contentsOf: $0) }
            return data
        }
        XCTAssertEqual(try bytes(d), try bytes(legacy))
    }

    func testPackedNamesPreserveUnicodeCollisionsAndPageBoundaries() {
        var index = NamedAnchors()
        var expected = [String: Int]()
        for i in 0..<53_000 {
            let value: String
            switch i % 101 {
            case 0: value = String(repeating: "f", count: 506) + "\(i)"
            case 1: value = "指标-🧭-\(i)"
            case 2: value = "e\u{301}xample\(i)"
            case 3: value = "éxample\(i - 1)"
            case 4: value = ":id-\(i)"
            case 5: value = "\u{301}test\(i)"
            default: value = "a\(i)"
            }
            let key = EmbeddedHTML.target(value, named: true)
            if expected[key] == nil { expected[key] = i }
            index.register(key, named: true, at: i)
        }
        XCTAssertEqual(index.count, expected.count)
        XCTAssertLessThan(index.byteCost, 2 << 20)
        var seen = 0, previous = -1
        index.forEach { key, position in
            XCTAssertGreaterThan(position, previous)
            XCTAssertEqual(expected[key], position)
            XCTAssertEqual(index[key], position)
            XCTAssertNil(index[key + "missing"])
            seen += 1
            previous = position
        }
        XCTAssertEqual(seen, expected.count)
        XCTAssertEqual(index.position("éxample2", digest: nil), 2)
        let copy = index
        index.register(":i:éxample2", named: false, at: 1)
        XCTAssertEqual(index.position("éxample2", digest: nil), 1)
        XCTAssertEqual(copy.position("éxample2", digest: nil), 2)
    }

    func testRepeatedNameAtCapacityKeepsFirstPositionWithoutGrowing() {
        var index = NamedAnchors()
        XCTAssertEqual(index.byteCost, 0)
        for i in 0..<12 { index.register(":n:\(i)", named: true, at: i) }
        let bytes = index.byteCost
        for i in 0..<50_000 { index.register(":n:\(i % 12)", named: true, at: i + 100) }
        XCTAssertEqual(index.byteCost, bytes)
        XCTAssertEqual(index.count, 12)
        for i in 0..<12 { XCTAssertEqual(index[":n:\(i)"], i) }
    }

    func testMixedTargetPacketAndCancellationAcrossPages() throws {
        let n = 24_000
        let raw = "# Guide\n\nSee[^a]\n\n[^a]: note\n\n<div>" +
            (0..<n).map { "<a id='id-\($0)' name='n-\($0)'>X</a> " }.joined() +
            "<a name='\u{301}word'>Y</a></div>"
        let source = try Source(Data(raw.utf8), url: URL(fileURLWithPath: "/test.md"))
        let d = try MarkdownAdapter.parse(source)
        let first = try XCTUnwrap(d.fragmentPosition("n-0"))
        XCTAssertEqual(d.namedAnchors.count, n * 2 + 1)
        XCTAssertEqual(d.targetCount, d.targets.count)
        XCTAssertEqual(d.primaryTargets.count, 3)
        XCTAssertEqual(d.headingPosition("guide"), 0)
        for relative in [true, false] {
            let packet = try SnapshotPacket(relative: relative)
            try packet.encode(d)
            var checks = 0
            XCTAssertThrowsError(try packet.decode(source, cancelled: {
                checks += 1
                return checks > 38
            })) { XCTAssertTrue($0 is CancellationError) }
            let decoded = try packet.decode(source)
            XCTAssertEqual(decoded.targets, d.targets)
            XCTAssertEqual(decoded.namedAnchors.count, n * 2 + 1)
            XCTAssertEqual(decoded.fragmentPosition("\u{301}word"), first + 2 * n)
            XCTAssertEqual(decoded.headingPosition("guide"), 0)
            for i in 0..<n {
                XCTAssertEqual(decoded.fragmentPosition("n-\(i)"), first + i * 2)
                XCTAssertEqual(decoded.fragmentPosition("id-\(i)"), first + i * 2)
            }
            let shared = try XCTUnwrap(decoded.independentRevision(at: source.url, matching: source.digest))
            XCTAssertEqual(shared.fragmentPosition("n-23999"), first + 47_998)
            XCTAssertEqual(shared.inactiveCost, decoded.inactiveCost)
        }
    }
}
