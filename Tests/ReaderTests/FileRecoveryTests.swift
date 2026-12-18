import Foundation
import XCTest

@testable import ReaderCore

final class FileRecoveryTests: XCTestCase {
    func testCoordinatorAndHandlePermissionErrorsAreEquivalent() {
        let raw = NSError(domain: NSPOSIXErrorDomain, code: Int(EPERM))
        let nested = NSError(
            domain: NSCocoaErrorDomain, code: NSFileReadUnknownError,
            userInfo: [NSUnderlyingErrorKey: raw])
        for error in [
            raw, nested, NSError(domain: NSPOSIXErrorDomain, code: Int(EACCES)),
            NSError(domain: NSCocoaErrorDomain, code: NSFileReadNoPermissionError),
        ] {
            XCTAssertEqual(FileReader.classify(error), .permission)
        }
    }

    func testMissingUnrelatedAndDocumentErrorsStayDistinct() {
        for error in [
            NSError(domain: NSCocoaErrorDomain, code: NSFileReadNoSuchFileError),
            NSError(domain: NSCocoaErrorDomain, code: NSFileNoSuchFileError),
            NSError(domain: NSPOSIXErrorDomain, code: Int(ENOENT)),
            NSError(domain: NSPOSIXErrorDomain, code: Int(ENOTDIR)),
        ] {
            XCTAssertEqual(FileReader.classify(error), .missing)
        }
        XCTAssertEqual(FileReader.classify(nil), .unreadable)
        XCTAssertEqual(
            FileReader.classify(NSError(domain: "Other", code: NSFileReadNoPermissionError)), .unreadable)
        for error: Failure in [
            .encoding, .tooLarge, .parser, .unstable, .complexity, .missing, .permission, .unreadable,
        ] {
            XCTAssertEqual(FileReader.classify(error), error)
        }
    }

    func testUnresolvableBookmarkCanRecoverAnIndependentlyAccessibleFile() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("文件 100%.md")
        var ref = Reference(url)
        ref.bookmark = Data([0, 1, 2, 3])
        let saved = try JSONEncoder().encode(ref)
        var restored = try JSONDecoder().decode(Reference.self, from: saved)
        weak var released: Scope?
        do {
            let current = restored.access()
            released = current
            XCTAssertEqual(current.url, url)
            XCTAssertThrowsError(try FileReader.read(current.url)) { XCTAssertEqual($0 as? Failure, .missing) }
            try Data("# one".utf8).write(to: url)
            XCTAssertEqual(try FileReader.read(current.url).text, "# one")
            withExtendedLifetime(current) {}
        }
        XCTAssertNil(released)
    }

    func testRelativeLinkAfterDirectoryChangeKeepsEncodedFilenameAndFragment() throws {
        let base = URL(fileURLWithPath: "/tmp/资料 区/章节/原稿.md")
        let moved = URL(fileURLWithPath: "/tmp/归档/章节/新稿.md")
        let value = "../同级%20%25%23.md#%E7%BB%88%E7%82%B9"
        XCTAssertEqual(Paths.resolve(value, relativeTo: base)?.path, "/tmp/资料 区/同级 %#.md")
        XCTAssertEqual(Paths.resolve(value, relativeTo: moved)?.path, "/tmp/归档/同级 %#.md")
        XCTAssertNil(Paths.resolve("../%00.md", relativeTo: moved))
    }
}
