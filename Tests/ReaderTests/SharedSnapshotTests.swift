import AppKit
import XCTest

@testable import ReaderCore
@testable import ReaderRendering

final class SharedSnapshotTests: XCTestCase {
    private func fixture() throws -> Snapshot {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let bytes = Data("# One\n\n中文🏔️\n\n## Two\n\n[relative](sibling.md)\n".utf8)
        return try MarkdownAdapter.parse(Source(bytes, url: url))
    }

    func testIdentityAndPositionsRemainIndependent() throws {
        let doc = try fixture()
        let other = try XCTUnwrap(doc.independentRevision(at: doc.source.url, matching: doc.source.digest))
        XCTAssertNotEqual(doc.revision, other.revision)
        XCTAssertTrue(doc.body === other.body)
        XCTAssertEqual(doc.source.lineOffsets, other.source.lineOffsets)
        XCTAssertEqual(doc.blocks.count, other.blocks.count)
        XCTAssertEqual(doc.targets, other.targets)
        let position = doc.body.range(of: "relative").location
        XCTAssertEqual(other.restore(doc.anchor(position)), position)
        XCTAssertEqual(doc.restore(other.anchor(0)), 0)
        XCTAssertNil(doc.independentRevision(at: doc.source.url, matching: Data()))
        XCTAssertNil(
            doc.independentRevision(at: doc.source.url.appendingPathExtension("md"), matching: doc.source.digest))
    }

    func testSharedReadRevalidatesReplacementAndMissingFile() throws {
        let doc = try fixture()
        let url = doc.source.url
        defer { try? FileManager.default.removeItem(at: url) }
        try Data(doc.source.text.utf8).write(to: url)
        let digests: Set<Data> = [Data(), doc.source.digest]
        let reused = try FileReader.readRevision(url, matching: nil, reusable: digests)
        XCTAssertNil(reused.source)
        XCTAssertEqual(reused.digest, doc.source.digest)
        let changed = doc.source.text.replacingOccurrences(of: "One", with: "Uno")
        try Data(changed.utf8).write(to: url, options: .atomic)
        let fresh = try FileReader.readRevision(url, matching: nil, reusable: digests)
        XCTAssertNotEqual(fresh.digest, reused.digest)
        XCTAssertEqual(fresh.source?.size, doc.source.size)
        XCTAssertEqual(fresh.source?.text, changed)
        try FileManager.default.removeItem(at: url)
        XCTAssertThrowsError(try FileReader.readRevision(url, matching: nil, reusable: digests))
    }

    @MainActor func testInactiveTabCacheStaysEmptyUntilPressureEnds() throws {
        let cache = SnapshotCache()
        let doc = try fixture()
        for level: DispatchSource.MemoryPressureEvent in [.warning, .critical, [.warning, .critical]] {
            cache.store(doc, preserve: false)
            XCTAssertEqual(cache.count, 1)
            cache.applyPressure(level)
            XCTAssertEqual(cache.totalCost, 0)
            cache.clear()
            cache.store(doc, preserve: true)
            XCTAssertEqual(cache.count, 0)
            cache.applyPressure(.normal)
        }
        cache.store(doc, preserve: true)
        XCTAssertNil(cache.take(doc.source.url, preserve: false))
        XCTAssertEqual(cache.take(doc.source.url, preserve: true)?.revision, doc.revision)
    }

    @MainActor func testBitmapDeliveredDuringPressureCannotRefillCache() {
        let cache = BitmapCache(limit: 64, count: 2)
        let bitmap = Bitmap(NSImage(size: NSSize(width: 4, height: 4)))
        cache.insert(bitmap, key: "first", bytes: 64)
        cache.suspended = true
        XCTAssertNil(cache["first"])
        cache.insert(bitmap, key: "late", bytes: 64)
        XCTAssertEqual(cache.cost, 0)
        XCTAssertEqual(cache.count, 0)
        cache.suspended = false
        cache.insert(bitmap, key: "new", bytes: 64)
        XCTAssertTrue(cache["new"] === bitmap)
    }
}

