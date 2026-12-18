import AppKit
import ReaderCore
import XCTest

@testable import ReaderRendering

extension RenderingTests {
    @MainActor private func loadPicture(
        _ service: Resources, _ doc: Snapshot, _ path: String, width: CGFloat = 380
    ) async -> Bitmap? {
        await withCheckedContinuation { continuation in
            service.request(path, document: doc, style: ReadingStyle(), width: width, diagram: false) { bitmap in
                continuation.resume(returning: bitmap)
            }
        }
    }

    @MainActor func testDifferentRevisionsShareLocalPixelsAndKeepObserversIndependent() async throws {
        let service = Resources()
        let a = try fixture("C11")
        let b = try fixture("C11")
        XCTAssertNotEqual(a.revision, b.revision)
        let ready = expectation(description: "Two independent observers")
        ready.expectedFulfillmentCount = 2
        var hits = [Bitmap]()
        for (doc, relative) in [(a, "./good.png"), (b, "good.png")] {
            service.request(relative, document: doc, style: ReadingStyle(), width: 380, diagram: false) { hit in
                if let hit { hits.append(hit) }
                ready.fulfill()
            }
        }
        let discarded = service.request(
            "good.png", document: a, style: ReadingStyle(), width: 380, diagram: false
        ) { _ in
            XCTFail("Cancelled listener received pixels")
        }
        discarded?.cancel()
        await fulfillment(of: [ready], timeout: 3)
        XCTAssertEqual(hits.count, 2)
        let first = try XCTUnwrap(hits.first)
        XCTAssertTrue(first === hits.last)
        XCTAssertEqual(first.image.size.width, 380)
        XCTAssertEqual(service.pictures.count, 1)
        XCTAssertEqual(try XCTUnwrap(first.decodedBytes), service.pictures.cost)
        let another = await loadPicture(service, b, "g%6Fod.png")
        XCTAssertTrue(another === first)
        let wider = await loadPicture(service, b, "good.png", width: 500)
        XCTAssertNotNil(wider)
        XCTAssertFalse(wider === first)
        XCTAssertEqual(service.pictures.count, 2)
        service.clear()
        XCTAssertEqual(service.pictures.count, 0)
        XCTAssertEqual(service.pictures.cost, 0)
        let reloaded = await loadPicture(service, b, "good.png")
        XCTAssertNotNil(reloaded)
        XCTAssertFalse(reloaded === first)
    }

    @MainActor func testWarmLocalImageCannotSurviveReplacementOrMissingFile() async throws {
        let source = try fixture("C11")
        let png = try Data(
            contentsOf: source.source.url.deletingLastPathComponent().appendingPathComponent("good.png"))
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let doc = try MarkdownAdapter.parse(
            Source(Data("hello".utf8), url: folder.appendingPathComponent("index.md")))
        let image = folder.appendingPathComponent("图 1.png")
        let relative = "图%201.png"
        let service = Resources()
        try png.write(to: image)
        let first = await loadPicture(service, doc, relative)
        XCTAssertNotNil(first)
        try Data(repeating: 65, count: png.count).write(to: image, options: .atomic)
        let corrupt = await loadPicture(service, doc, relative)
        XCTAssertNil(corrupt)
        try png.write(to: image)
        let fixed = await loadPicture(service, doc, relative)
        XCTAssertNotNil(fixed)
        XCTAssertFalse(first === fixed)
        try FileManager.default.removeItem(at: image)
        let gone = await loadPicture(service, doc, relative)
        XCTAssertNil(gone)
        try FileManager.default.createDirectory(at: image, withIntermediateDirectories: true)
        let directory = await loadPicture(service, doc, relative)
        XCTAssertNil(directory)
    }

    @MainActor func testOnlyRemainingLocalListenerCanReceivePixels() async throws {
        let doc = try fixture("C11")
        let service = Resources()
        let token = service.request("good.png", document: doc, style: ReadingStyle(), width: 380, diagram: false)
        { _ in
            XCTFail("Released tile accepted an old result")
        }
        token?.cancel()
        token?.cancel()
        let current = await loadPicture(service, doc, "good.png")
        XCTAssertNotNil(current)
        XCTAssertEqual(service.pictures.count, 1)
    }

