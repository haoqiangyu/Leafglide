import Foundation
import ReaderCore
import XCTest

final class FolderTextSearchTests: XCTestCase {
    private let fm = FileManager.default
    private func directory() throws -> URL {
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: root) }
        return root
    }
    private func write(_ root: URL, _ path: String, _ text: String) throws {
        let file = root.appendingPathComponent(path)
        try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file)
    }
    private func scan(_ root: URL, _ query: String, exact: Bool = false, hidden: Bool = false, limit: Int = 10000)
        throws -> [FolderTextSearch.Batch]
    {
        var batches = [FolderTextSearch.Batch]()
        try FolderTextSearch.scan(root, query: query, exact: exact, hidden: hidden, preserve: false,
                                  language: .english, limit: limit, cancelled: { false }) { batches.append($0) }
        return batches
    }
    func testCombinedScopeAndTXTPreference() throws {
        let root = try directory(), other = try directory()
        try write(root, "one.md", "needle")
        try write(root, "two.TXT", "needle")
        try write(root, "three.md", "needle")
        try write(other, "four.txt", "needle")
        try write(other, "five.md", "needle")
        let opened = [root.appendingPathComponent("one.md"), other.appendingPathComponent("four.txt")]
            .map { FolderTextSearch.OpenDocument(Reference($0)) }
        var index = Tree.Index()
        for include in [false, true, false] {
            let tree = try Tree.snapshot(root, expanded: [], hidden: false, filter: "",
                                         includeTXT: include, index: index, cancelled: { false })
            index = tree.index
            XCTAssertEqual(tree.rows.count, include ? 3 : 2)
            let scope = FolderTextSearch.Scope.folder(root, hidden: false, includeTXT: include, opened: opened)
            var files = [String]()
            try FolderTextSearch.scan(scope, query: "needle", exact: false, preserve: false,
                                      language: .english, cancelled: { false }) { batch in
                files += batch.groups.map { $0.url.lastPathComponent }
            }
            XCTAssertEqual(files.sorted(), ["four.txt", "one.md", "three.md"] + (include ? ["two.TXT"] : []))
        }
    }

    func testOpenDocumentsIncludeLiveSnapshotAndDormantTextWithoutSiblings() throws {
        let root = try directory()
        try write(root, "Leaf.md", "Leaf in the reader")
        try write(root, "sub/leaf.txt", "leaf in a text file")
        try write(root, "unopened.md", "Leaf outside the tab list")
        let file = root.appendingPathComponent("Leaf.md")
        let text = root.appendingPathComponent("sub/leaf.txt")
        let snapshot = try MarkdownAdapter.parse(FileReader.read(file))
        try write(root, "Leaf.md", "Changed on disk")
        let scope = FolderTextSearch.Scope.documents([
            .init(Reference(file), snapshot: snapshot), .init(Reference(text)),
            .init(Reference(root.appendingPathComponent("missing.md")))
        ])
        for exact in [false, true] {
            var batches = [FolderTextSearch.Batch]()
            try FolderTextSearch.scan(scope, query: "Leaf", exact: exact, preserve: false, language: .english,
                                      cancelled: { false }) { batches.append($0) }
            let groups = batches.flatMap(\.groups)
            XCTAssertEqual(groups.map(\.url), exact ? [file] : [file, text])
            XCTAssertEqual(groups.first?.digest, snapshot.source.digest)
            XCTAssertEqual(batches.reduce(0) { $0 + $1.skipped }, 1)
            let names = try Tree.matchingNames([file, text], query: "Leaf", exact: exact, cancelled: { false })
            XCTAssertEqual(names, exact ? [file] : [file, text])
        }
        XCTAssertThrowsError(try FolderTextSearch.scan(
            scope, query: "Leaf", exact: false, preserve: false, language: .english,
            cancelled: { true }, deliver: { _ in XCTFail("Cancelled scan published results") }
        )) { XCTAssertTrue($0 is CancellationError) }
    }

    func testNamesAndBodyUseTheSameCaseChoice() throws {
        let root = try directory()
        try write(root, "Leaf.md", "Leaf")
        try write(root, "sub/leaf.md", "leaf")
        try write(root, "notes.md", "Leaf")
        try write(root, "Leaflet.md", "Other")
        for exact in [true, false] {
            let names = try Tree.snapshot(root, expanded: [], hidden: false, filter: "Leaf", exact: exact,
                                          cancelled: { false }).rows.map(\.name)
            XCTAssertEqual(names, exact ? ["Leaf.md", "Leaflet.md"] : ["Leaf.md", "leaf.md", "Leaflet.md"])
            let body = try scan(root, "Leaf", exact: exact).flatMap(\.groups).map { $0.url.lastPathComponent }
            XCTAssertEqual(Set(body), exact ? ["Leaf.md", "notes.md"] : ["Leaf.md", "leaf.md", "notes.md"])
        }
    }

    func testRenderedTextAndNavigationOffsets() throws {
        let root = try directory()
        try write(root, "README.md", "# 👩🏽‍💻\n\n**Leaf**glide [LeafGlide](https://Leafglide)")
        try write(root, "team/sub/README.md", "中文 leafglide")
        try write(root, "Leafglide.md", "[documentation](https://Leafglide)")
        let groups = try scan(root, "Leafglide").flatMap(\.groups)
        XCTAssertEqual(groups.count, 2)
        XCTAssertEqual(groups.flatMap(\.hits).count, 3)
        for group in groups {
            let snapshot = try MarkdownAdapter.parse(FileReader.read(group.url))
            XCTAssertEqual(group.digest, snapshot.source.digest)
            for hit in group.hits {
                XCTAssertEqual(snapshot.body.substring(with: hit.range), hit.excerpt.match)
                XCTAssertEqual(hit.excerpt.match.lowercased(), "leafglide")
            }
        }
        XCTAssertEqual(try scan(root, "Leafglide", exact: true).flatMap(\.groups).flatMap(\.hits).count, 1)
    }
    func testTreeScopeAndUnreadableInput() throws {
        let root = try directory(), other = try directory()
        for path in ["a.md", "b.Markdown", "d/1.mdown", "d/2.mkd", ".hidden/secret.md", ".hidden.md",
                     "node_modules/b.md", ".git/file.md", "target/out.md", "a.txt", "binary.png"] {
            try write(root, path, "关键词")
        }
        try write(root, "broken.md", "关键词\0")
        try write(other, "outside.md", "关键词")
        try fm.createSymbolicLink(at: root.appendingPathComponent("link"), withDestinationURL: other)
        try fm.createSymbolicLink(at: root.appendingPathComponent("alias.md"),
                                  withDestinationURL: other.appendingPathComponent("outside.md"))
        let batches = try scan(root, "关键词")
        XCTAssertEqual(batches.reduce(0) { $0 + $1.skipped }, 1)
        XCTAssertEqual(Set(batches.flatMap(\.groups).map { $0.url.lastPathComponent }),
                       ["a.md", "b.Markdown", "1.mdown", "2.mkd"])
        XCTAssertEqual(try scan(root, "关键词", hidden: true).flatMap(\.groups).count, 6)
    }
    func testCancellationAndLimit() throws {
        let root = try directory()
        try write(root, "a.md", "ab ab ab ab")
        XCTAssertTrue(try scan(root, "").isEmpty)
        XCTAssertFalse(try scan(root, "ab", limit: 4).contains { $0.truncated })
        let batches = try scan(root, "ab", limit: 3)
        XCTAssertTrue(batches.contains { $0.truncated })
        XCTAssertEqual(batches.flatMap(\.groups).flatMap(\.hits).count, 3)
        try write(root, "b.md", "ab")
        var deliveries = 0
        XCTAssertThrowsError(try FolderTextSearch.scan(
            root, query: "ab", exact: false, hidden: false, preserve: false, language: .english,
            cancelled: { deliveries > 0 }, deliver: { _ in deliveries += 1 }
        )) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertEqual(deliveries, 1)
    }
}
