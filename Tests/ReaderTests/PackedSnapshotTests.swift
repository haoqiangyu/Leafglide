import Foundation
import XCTest

@testable import ReaderCore

final class PackedSnapshotTests: XCTestCase {
    private func input(_ tag: Int) -> URL {
        URL(fileURLWithPath: "/fixture-\(tag).md")
    }
    private func data(_ marker: String = "a") -> Data {
        let header = "\u{feff}# \(marker) 中文 👋🏽\r\n\r\n## 标题\r\n\r\nfirst\r\nsecond\r\n\r\n"
        let table = "| A | B |\r\n|---|---|\r\n| ***混合*** | [地址](other.md) |\r\n\r\n"
        let code = "```swift\r\n" + String(repeating: "中文🚀e\u{301} abc", count: 4000) + "\r\n"
        return Data((header + table + code + String(repeating: "let n = 0\r\n", count: 200000) + "```\r\n").utf8)
    }
    @MainActor private func finish(_ cache: SnapshotCache) async throws {
        for _ in 0..<1000 {
            if !cache.packing { return }
            try await Task.sleep(nanoseconds: 2_000_000)
        }
        XCTFail("Snapshot packing timeout")
    }
    func testPacketRestoresCopyRangesAndSourceIndex() throws {
        let raw = data()
        for preserve in [false, true] {
            let doc = try MarkdownAdapter.parse(Source(raw, url: input(0)), preserveBreaks: preserve)
            let packed = try XCTUnwrap(PackedSnapshot(doc, cancelled: { false }))
            let index = try XCTUnwrap(packed.index)
            let current = try Source(raw, url: input(1), digest: doc.source.digest, reuse: index)
            XCTAssertEqual(current.lineBytes, doc.source.lineBytes)
            XCTAssertEqual(current.lineOffsets, doc.source.lineOffsets)
            XCTAssertEqual(current.prefersWorker, doc.source.prefersWorker)
            for i in stride(from: 0, to: raw.count, by: 1103) {
                XCTAssertEqual(current.utf16(i), doc.source.utf16(i))
            }
            let restored = try XCTUnwrap(packed.restore(current, cancelled: { false }))
            XCTAssertEqual(restored.source.url, current.url)
            XCTAssertNotEqual(restored.revision, doc.revision)
            XCTAssertEqual(restored.revision, current.revision)
            let original = try SnapshotPacket()
            let reused = try SnapshotPacket()
            try original.encode(doc)
            try reused.encode(restored)
            XCTAssertTrue(restored.copy().utf8.elementsEqual(doc.copy().utf8))
            XCTAssertEqual(original.count, reused.count)
            XCTAssertEqual(restored.blocks.map(\.fingerprint), doc.blocks.map(\.fingerprint))
            for i in stride(from: 0, to: doc.body.length, by: 3001) {
                XCTAssertEqual(restored.sourcePosition(i), doc.sourcePosition(i))
            }
            XCTAssertNil(packed.restore(current, cancelled: { true }))
            XCTAssertNil(PackedSnapshot(doc, cancelled: { true }))
        }
    }
    func testCoordinatedReadRejectsSameSizeRewriteAndMissingSource() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".md")
        defer { try? FileManager.default.removeItem(at: url) }
        let raw = data()
        try raw.write(to: url)
        let doc = try MarkdownAdapter.parse(FileReader.read(url))
        let packed = try XCTUnwrap(PackedSnapshot(doc, cancelled: { false }))
        func load() throws -> Source {
            try XCTUnwrap(FileReader.readRevision(url, matching: nil, packed: packed).source)
        }
        try raw.write(to: url, options: .atomic)
        XCTAssertNotNil(try packed.restore(load(), cancelled: { false }))
        let changed = data("\n")
        XCTAssertEqual(changed.count, raw.count)
        try changed.write(to: url, options: .atomic)
        let next = try load()
        XCTAssertEqual(next.lineBytes.count, doc.source.lineBytes.count + 1)
        XCTAssertNil(packed.restore(next, cancelled: { false }))
        try FileManager.default.removeItem(at: url)
        XCTAssertThrowsError(try FileReader.readRevision(url, matching: nil, packed: packed))
    }
    @MainActor func testCompressionCannotRepopulateAfterClearCloseOrPressure() async throws {
        let cache = SnapshotCache(observeSystemPressure: false)
        let doc = try MarkdownAdapter.parse(Source(data(), url: input(0)))
        cache.store(doc, preserve: false, allowPacking: false)
        XCTAssertFalse(cache.packing)
        XCTAssertEqual(cache.count, 0)
        for i in 0..<4 {
            cache.store(doc, preserve: false)
            XCTAssertTrue(cache.packing)
            switch i {
            case 0: cache.clear()
            case 1: cache.remove(input(0))
            default:
                cache.applyPressure(i == 2 ? .warning : .critical)
                cache.applyPressure(.normal)
            }
            try await finish(cache)
            XCTAssertEqual(cache.count, 0)
            XCTAssertEqual(cache.totalCost, 0)
        }
        cache.store(doc, preserve: true)
        try await finish(cache)
        XCTAssertNotNil(cache.packed(input(0), preserve: true))
        XCTAssertNil(cache.packed(input(0), preserve: false))
        XCTAssertNil(cache.take(input(0), preserve: true))
        cache.applyPressure(.warning)
        cache.store(doc, preserve: true)
        XCTAssertFalse(cache.packing)
        XCTAssertEqual(cache.totalCost, 0)
    }
    @MainActor func testCombinedLRUAndPacketReuse() async throws {
        let cache = SnapshotCache()
        let doc = try MarkdownAdapter.parse(Source(data(), url: input(0)))
        cache.store(doc, preserve: false)
        try await finish(cache)
        let packet = try XCTUnwrap(cache.packed(input(0), preserve: false))
        cache.store(doc, preserve: false, allowPacking: false)
        XCTAssertFalse(cache.packing)
        XCTAssertTrue(cache.packed(input(0), preserve: false) === packet)
        for i in 1...4 {
            let other = try MarkdownAdapter.parse(Source(Data("small".utf8), url: input(i)))
            if i == 3 { XCTAssertNotNil(cache.packed(input(0), preserve: false)) }
            cache.store(other, preserve: false)
            XCTAssertLessThanOrEqual(cache.count, 3)
            XCTAssertLessThanOrEqual(cache.totalCost, 48 << 20)
        }
        XCTAssertNil(cache.take(input(1), preserve: false))
        XCTAssertNil(cache.take(input(2), preserve: false))
        XCTAssertNotNil(cache.packed(input(0), preserve: false))
        cache.remove(input(0))
        XCTAssertEqual(cache.count, 2)
    }
}

