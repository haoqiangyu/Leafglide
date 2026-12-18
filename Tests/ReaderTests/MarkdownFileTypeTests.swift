import UniformTypeIdentifiers
import XCTest
@testable import ReaderCore

final class MarkdownFileTypeTests: XCTestCase {
    func testPreferredContentTypeMatchesFinderFilesIncludingMixedCase() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        for name in Paths.extensions + ["MD", "Md", "MaRkDoWn", "MkD", "MDOWN"] {
            let file = dir.appendingPathComponent("海风 90%." + name)
            try Data("# Test".utf8).write(to: file)
            let actual = try XCTUnwrap(file.resourceValues(forKeys: [.contentTypeKey]).contentType)
            let resolved = MarkdownFileType.resolve(name)
            if MarkdownFileType.accepts(name.lowercased(), identifier: actual.identifier,
                suffixes: actual.tags[.filenameExtension] ?? [], text: actual.conforms(to: .plainText),
                dynamic: actual.isDynamic)
            {
                XCTAssertEqual(resolved, actual, name)
            } else { XCTAssertNil(resolved) }
        }
    }

    func testGenericAndMixedRegistrationsCannotChangeOtherFiles() {
        for suffix in ["txt", "rtf", "pdf", "md.exe", ".md", "", "markdown.txt", "mdx"] {
            XCTAssertNil(MarkdownFileType.resolve(suffix))
        }
        for id in [UTType.item, .text, .data, .plainText, .sourceCode, .content] {
            XCTAssertFalse(MarkdownFileType.accepts("md", identifier: id.identifier, suffixes: ["md"],
                                                   text: true, dynamic: false))
        }
        for aliases in [["md", "TXT"], ["md", "html"], ["md", "zip"], [], ["markdown"]] {
            XCTAssertFalse(MarkdownFileType.accepts("md", identifier: "com.example.mixed",
                                                   suffixes: aliases, text: true, dynamic: false))
        }
        XCTAssertFalse(MarkdownFileType.accepts("md", identifier: "app.other.binary",
                                               suffixes: ["md"], text: false, dynamic: false))
        XCTAssertTrue(MarkdownFileType.accepts("md", identifier: "net.daringfireball.markdown",
                                              suffixes: ["MD", "markdown"], text: false, dynamic: false))
    }

    func testGroupsReflectEffectiveFileTypesAndDoNotMergeUnresolvedRows() throws {
        let shared = try XCTUnwrap(UTType(filenameExtension: "leafglide-test-group"))
        let other = try XCTUnwrap(UTType(filenameExtension: "leafglide-test-alt"))
        let rows = MarkdownFileType.groups { $0 == "mdown" ? other : shared }
        XCTAssertEqual(rows.map(\.suffixes), [["md", "markdown", "mkd"], ["mdown"]])
        let unavailable = MarkdownFileType.groups { ["md", "markdown"].contains($0) ? shared : nil }
        XCTAssertEqual(unavailable.map(\.suffixes), [["md", "markdown"], ["mkd"], ["mdown"]])
        XCTAssertEqual(Set(unavailable.map(\.id)).count, 3)
        XCTAssertTrue(unavailable.dropFirst().allSatisfy { $0.type == nil })
    }
}