extension SharedSnapshotTests {
    @MainActor func testUnreadableSourceIsPrivateAndObeysCacheEviction() throws {
        let cache = SnapshotCache()
        let docs = try (0..<4).map { _ in try fixture() }
        let tabs = docs.map { _ in UUID() }
        for i in docs.indices {
            let source = docs[i].source
            cache.retainUnreadable(source, for: tabs[i])
            XCTAssertEqual(cache.recoverySource(source.url, for: tabs[i])?.revision, source.revision)
            XCTAssertNil(cache.recoverySource(source.url, for: UUID()))
            XCTAssertNil(cache.recoverySource(source.url.appendingPathExtension("md"), for: tabs[i]))
            XCTAssertNil(cache.take(source.url, preserve: false))
            XCTAssertNil(cache.packed(source.url, preserve: false))
            XCTAssertLessThanOrEqual(cache.count, 3)
        }
        XCTAssertNil(cache.recoverySource(docs[0].source.url, for: tabs[0]))
        cache.removeRecovery(for: tabs[1])
        XCTAssertEqual(cache.count, 2)
        cache.remove(docs[2].source.url)
        XCTAssertEqual(cache.count, 1)
        cache.applyPressure(.warning)
        cache.retainUnreadable(docs[0].source, for: tabs[0])
        XCTAssertEqual(cache.totalCost, 0)
    }

    @MainActor func testUnreadableSourcesShareBudgetWithLiveModels() throws {
        let cache = SnapshotCache()
        let bytes = Data(repeating: 97, count: 17 << 20)
        let tab = UUID()
        let live = try fixture()
        for i in 0..<3 {
            let source = try Source(bytes, url: URL(fileURLWithPath: "/test-\(i).md"))
            cache.retainUnreadable(source, for: i == 2 ? tab : UUID())
            XCTAssertGreaterThanOrEqual(cache.totalCost, source.size)
            XCTAssertLessThanOrEqual(cache.totalCost, 48 << 20)
        }
        XCTAssertEqual(cache.count, 2)
        cache.store(live, preserve: false)
        XCTAssertEqual(cache.count, 3)
        cache.retainUnreadable(live.source, for: tab)
        XCTAssertEqual(cache.count, 2)
        cache.clear()
        XCTAssertEqual(cache.totalCost, 0)
    }
}

extension SharedSnapshotTests {
    func testRebuildingDeletedTextPreservesBOMAndUnicodeCoordinates() throws {
        let url = URL(fileURLWithPath: "/unavailable.md")
        for prefix in ["", "\u{FEFF}", "\u{FEFF}\u{FEFF}"] {
            let data = Data((prefix + String(repeating: "记录🏔️\r\n\r正文\n", count: 1024)).utf8)
            let original = try Source(data, url: url)
            let recovery = Source.RecoveryText(original)
            XCTAssertThrowsError(try recovery.restore(cancelled: { true }))
            let restored = try recovery.restore(cancelled: { false })
            XCTAssertNotEqual(original.revision, restored.revision)
            XCTAssertEqual(recovery.revision, original.revision)
            XCTAssertEqual(restored.size, data.count)
            XCTAssertEqual(restored.digest, original.digest)
            XCTAssertEqual(restored.text, original.text)
            XCTAssertEqual(restored.lineBytes, original.lineBytes)
            XCTAssertEqual(restored.lineOffsets, original.lineOffsets)
            XCTAssertEqual(restored.lineLengthBound, original.lineLengthBound)
        }
    }
}

extension SharedSnapshotTests {
    @MainActor func testLargePreviewEvictionIsIdentityScoped() {
        let cache = BitmapCache(limit: 64 << 20, count: 8)
        func image() -> Bitmap { Bitmap(NSImage(size: NSSize(width: 100, height: 100))) }
        let old = image(), current = image(), small = image()
        cache.insert(old, key: "preview", bytes: 12 << 20)
        cache.insert(current, key: "preview", bytes: 8 << 20)
        cache.insert(small, key: "thumbnail", bytes: 1 << 20)
        cache.releaseLargePreview(old.image)
        cache.releaseLargePreview(small.image)
        XCTAssertEqual(cache.cost, 9 << 20)
        XCTAssertTrue(cache["preview"] === current)
        cache.releaseLargePreview(current.image)
        cache.releaseLargePreview(current.image)
        XCTAssertEqual(cache.cost, 1 << 20)
        XCTAssertEqual(cache.count, 1)
        XCTAssertTrue(cache["thumbnail"] === small)
    }
}
