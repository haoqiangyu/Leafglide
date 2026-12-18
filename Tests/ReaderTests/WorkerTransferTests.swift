import Foundation
import XCTest

@testable import ReaderCore

final class WorkerTransferTests: XCTestCase {
    private func document(_ body: NSString) throws -> Snapshot {
        let url = URL(fileURLWithPath: "/fixture.md")
        return Snapshot(source: try Source(Data("input".utf8), url: url), body: body,
                        blocks: BlockList([]), headings: [], metadata: "UTF-8 尾部 🧭",
                        targets: [:], objects: [], indexAnchors: false)
    }

    private func bytes(_ doc: Snapshot) throws -> Data {
        let contiguous = try SnapshotPacket()
        try contiguous.encode(doc)
        var output = Data()
        contiguous.send { output.append(contentsOf: $0) }
        return output
    }

    @discardableResult
    private func compare(_ doc: Snapshot) throws -> Snapshot {
        let reference = try bytes(doc)
        let sender = try SnapshotPacket.Response(doc, capacity: reference.count)
        XCTAssertEqual(sender.count, reference.count)
        let receiver = try SnapshotPacket(capacity: sender.count)
        var parts = 0
        receiver.receive { dest in
            var offset = 0
            sender.send { source in
                XCTAssertFalse(source.isEmpty)
                XCTAssertTrue(source.elementsEqual(reference[offset..<(offset + source.count)]))
                dest.baseAddress!.advanced(by: offset).copyMemory(from: source.baseAddress!, byteCount: source.count)
                offset += source.count
                parts += 1
            }
            XCTAssertEqual(offset, dest.count)
        }
        if doc.body.length < 262144 { XCTAssertEqual(parts, 1) }
        else { XCTAssertGreaterThanOrEqual(parts, 3) }
        let decoded = try receiver.decode(doc.source, consuming: true)
        XCTAssertTrue(decoded.body.isEqual(to: doc.body as String))
        XCTAssertEqual(decoded.metadata, doc.metadata)
        XCTAssertEqual(decoded.targets, doc.targets)
        XCTAssertEqual(decoded.blocks.map(\.fingerprint), doc.blocks.map(\.fingerprint))
        return decoded
    }

    func testWorkerTransferBoundaryLengthsAndBudget() throws {
        for length in [0, 1, 262143, 262144, 262145, 524289] {
            try autoreleasepool {
                let doc = try document(String(repeating: "z", count: length) as NSString)
                let size = try bytes(doc).count
                XCTAssertThrowsError(try SnapshotPacket.Response(doc, capacity: size - 1))
                XCTAssertThrowsError(try SnapshotPacket.Response(doc, capacity: SnapshotPacket.limit + 1))
                _ = try compare(doc)
            }
        }
    }

    func testWorkerTransferSplitSurrogateAndUnalignedTail() throws {
        let repeated = String(repeating: "汉", count: 65535) + "🧭"
        let raw = String(repeating: repeated, count: 9) + "\u{0}e\u{301}👩🏽‍💻末"
        let doc = try document(raw as NSString)
        XCTAssertEqual(doc.body.character(at: 65535), 0xD83E)
        XCTAssertEqual(doc.body.character(at: 65536), 0xDDED)
        let first = try compare(doc)
        let second = try compare(first)
        XCTAssertTrue((second.body as String).utf8.elementsEqual(raw.utf8))
    }

    func testWorkerTransferMixedMappingsAndTableAfterCode() throws {
        let text = "\u{FEFF}---\ntitle: 试验\n---\n# 原文\n\n~~~\n"
            + String(repeating: "中文🪴e\u{301}\r\n", count: 80000)
            + "~~~\n\n| A | B |\n| --- | --- |\n| **strong** | [link](a.md) |\n\n"
            + "![alt](invalid.png) $x$ [^n]\n\n[^n]: footnote\n"
        let input = try Source(Data(text.utf8), url: URL(fileURLWithPath: "/fixture.md"))
        for preserve in [true, false] {
            let doc = try MarkdownAdapter.parse(input, preserveBreaks: preserve, compact: true, indexAnchors: false)
            let decoded = try compare(doc)
            XCTAssertTrue(decoded.copy().utf8.elementsEqual(doc.copy().utf8))
            for pos in stride(from: 0, to: doc.body.length, by: 997) {
                XCTAssertEqual(decoded.sourcePosition(pos), doc.sourcePosition(pos))
            }
        }
    }

    func testWorkerTransferRetainedResponseAfterModelRelease() throws {
        let (sender, expected) = try autoreleasepool {
            let doc = try document(String(repeating: "abc😀", count: 100000) as NSString)
            return try (SnapshotPacket.Response(doc), bytes(doc))
        }
        var payload = Data()
        sender.send { payload.append(contentsOf: $0) }
        XCTAssertEqual(payload, expected)
    }

    func testWorkerTransferFailureStopsAtRequestedPart() throws {
        let doc = try document(String(repeating: "hello", count: 100000) as NSString)
        let sender = try SnapshotPacket.Response(doc)
        var parts = 0
        sender.send { _ in parts += 1 }
        for stop in [1, 2, parts] {
            var calls = 0
            XCTAssertThrowsError(try sender.send { _ in
                calls += 1
                if calls == stop { throw Failure.unreadable }
            })
            XCTAssertEqual(calls, stop)
        }
        var length = 0
        sender.send { length += $0.count }
        XCTAssertEqual(length, sender.count)
    }
}
