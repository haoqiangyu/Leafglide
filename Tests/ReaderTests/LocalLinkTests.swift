import XCTest

@testable import ReaderCore

extension DocumentTests {
    func testLocalFileLinksSelectInFinder() throws {
        let target = "file:///Users/example/Downloads/Output/Example-App.ipa"
        for markup in ["[package](\(target))", "[package]\\(\(target))", "<\(target)>", target] {
            let doc = try parse(markup)
            let links = doc.blocks.flatMap(\.spans).compactMap { span -> String? in
                guard case .link(let url) = span.style else { return nil }
                return url
            }
            XCTAssertEqual(links, [target], markup)
        }
        XCTAssertEqual(Paths.linkDestination(target, relativeTo: path), .reveal(try XCTUnwrap(URL(string: target))))
        for link in ["file:///tmp/中文%20%23%3F.zip?raw=true#part", "FILE://LOCALHOST/tmp/中文%20%23%3F.zip",
                     "../中文%20%23%3F.zip", "/tmp/中文%20%23%3F.zip"] {
            XCTAssertEqual(Paths.linkDestination(link, relativeTo: path),
                           .reveal(URL(fileURLWithPath: "/tmp/中文 #?.zip")), link)
        }
        XCTAssertEqual(Paths.linkDestination("file:///tmp/guide.MD#\u{301}part", relativeTo: path),
                       .document(URL(fileURLWithPath: "/tmp/guide.MD")))
        XCTAssertEqual(Paths.linkDestination("#anchor", relativeTo: path), .document(path))
        XCTAssertEqual(Paths.linkDestination("file:///tmp/folder/", relativeTo: path),
                       .reveal(URL(fileURLWithPath: "/tmp/folder/", isDirectory: true)))
        let web = try XCTUnwrap(URL(string: "https://example.net/download.ipa"))
        XCTAssertEqual(Paths.linkDestination(web.absoluteString, relativeTo: path), .system(web))
    }

    func testFileLinksRejectNonlocalOrMalformedTargets() {
        for link in ["file://server/test.ipa", "file://user@localhost/tmp/x", "file://localhost:80/tmp/x",
                     "file:relative", "file:////host/path", "file:///tmp/%00.md", "file:///tmp/%xx",
                     "file://", "//server/path", "javascript:alert(1)", "data:text/plain,hello"] {
            switch Paths.linkDestination(link, relativeTo: path) {
            case .invalid, .remoteFile, .blocked: break
            default: XCTFail(link)
            }
        }
        // Resolving an inline image does not count as activating a link.
        XCTAssertNil(Paths.resolve("file:///tmp/picture.png", relativeTo: path))
    }
}
