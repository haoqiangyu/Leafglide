import CryptoKit
import XCTest

@testable import ReaderCore

final class DocumentTests: XCTestCase {
    let path = URL(fileURLWithPath: "/tmp/Leafglide/文档.md")
    func parse(_ raw: String) throws -> Snapshot { try MarkdownAdapter.parse(Source(Data(raw.utf8), url: path)) }
    func testUnicodeAndBOM() throws {
        let s = try parse("\u{feff}# 👩🏽‍💻 你好\r\n\r\ne\u{301} A **标题** &amp; \\*")
        XCTAssertEqual(s.source.text, "# 👩🏽‍💻 你好\r\n\r\ne\u{301} A **标题** &amp; \\*")
        XCTAssertEqual(s.copy(), "👩🏽‍💻 你好\ne\u{301} A 标题 & *")
        XCTAssertEqual(s.source.utf16(s.blocks[1].source.lowerBound), ("# 👩🏽‍💻 你好\r\n\r\n" as NSString).length)
        XCTAssertEqual(s.copy(try XCTUnwrap(Search.matches(in: s.body, query: "É").first)), "e\u{301}")
        XCTAssertEqual(s.copy(try XCTUnwrap(Search.matches(in: s.body, query: "👩").first)), "👩🏽‍💻")
        XCTAssertTrue(Search.matches(in: s.body, query: "a", exactCase: true).isEmpty)
        XCTAssertEqual(s.source.utf16(s.blocks[0].source.upperBound), ("# 👩🏽‍💻 你好" as NSString).length)
    }
    func testFootnotesHTMLLinksAndAlerts() throws {
        let d = try parse(
            """
            [Link][ref] [^hello] again [^hello]

            > [!TIP]
            > Use <kbd>Enter</kbd>.

            <details><summary>Summary</summary>

            ## Hidden

            </details>

            [^hello]: Note

            <script>danger()</script>

            [ref]: https://example.org/private
            """)
        XCTAssertTrue(d.copy().contains("Link [1] again [1]"))
        XCTAssertFalse(d.copy().contains("private"))
        XCTAssertTrue(d.copy().contains("<script>danger()</script>"))
        XCTAssertNotNil(d.targets["fn-1"])
        XCTAssertNotNil(d.targets["ref-1"])
        XCTAssertEqual(d.blocks[d.headings[0].block].folds.count, 1)
        XCTAssertEqual(Search.matches(in: d.body, query: "Hidden").count, 1)
        XCTAssertTrue(
            d.blocks.contains {
                if case .quote("TIP") = $0.kind { return true }
                return false
            })
    }
    func testMathProtection() throws {
        let d = try parse(
            #"""
            ---
            title: Example
            ---
            $x_1 * y_2$ and \(\alpha\) plus $5 and $10, `$k$` and \$3

            ```swift
            let cost = "$x$"
            ```

            \[
            a+b
            \]

            ## 中文
            """#)
        XCTAssertNotNil(d.metadata)
        XCTAssertEqual(d.objects.count, 3)
        XCTAssertTrue(d.copy().contains(#"x_1 * y_2 and \alpha plus $5 and $10, $k$ and $3"#), d.copy())
        XCTAssertTrue(d.copy().contains(#"let cost = "$x$""#))
        XCTAssertFalse(d.body.contains("alpha"))
        let block = try XCTUnwrap(d.blocks.last)
        XCTAssertEqual(
            String(
                decoding: d.source.text.utf8.dropFirst(block.source.lowerBound).prefix(block.source.count),
                as: UTF8.self), "## 中文")
        XCTAssertTrue(try parse("---\nnot front matter\n\n# Heading").copy().contains("not front matter"))
    }
    func testCopyAndDuplicateIDs() throws {
        let d = try parse(
            "# 中文！\n\n## 中文\n\n## 中文-1\n\n| A | B |\n|--|--:|\n| **é** | `3` |\n\n```js\n\tfoo  \n```")
        XCTAssertEqual(d.headings.map(\.id), ["中文", "中文-1", "中文-1-1"])
        XCTAssertTrue(d.copy().hasSuffix("A\tB\né\t3\n\tfoo  \n"), d.copy())
        guard case .table(let grid) = d.blocks[3].kind else { return XCTFail() }
        XCTAssertEqual(d.copy(grid.rows[1][0]), "é")
        XCTAssertEqual(grid.align, [0, 2])
        XCTAssertTrue(grid.markdown.contains("**é**"))
    }
    func testRestoreAndCancellation() throws {
        let text = "# Start\n\nFind this paragraph.\n\n# Done"
        let a = try parse(text)
        let p = try XCTUnwrap(a.anchor(a.body.range(of: "paragraph").location, y: -7))
        let b = try parse(String(repeating: "Added\n\n", count: 1000) + text)
        XCTAssertEqual(b.restore(p), b.body.range(of: "paragraph").location)
        let c = try parse("# Start\n\nDeleted.")
        XCTAssertEqual(c.restore(p), 0)
        XCTAssertThrowsError(try MarkdownAdapter.parse(a.source, cancelled: { true }))
        XCTAssertThrowsError(try parse(String(repeating: "> ", count: 1024)))
        XCTAssertThrowsError(try Source(Data([0xff, 0xfe]), url: path))
    }
    func testPaths() {
        XCTAssertEqual(Paths.resolve("../你好%20%25.md#here", relativeTo: path)?.path, "/tmp/你好 %.md")
        XCTAssertEqual(Paths.resolve("a%20b.md", relativeTo: path)?.path, "/tmp/Leafglide/a b.md")
        XCTAssertNil(Paths.resolve("javascript:alert(1)", relativeTo: path))
        XCTAssertNil(Paths.resolve("file:///etc/hosts", relativeTo: path))
        XCTAssertNil(Paths.resolve("//example.org", relativeTo: path))
    }
    func testFrozenCorpora() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Fixtures")
        let manifest = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(contentsOf: root.appendingPathComponent("manifest.json")))
                as? [String: [String: Any]])
        func digest(_ data: Data) -> String {
            SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        }
        for name in manifest.keys.sorted() {
            let url = root.appendingPathComponent("generated/\(name).md")
            guard FileManager.default.fileExists(atPath: url.path) else {
                throw XCTSkip("Run python3 Fixtures/generate.py first")
            }
            let info = manifest[name]!
            XCTAssertEqual(
                digest(try Data(contentsOf: url, options: .mappedIfSafe)), info["sha256"] as? String, name)
            if info["mode"] as? String == "reject" {
                XCTAssertThrowsError(try FileReader.read(url), name)
                continue
            }
            let snapshot = try MarkdownAdapter.parse(FileReader.read(url))
            XCTAssertEqual(
                Search.matches(in: snapshot.body, query: "GLIDE-END").count, info["hits"] as? Int, name)
            XCTAssertEqual(snapshot.headings.count, info["headings"] as? Int, name)
            if let hash = info["copySHA256"] as? String {
                XCTAssertEqual(digest(Data(snapshot.copy().utf8)), hash, name)
            }
            if let anchor = info["anchor"] as? String { XCTAssertNotNil(snapshot.targets[anchor], name) }
        }
    }
    func testAtomicReplaceThenInPlace() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("中文 %.md")
        try Data("one".utf8).write(to: file)
        let event = expectation(description: "Atomic, in place, delete, restore")
        var step = 0
        let watch = FileWatch(file) { url in
            let text = try? FileReader.read(url).text
            switch (step, text) {
            case (0, "two"):
                step += 1
                try? Data("three".utf8).write(to: file)
            case (1, "three"):
                step += 1
                try? FileManager.default.removeItem(at: file)
            case (2, nil):
                step += 1
                try? Data("four".utf8).write(to: file)
            case (3, "four"):
                step += 1
                event.fulfill()
            default: break
            }
        }
        defer { watch.stop() }
        try Data("two".utf8).write(to: file, options: .atomic)
        wait(for: [event], timeout: 5)
        XCTAssertEqual(step, 4)
    }
}
