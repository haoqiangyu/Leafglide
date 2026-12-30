import AppKit
import ReaderCore
import XCTest

@testable import ReaderRendering

// No external requests. Intercept both success and failure cases before DNS.
private final class ImageStub: URLProtocol, @unchecked Sendable {
    static let lock = NSLock()
    static var requests = [URLRequest]()
    static var cancelled = [URL]()
    static var data = Data()
    static func clear(_ bytes: Data) {
        lock.withLock {
            data = bytes
            requests = []
            cancelled = []
        }
    }
    static var log: [URLRequest] { lock.withLock { requests } }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let image = Self.lock.withLock {
            Self.requests.append(request)
            return Self.data
        }
        let url = request.url!
        if url.path == "/slow" { return }
        let status = url.path == "/missing" ? 404 : 200
        let length = url.path == "/huge" ? 13 << 20 : image.count
        let response = HTTPURLResponse(
            url: url, statusCode: status, httpVersion: nil,
            headerFields: ["Content-Length": String(length), "Content-Type": "image/png"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: url.path == "/broken" ? Data([42]) : image)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {
        if let url = request.url { Self.lock.withLock { Self.cancelled.append(url) } }
    }
}

extension RenderingTests {
    @MainActor private func stubResources(_ doc: Snapshot) throws -> Resources {
        let bytes = try Data(
            contentsOf: doc.source.url.deletingLastPathComponent().appendingPathComponent("good.png"))
        ImageStub.clear(bytes)
        let service = Resources()
        service.networkConfiguration = {
            let config = URLSessionConfiguration.ephemeral
            config.protocolClasses = [ImageStub.self]
            return config
        }
        return service
    }
    @MainActor func testExplicitPermissionAfterRemotePlaceholder() async throws {
        let doc = try fixture("C11")
        let service = try stubResources(doc)
        let url = "https://image.invalid/photo"
        var style = ReadingStyle()
        var denied = 0
        service.request(url, document: doc, style: style, width: 320, diagram: false) { value in
            XCTAssertNil(value)
            denied += 1
        }
        XCTAssertEqual(denied, 1)
        XCTAssertTrue(ImageStub.log.isEmpty)
        style.remote = true
        let ready = expectation(description: "Image decoded")
        let first = service.request(url, document: doc, style: style, width: 320, diagram: false) { _ in
            XCTFail("A cancelled observer received the result")
        }
        service.request(url, document: doc, style: style, width: 320, diagram: false) { value in
            XCTAssertEqual(value?.image.size.width, 320)
            ready.fulfill()
        }
        first?.cancel()
        await fulfillment(of: [ready], timeout: 3)
        XCTAssertEqual(ImageStub.log.count, 1)
        let request = try XCTUnwrap(ImageStub.log.first)
        for header in ["Cookie", "Referer", "Authorization"] {
            XCTAssertNil(request.value(forHTTPHeaderField: header))
        }
        style.remote = false
        service.request(url, document: doc, style: style, width: 320, diagram: false) { value in
            XCTAssertNil(value)
            denied += 1
        }
        XCTAssertEqual(denied, 2)
        XCTAssertEqual(ImageStub.log.count, 1)
    }
    @MainActor func testImageErrorsAndCancellation() async throws {
        let doc = try fixture("C11")
        let service = try stubResources(doc)
        var style = ReadingStyle()
        style.remote = true
        let stopped = service.request(
            "https://image.invalid/slow", document: doc, style: style, width: 490, diagram: false
        ) { _ in
            XCTFail("Cancelled image completed")
        }
        for _ in 0..<100 {
            if ImageStub.log.count > 0 { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        stopped?.cancel()
        let bad = [
            "http://image.invalid/photo", "https://image.invalid/missing",
            "https://image.invalid/huge", "https://image.invalid/broken", "bad.png",
        ]
        let done = expectation(description: "Rejected unsafe or corrupt data")
        done.expectedFulfillmentCount = bad.count
        for path in bad {
            service.request(path, document: doc, style: style, width: 400, diagram: false) { value in
                XCTAssertNil(value, path)
                done.fulfill()
            }
        }
        await fulfillment(of: [done], timeout: 3)
        for _ in 0..<100 {
            if ImageStub.lock.withLock({ ImageStub.cancelled.contains { $0.path == "/slow" } }) { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertTrue(ImageStub.lock.withLock { ImageStub.cancelled.contains { $0.path == "/slow" } })
        XCTAssertEqual(Set(ImageStub.log.compactMap { $0.url?.path }), ["/slow", "/huge", "/broken", "/missing"])
    }
}

extension RenderingTests {
    func testLocalImageFailuresAreActionable() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: dir) }
        let url = dir.appendingPathComponent("潮位 预报.PNG")
        func reason(_ file: URL) -> RasterService.LocalIssue? {
            if case .failure(let reason) = RasterService.inspect(file) { return reason }
            return nil
        }
        XCTAssertEqual(reason(url), .missing)
        XCTAssertEqual(reason(dir.appendingPathComponent("a.svg")), .unsupported)
        try Data().write(to: url)
        XCTAssertEqual(reason(url), .empty)
        let file = try FileHandle(forWritingTo: url)
        try file.truncate(atOffset: 64 << 20)
        try file.close()
        XCTAssertEqual(reason(url), .oversize)
        try Data([42]).write(to: url, options: .atomic)
        XCTAssertNil(reason(url))
        try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: url.path)
        if getuid() != 0 { XCTAssertEqual(reason(url), .permission) }
    }