    @MainActor func testThumbnailSizingLeavesTextAndGraphZoomIndependent() {
        for width in stride(from: CGFloat(240.1), through: 2400, by: 0.25) {
            let decoded = Tile.thumbnailWidth(width)
            XCTAssertGreaterThanOrEqual(decoded, width)
            XCTAssertLessThan(decoded - width, 32)
        }
        XCTAssertEqual(Tile.thumbnailWidth(769), 800)
        XCTAssertEqual(Tile.thumbnailWidth(800), 800)
        XCTAssertEqual(Tile.thumbnailWidth(801), 832)
        XCTAssertEqual(Tile.thumbnailWidth(4096), 2400)
    }

    @MainActor func testImageReservationLimitsPendingTilesAndKeepsAltText() throws {
        let doc = try parse(String(repeating: "![local](x.png)\n\n", count: 1000) + "前文 ![inline](y.png) 后文")
        let v = reader()
        v.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        defer { v.closeDocument() }
        XCTAssertGreaterThan(v.model.pieces[0].pictureSpace, 0)
        XCTAssertEqual(v.model.pieces.last?.pictureSpace, 0)
        XCTAssertLessThanOrEqual(v.tiles.count, 6)
        XCTAssertTrue(doc.body.hasPrefix("local\nlocal"))
        XCTAssertTrue(doc.copy().hasSuffix("前文 inline 后文"))
        v.show(doc, source: true, style: ReadingStyle(), anchor: nil)
        XCTAssertTrue(v.model.pieces.allSatisfy { $0.pictureSpace == 0 })
    }

    @MainActor func testLoadedPictureAboveJumpPreservesReadingTarget() async throws {
        let origin = try fixture("C11").source.url
        let content =
            String(repeating: "正文\n\n", count: 35) + "![photo](good.png)\n\n目标位置\n\n"
            + String(repeating: "结束\n\n", count: 40)
        let doc = try MarkdownAdapter.parse(Source(Data(content.utf8), url: origin))
        let v = reader()
        v.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        defer { v.closeDocument() }
        let pos = doc.body.range(of: "目标位置").location
        v.jump(to: pos, y: 72, flash: false)
        let initial = try XCTUnwrap(v.visibleAnchor)
        let above = try XCTUnwrap(v.tiles[v.model.index(pos) - 1])
        let prior = above.frame.height
        XCTAssertGreaterThan(prior, 220)
        for _ in 0..<200 {
            if above.frame.height != prior { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertLessThan(above.frame.height, prior)
        XCTAssertTrue(above.subviews.contains { $0 is PictureControl })
        let end = try XCTUnwrap(v.visibleAnchor)
        XCTAssertEqual(doc.restore(end), pos)
        XCTAssertLessThanOrEqual(abs(end.y - initial.y), 24)
    }

    @MainActor func testSmallRasterGalleryRetainsOnlyRecentImages() {
        let cache = Resources().pictures
        let thumbnail = Bitmap(NSImage(size: NSSize(width: 500, height: 90)))
        for n in 0..<600 {
            cache.insert(thumbnail, key: String(n), bytes: 500 * 90 * 4)
        }
        XCTAssertEqual(cache.count, 96)
        XCTAssertEqual(cache.cost, 96 * 500 * 90 * 4)
        XCTAssertNil(cache["503"])
        XCTAssertTrue(cache["504"] === thumbnail)
        XCTAssertTrue(cache["599"] === thumbnail)
    }

    @MainActor func testRasterCacheEvictsByCostAndLastAccess() {
        let a = Bitmap(NSImage(size: NSSize(width: 8, height: 8)))
        let cache = BitmapCache(limit: 64 << 20, count: 3)
        for key in ["A", "B", "C"] { cache.insert(a, key: key, bytes: 20 << 20) }
        XCTAssertTrue(cache["A"] === a)
        cache.insert(a, key: "D", bytes: 4 << 20)
        XCTAssertNil(cache["B"])
        XCTAssertEqual(cache.cost, 44 << 20)
        cache.insert(a, key: "E", bytes: 48 << 20)
        XCTAssertNil(cache["C"])
        XCTAssertNil(cache["A"])
        XCTAssertEqual(cache.cost, 52 << 20)
        cache.insert(a, key: "E", bytes: 60 << 20)
        XCTAssertEqual(cache.cost, 64 << 20)
        cache.insert(a, key: "F", bytes: (64 << 20) + 1)
        XCTAssertNil(cache["F"])
        XCTAssertEqual(cache.cost, 64 << 20)
        cache.removeAllObjects()
        XCTAssertEqual(cache.count, 0)
        XCTAssertEqual(cache.cost, 0)
    }
}