extension PackedSnapshotTests {
    @MainActor func testRecoveryBelongsToLatestDisplayedRevisionAndAlreadyPackingSource() async throws {
        let cache = SnapshotCache()
        let url = input(0)
        let source = try Source(data(), url: url)
        let document = try MarkdownAdapter.parse(source)
        cache.store(document, preserve: false)
        XCTAssertEqual(cache.packingText(url, revision: document.revision)?.text, source.text)
        XCTAssertNil(cache.packingText(input(1), revision: document.revision))
        XCTAssertNil(cache.packingText(url, revision: UUID()))
        try await finish(cache)
        let packet = try XCTUnwrap(cache.packed(url, preserve: false))
        XCTAssertGreaterThan(packet.recoveryCost, 0)
        XCTAssertEqual(packet.cost, cache.totalCost)
        XCTAssertLessThanOrEqual(packet.cost, 11 << 20)
        XCTAssertNil(cache.recoveryPacket(url, preserve: true, revision: source.revision))
        XCTAssertNil(cache.recoveryPacket(input(1), preserve: false, revision: source.revision))
        let saved = try XCTUnwrap(cache.recoveryPacket(url, preserve: false, revision: source.revision))
        XCTAssertNil(saved.restore(cancelled: { true }))
        let next = try XCTUnwrap(saved.restore(cancelled: { false }))
        XCTAssertNotEqual(source.revision, next.revision)
        XCTAssertEqual(source.digest, next.source.digest)
        XCTAssertEqual(source.size, next.source.size)
        XCTAssertEqual(source.text, next.source.text)
        XCTAssertEqual(next.source.url, url)
        cache.store(next, preserve: false)
        XCTAssertTrue(cache.packed(url, preserve: false) === packet)
        XCTAssertNil(cache.recoveryPacket(url, preserve: false, revision: source.revision))
        XCTAssertNotNil(cache.recoveryPacket(url, preserve: false, revision: next.revision))
        cache.applyPressure(.warning)
        XCTAssertNil(cache.recoveryPacket(url, preserve: false, revision: next.revision))
        XCTAssertEqual(cache.totalCost, 0)
    }