    @MainActor func testImageGrantTargetsResolvedPictureAndPathIsSelectable() async throws {
        guard getuid() != 0 else { throw XCTSkip("Root can read mode 000 files") }
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let image = root.appendingPathComponent("图 标/app_icon.png")
        let document = root.appendingPathComponent("notes/report.md")
        try fm.createDirectory(at: image.deletingLastPathComponent(), withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        try fm.createDirectory(at: document.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data([1]).write(to: image)
        try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: image.path)
        let raw = "![icon](../图%20标/app_icon.png?size=2#icon)"
        let doc = try MarkdownAdapter.parse(Source(Data(raw.utf8), url: document))
        for width: CGFloat in [250, 960] {
            let view = reader()
            defer { view.closeDocument() }
            var grant: URL?, reveal: URL?, copied: String?
            view.onGrant = { grant = $0 }
            view.onRevealImage = { reveal = $0 }
            view.onCopy = { copied = $0 }
            var style = ReadingStyle()
            style.chinese = false
            view.setFrameSize(NSSize(width: width, height: 900))
            view.show(doc, source: false, style: style, anchor: nil)
            let tile = try XCTUnwrap(view.tiles[0])
            for _ in 0..<200 where tile.pending > 0 { try await Task.sleep(nanoseconds: 10_000_000) }
            let notice = try XCTUnwrap(tile.subviews.compactMap { $0 as? ImageNotice }.first)
            let fields = notice.subviews.compactMap { $0 as? NSTextView }
            XCTAssertEqual(fields.map(\.string), ["Read access required", image.path])
            XCTAssertTrue(fields.allSatisfy { $0.isSelectable && !$0.isEditable })
            for (index, item) in notice.subviews.enumerated() {
                XCTAssertTrue(notice.bounds.contains(item.frame))
                for other in notice.subviews.prefix(index) { XCTAssertFalse(item.frame.intersects(other.frame)) }
            }
            let buttons = notice.subviews.compactMap { $0 as? ReadingAction }
            for name in ["Allow folder access…", "Show in Finder", "Copy path"] {
                XCTAssertTrue(try XCTUnwrap(buttons.first { $0.title == name }).accessibilityPerformPress())
            }
            XCTAssertEqual(grant?.path, image.path)
            XCTAssertEqual(reveal?.path, image.path)
            XCTAssertEqual(copied, image.path)
            XCTAssertEqual(view.copyKind, .path)
        }
    }

    @MainActor func testImagePolicyNeverSuggestsFolderForBlockedURLs() throws {
        let doc = try fixture("C11")
        let service = try stubResources(doc)
        let cases: [(String, MediaIssue)] = [
            ("https://image.invalid/photo", .remoteOff), ("http://image.invalid/photo", .invalid),
            ("javascript:alert(1)", .invalid), ("//example.org/x.png", .invalid), ("", .invalid),
        ]
        var events = [MediaIssue]()
        for (path, _) in cases {
            service.requestResult(path, document: doc, style: ReadingStyle(), width: 450, diagram: false) {
                if case .failure(let issue) = $0 { events.append(issue) }
            }
        }
        XCTAssertEqual(events, cases.map { $0.1 })
        XCTAssertTrue(ImageStub.log.isEmpty)
    }
}
