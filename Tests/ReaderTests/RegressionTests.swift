import AppKit
@testable import ReaderCore
import XCTest

@testable import ReaderRendering

final class RegressionTests: XCTestCase {
    let base = URL(fileURLWithPath: "/tmp/leafglide-regression.md")
    func parse(_ string: String, preserve: Bool = false) throws -> Snapshot {
        try MarkdownAdapter.parse(Source(Data(string.utf8), url: base), preserveBreaks: preserve)
    }
    func testLongPlainLineNextToURL() throws {
        let line = String(repeating: "A", count: 200_000) + ": https://example.org/abc"
        let snapshot = try parse(line)
        XCTAssertEqual(snapshot.copy(), line)
        XCTAssertTrue(
            snapshot.blocks[0].spans.contains {
                if case .link("https://example.org/abc") = $0.style { return true }
                return false
            })
    }
    func testCancellationAtSynchronousParserBoundary() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Fixtures/generated")
        let small = root.appendingPathComponent("C01.md")
        guard FileManager.default.fileExists(atPath: small.path) else { throw XCTSkip("Generate fixtures first") }
        for name in ["C03", "C04", "C06", "C07", "C15-B"] {
            var since = ProcessInfo.processInfo.systemUptime
            var entered = false
            do {
                let large = try FileReader.read(root.appendingPathComponent("\(name).md"))
                // Scanners can now poll cancellation during pre-processing.
                // Start the clock at the actual synchronous parser boundary.
                _ = try MarkdownAdapter.parse(large, compact: true, beforeMarkdown: {
                    entered = true
                    since = ProcessInfo.processInfo.systemUptime
                }, cancelled: { entered })
                XCTFail("Unexpected commit for \(name)")
            } catch Failure.complexity {
                XCTAssertEqual(name, "C15-B")
                XCTAssertFalse(entered)
            } catch is CancellationError {
                XCTAssertTrue(entered)
            }
            let wait = ProcessInfo.processInfo.systemUptime - since
            let doc = try MarkdownAdapter.parse(FileReader.read(small))
            XCTAssertEqual(doc.headings.count, 38)
            print(
                "SWITCH \(name) waitMs \(wait * 1000) includingSmallMs \((ProcessInfo.processInfo.systemUptime - since) * 1000)"
            )
            #if !DEBUG
                XCTAssertLessThan(wait, 1, name)
            #endif
        }
    }
    func testSourceToLogicalRanges() throws {
        let doc = try parse("# 你好\r\n\r\n**标记** 👩‍💻 [jump](https://example.org) and `code`\r\n")
        for phrase in ["你好", "标记", "jump", "code"] {
            let raw = (doc.source.text as NSString).range(of: phrase).location
            let plain = doc.body.range(of: phrase).location
            XCTAssertEqual(doc.position(sourceOffset: raw), plain, phrase)
            XCTAssertEqual(doc.sourcePosition(plain), raw, phrase)
        }
        let table = try parse("| 注释 | 状态 |\n|---|---|\n| A | **B** |")
        let p = try XCTUnwrap(Search.matches(in: table.body, query: "B").first)
        XCTAssertEqual(table.position(sourceOffset: table.sourcePosition(p.location)), p.location)
        let equation = try parse(#"This $x_1$ and $x^2$ precedes **target**."#)
        XCTAssertEqual(
            equation.sourcePosition(equation.body.range(of: "target").location),
            (equation.source.text as NSString).range(of: "target").location)
    }
    func testExtensionsBoundaries() throws {
        let doc = try parse(
            #"""
            Planet
            ======

            \*keep\* &amp; ~~old~~ and <sup>2</sup><br>new

            [site](https://example.org/hidden) and ![icon](secret.png)

            `$literal$` and $1 + 2$ plus \$4, $5 and $10

                price = "$99"

            > [!CAUTION]
            > Look

            ```mermaid
            flowchart LR
            A-->B
            ```
            """#)
        XCTAssertEqual(doc.headings.first?.title, "Planet")
        XCTAssertTrue(doc.copy().contains("*keep* & old and 2\nnew"), doc.copy())
        XCTAssertTrue(doc.copy().contains("$literal$ and 1 + 2 plus $4, $5 and $10"), doc.copy())
        XCTAssertTrue(doc.copy().contains("price = \"$99\""))
        XCTAssertEqual(Search.matches(in: doc.body, query: "hidden").count, 0)
        XCTAssertEqual(Search.matches(in: doc.body, query: "secret.png").count, 0)
        XCTAssertEqual(Search.matches(in: doc.body, query: "flowchart").count, 0)
        XCTAssertTrue(doc.copy().contains("A-->B"))
        XCTAssertFalse(doc.copy().contains("[!CAUTION]"))
        XCTAssertTrue(try parse("第一行\n第二行", preserve: true).copy().contains("\n"))
    }
    func testFolderBoundaries() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        for dir in ["docs", ".git", "node_modules", "build"] {
            let child = root.appendingPathComponent(dir, isDirectory: true)
            try FileManager.default.createDirectory(at: child, withIntermediateDirectories: true)
            try Data("readable".utf8).write(to: child.appendingPathComponent("Guide.md"))
        }
        try FileManager.default.createSymbolicLink(
            at: root.appendingPathComponent("loop"), withDestinationURL: root)
        try Data().write(to: root.appendingPathComponent(".hidden.md"))
        try Data().write(to: root.appendingPathComponent("skip.txt"))
        let rootOnly = try Tree.scan(root, expanded: [], hidden: false, filter: "", cancelled: { false })
        XCTAssertEqual(rootOnly.map(\.url.lastPathComponent), ["docs"])
        let filtered = try Tree.scan(root, expanded: [], hidden: true, filter: "guide", cancelled: { false })
        XCTAssertEqual(filtered.map(\.url.lastPathComponent), ["Guide.md"])
        XCTAssertEqual(try Tree.scan(root, expanded: [], hidden: true, filter: "", cancelled: { true }).count, 0)
        XCTAssertThrowsError(try FileReader.read(root))
    }
    @MainActor func testRecycledSurfacesAndAccessibility() throws {
        _ = NSApplication.shared
        let v = ReadingView(frame: NSRect(x: 0, y: 0, width: 730, height: 490))
        let original = try parse(
            String(repeating: "```swift\nlet value = 21\n```\n\n", count: 500) + "## Old end")
        v.show(original, source: false, style: ReadingStyle(), anchor: nil)
        let proxy = v.page.documentElement
        let end = original.body.range(of: "Old end")
        XCTAssertEqual(proxy.accessibilityString(for: end), "Old end")
        proxy.setAccessibilitySelectedTextRange(end)
        XCTAssertEqual(v.selectedText, "Old end")
        XCTAssertTrue(v.tiles.keys.contains(v.model.index(end.location)))
        v.closeDocument()
        let current = try parse("# New document\n\nOrange")
        v.show(current, source: false, style: ReadingStyle(), anchor: nil)
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.03))
        XCTAssertTrue(v.usesTextKit2)
        XCTAssertEqual(v.selectedText, "")
        let text = v.tiles.values.flatMap(\.texts).map(\.string)
        XCTAssertEqual(Set(text), Set(["New document", "Orange"]))
        XCTAssertEqual(proxy.accessibilityNumberOfCharacters(), current.body.length)
        XCTAssertNil(proxy.accessibilityString(for: end))
    }
}