    func testPackedTextRetainsExactMarkerAndLineBreaks() throws {
        for prefix in ["", "\u{FEFF}", "\u{FEFF}\u{FEFF}"] {
            let text = prefix + String(repeating: "## h\r\n\r\n中👋🏽e\u{301}\r\n\r\n", count: 1500)
            let raw = Data(text.utf8)
            let source = try Source(raw, url: input(0))
            let document = try MarkdownAdapter.parse(source)
            let packet = try XCTUnwrap(PackedSnapshot(document, cancelled: { false }))
            let restored = try XCTUnwrap(packet.recover(input(0), cancelled: { false }))
            XCTAssertTrue(restored.source.text.utf8.elementsEqual(source.text.utf8))
            XCTAssertEqual(restored.source.digest, source.digest)
            XCTAssertEqual(restored.source.lineBytes, source.lineBytes)
            XCTAssertEqual(restored.source.lineOffsets, source.lineOffsets)
            XCTAssertEqual(restored.source.size, raw.count)
        }
    }

    func testRelativeCoordinatesRereadAndRejectDamagedRecords() throws {
        let source = try Source(data(), url: input(0))
        let doc = try MarkdownAdapter.parse(source)
        let packet = try SnapshotPacket(relative: true)
        for _ in 0..<2 {
            try packet.encode(doc)
            for _ in 0..<2 {
                let restored = try packet.decode(source)
                XCTAssertEqual(restored.copy(), doc.copy())
                XCTAssertEqual(restored.blocks.map(\.source), doc.blocks.map(\.source))
                XCTAssertEqual(restored.blocks.map(\.range), doc.blocks.map(\.range))
            }
        }
        let otherFormat = try SnapshotPacket(capacity: packet.count)
        let truncated = try SnapshotPacket(capacity: packet.count - 1, relative: true)
        let invalid = try SnapshotPacket(capacity: packet.count, relative: true)
        packet.send { raw in
            otherFormat.receive { $0.copyMemory(from: raw) }
            truncated.receive { $0.copyMemory(from: UnsafeRawBufferPointer(rebasing: raw.dropLast())) }
            invalid.receive {
                $0.copyMemory(from: raw)
                // Header, 32 digest words, body length, UTF-16 and block count.
                $0[4 * 35 + doc.body.length * 2] = 1 // first origin would be -1
            }
        }
        for bad in [otherFormat, truncated, invalid] {
            XCTAssertThrowsError(try bad.decode(source))
        }
    }
}

extension PackedSnapshotTests {
    @MainActor func testCancelledPublicationDropsPackedSourceAndLayoutTogether() async throws {
        let cache = SnapshotCache(observeSystemPressure: false)
        let url = input(0)
        let doc = try MarkdownAdapter.parse(Source(data(), url: url))
        for i in 0..<12 {
            cache.store(doc, preserve: true)
            // Wait for the codec to finish without letting its main-queue
            // publication run yet. Only this isolated test joins the queue.
            SnapshotCache.codec.sync {}
            XCTAssertTrue(cache.packing)
            XCTAssertNotNil(cache.packingText(url, revision: doc.revision))
            switch i % 4 {
            case 0: cache.clear()
            case 1: cache.remove(url)
            case 2: cache.applyPressure(.warning)
            default: cache.applyPressure(.critical)
            }
            XCTAssertNil(cache.packingText(url, revision: doc.revision))
            cache.applyPressure(.normal)
            try await finish(cache)
            XCTAssertNil(cache.recoveryPacket(url, preserve: true, revision: doc.revision))
            XCTAssertNil(cache.packed(url, preserve: true))
            XCTAssertEqual(cache.totalCost, 0)
        }
        cache.store(doc, preserve: true)
        try await finish(cache)
        XCTAssertNotNil(cache.recoveryPacket(url, preserve: true, revision: doc.revision))
    }
}
