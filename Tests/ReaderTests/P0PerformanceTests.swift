import Foundation
import XCTest

@testable import ReaderCore

final class P0PerformanceTests: XCTestCase {
    private func input(_ text: String) throws -> Source {
        try Source(Data(text.utf8), url: URL(fileURLWithPath: "/fixture.md"))
    }

    private func packet(_ doc: Snapshot) throws -> Data {
        let packet = try SnapshotPacket()
        try packet.encode(doc)
        var data = Data()
        packet.send { data.append(contentsOf: $0) }
        return data
    }

    private func assertEquivalent(_ source: Source, preserve: Bool = false) throws {
        let original = try MarkdownAdapter.parse(source, preserveBreaks: preserve, compact: true, directParagraphs: false)
        let candidate = try MarkdownAdapter.parse(source, preserveBreaks: preserve, compact: true, directParagraphs: true)
        // Packet encoding iterates a randomly seeded Dictionary. Check all
        // keys and values first, then share its order for the byte comparison.
        XCTAssertEqual(original.primaryTargets, candidate.primaryTargets)
        let normalized = Snapshot(source: candidate.source, body: candidate.body, blocks: candidate.blocks,
                                  headings: candidate.headings, metadata: candidate.metadata,
                                  targets: original.primaryTargets, objects: candidate.objects,
                                  imageFallbacks: candidate.imageFallbacks, namedAnchors: candidate.namedAnchors)
        XCTAssertTrue(try packet(original) == packet(normalized))
        XCTAssertTrue(original.copy().utf8.elementsEqual(candidate.copy().utf8))
    }

    private let paragraphs = String(repeating: "**中文** 👩🏽‍💻 e\u{301} &amp; [*read*](guide.md?a=1&amp;b=2)\r\n\r\n", count: 4600)

    func testDirectMappingAndCancellation() throws {
        let source = try input(paragraphs)
        let plan = try Protection(source)
        let parts = try XCTUnwrap(plan.sections())
        XCTAssertGreaterThan(parts.count, 1)
        let direct = Builder(source, plan, false, { false })
        for part in parts {
            let n = try direct.appendDirectSection(plan.slice(part), part: part, initialCount: direct.blocks.count)
            XCTAssertNotNil(n)
        }
        XCTAssertEqual(direct.blocks.count, 4600)
        for preserve in [true, false] { try assertEquivalent(source, preserve: preserve) }
        var checks = 0
        let cancelled = Builder(source, plan, false) {
            checks += 1
            return checks > 1000
        }
        XCTAssertThrowsError(try cancelled.appendDirectSection(plan.slice(parts[0]), part: parts[0], initialCount: 0)) {
            XCTAssertTrue($0 is CancellationError)
        }
        XCTAssertTrue(cancelled.blocks.isEmpty)
        XCTAssertThrowsError(try MarkdownAdapter.parse(source, preserveBreaks: false, compact: true,
                                                      blockLimit: 20, directParagraphs: true)) {
            guard case Failure.complexity = $0 else { return XCTFail("Lost block limit") }
        }
    }

    func testLateFallbackLeavesPreviousSectionsIntact() throws {
        for tail in ["- outer\n  > # nested heading", "- outer\n  > > deeper", "> # Heading", "> text\n>\n> - list"] {
            let source = try input(paragraphs + tail)
            let plan = try Protection(source)
            let parts = try XCTUnwrap(plan.sections())
            XCTAssertGreaterThan(parts.count, 1)
            let direct = Builder(source, plan, false, { false })
            for part in parts.dropLast() {
                XCTAssertNotNil(try direct.appendDirectSection(plan.slice(part), part: part, initialCount: direct.blocks.count))
            }
            let last = try XCTUnwrap(parts.last)
            let before = direct.body
            let count = direct.blocks.count
            XCTAssertNil(try direct.appendDirectSection(plan.slice(last), part: last, initialCount: count))
            XCTAssertEqual(before, direct.body)
            XCTAssertEqual(count, direct.blocks.count)
            try assertEquivalent(source)
        }
        try assertEquivalent(input(paragraphs + "<b>html</b>"))
    }

    func testListQuotesPreserveMarkersAndMappings() throws {
        let rows = """
        7. > first **quoted**
           >
           > second
        8. ordinary
           > [!TIP]
           > [read](guide.md) 👩🏽‍💻
        9. last

        - [x] done
          > nested
          > next
        - [ ] next
          - > *inside* `code`
        """
        let item = try input(rows)
        let plan = try Protection(item)
        let builder = Builder(item, plan, false, { false })
        XCTAssertNotNil(try builder.appendDirectSection(plan, part: nil, initialCount: 0))
        XCTAssertTrue(builder.body.hasPrefix("7. first quoted\n7. second\n8. ordinary\nTIP"))
        XCTAssertTrue(builder.body.contains("9. last\n☑ done\nnested next\n☐ next\n• inside code"))
        let many = try input(String(repeating: rows + "\n\n", count: 250))
        for preserve in [false, true] {
            try assertEquivalent(many, preserve: preserve)
            try assertEquivalent(input(paragraphs + rows), preserve: preserve)
        }
        let limited = Builder(item, plan, false, { false })
        limited.blockLimit = 3
        XCTAssertThrowsError(try limited.appendDirectSection(plan, part: nil, initialCount: 0)) {
            guard case Failure.complexity = $0 else { return XCTFail("Lost block limit") }
        }
    }

    func testQuotedListItemsMatchReferenceAtEveryPosition() throws {
        // Call the direct writer explicitly so the small-file threshold and
        // section fallback cannot mask differences in these small examples.
        for prefix in ["- > ", "0) > ", "12. > ", "- [ ] item\n  > ", "- [x] done\n  - > "] {
            let indent = String(repeating: " ", count: prefix.split(separator: "\n").last!.utf8.count - 2)
            for text in ["", "[!TIP]", "**[!NOTE]** text", "中文 [链接](a) 👩🏽‍💻", "![*title*](p.png)"] {
                let quote = prefix + text + "\n" + indent + "> soft  \n" + indent + "> break\n"
                    + indent + ">\n" + indent + "> `code` &amp; ~~removed~~\n"
                for newline in ["\n", "\r\n"] {
                    let item = try input(quote.replacingOccurrences(of: "\n", with: newline))
                    let plan = try Protection(item)
                    for preserve in [false, true] {
                        let builder = Builder(item, plan, preserve, { false })
                        XCTAssertNotNil(try builder.appendDirectSection(plan, part: nil, initialCount: 0))
                        let direct = builder.result(indexAnchors: true)
                        let old = try MarkdownAdapter.parse(
                            item, preserveBreaks: preserve, compact: true, directParagraphs: false)
                        XCTAssertTrue(try packet(old) == packet(direct), quote)
                        XCTAssertTrue(old.copy().utf8.elementsEqual(direct.copy().utf8), quote)
                    }
                }
            }
        }
    }

    func testIndentedFenceKeepsUnsplitFallback() throws {
        let source = try input(paragraphs + "- item\n\n  ```\n  code\n  ```")
        let plan = try Protection(source)
        XCTAssertNil(try plan.sections())
        let direct = Builder(source, plan, false, { false })
        XCTAssertNil(try direct.appendDirectSection(plan, part: nil, initialCount: 0))
        XCTAssertTrue(direct.blocks.isEmpty)
        XCTAssertTrue(direct.body.isEmpty)
        try assertEquivalent(source)
    }

    func testDirectMixedBlocksAndProtectedOffsets() throws {
        let inputText = """
        # 标题

        A *word* **bold** ~~removed~~ `code` 👩🏽‍💻 `` a`b `` [site](guide.md) ![alt](p.png) ![](x)
        中文
        下一行

        9. first
        1. next

        - [x] task
          3. nested
          1. **next**

             a second paragraph
        - [ ] task

        ![*styled* ~~remove~~ [caption](link) `code`](p.png)

        > [!TIP]
        > **word**
        >
        > more

        > **[!NOTE]** important

        > quote
        >
        > [link](a)

        name|value
        :--|--:
        **a**|中

        ```swift extra
        let x = 1
        ```

        ---

        $x+y$ [^a] foo

        [^a]: hello

        """
        let source = try input(String(repeating: inputText + "\n", count: 180))
        let plan = try Protection(source)
        XCTAssertTrue(plan.canReadDirectly)
        let builder = Builder(source, plan, false, { false })
        XCTAssertNotNil(try builder.appendDirectSection(plan, part: nil, initialCount: 0))
        XCTAssertEqual(builder.headings.count, 180)
        for preserve in [false, true] { try assertEquivalent(source, preserve: preserve) }
    }

    func testDirectFallbackForComplexInlineOrLimit() throws {
        for tail in ["- outer\n  - nested", "end `code`", "~~removed~~", "- [x] done", "a | b\n:-| -:\nx | y"] {
            let source = try input(paragraphs + tail)
            let plan = try Protection(source)
            let builder = Builder(source, plan, false, { false })
            XCTAssertNotNil(try builder.appendDirectSection(plan, part: nil, initialCount: 0))
            try assertEquivalent(source)
            let limited = Builder(source, plan, false, { false })
            limited.blockLimit = 1
            XCTAssertThrowsError(try limited.appendDirectSection(plan, part: nil, initialCount: 0)) {
                guard case Failure.complexity = $0 else { return XCTFail("Lost block limit") }
            }
        }
    }

    func testDistantReferenceAndSoftBreakModes() throws {
        let body = "[read][id]\n\n" + String(repeating: "ordinary text\n\n", count: 5200)
        for defined in [false, true, false] {
            let source = try input(body + (defined ? "[id]: guide.md\n" : ""))
            let doc = try MarkdownAdapter.parse(source)
            XCTAssertTrue(doc.body.hasPrefix(defined ? "read" : "[read][id]"))
            XCTAssertEqual(doc.blocks.first?.spans.contains {
                if case .link("guide.md") = $0.style { return true }
                return false
            }, defined)
            try assertEquivalent(source)
        }
        let source = try input("中\n文")
        for preserve in [false, true] {
            let doc = try MarkdownAdapter.parse(source, preserveBreaks: preserve)
            XCTAssertEqual(doc.body as String, preserve ? "中\n文" : "中文")
        }
    }

    private func directory() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: root) }
        return root
    }

    private func scan(_ root: URL, _ query: String, _ lanes: Int, limit: Int = 10000, exact: Bool = true)
        throws -> [FolderTextSearch.Batch]
    {
        var batches = [FolderTextSearch.Batch]()
        try FolderTextSearch.scan(.folder(root, hidden: false), query: query, exact: exact, preserve: false,
                                  language: .english, limit: limit, lanes: lanes, cancelled: { false }) { batches.append($0) }
        return batches
    }

    func testDisplayedTextSearch() throws {
        let root = try directory()
        let cases: [(String, String, Int)] = [
            ("1. a\n1. b", "2", 1), ("[^a]\n\n[^a]: Hello", "1", 2), ("straße", "strasse", 1),
            ("\u{212A}ite", "Kite", 1), ("\u{FA19}", "神", 1), ("Leaf\nZebra", "Leaf Zebra", 1),
            ("[Leaf](" + String(repeating: "x", count: 5000) + ")Zebra", "LeafZebra", 1),
            ("**Leaf**glide", "Leafglide", 1), ("aaab", "aa", 1), ("aaab", "aab", 1)
        ]
        for (text, query, count) in cases {
            try Data(text.utf8).write(to: root.appendingPathComponent("text.md"))
            for lanes in [1, 2, 4] {
                let hits = try scan(root, query, lanes, exact: query != "strasse").flatMap(\.groups).flatMap(\.hits)
                XCTAssertEqual(hits.count, count, query)
                if ["aa", "aab", "Leafglide"].contains(query) {
                    XCTAssertEqual(hits.first?.range, NSRange(location: query == "aab" ? 1 : 0, length: query.utf16.count))
                }
            }
        }
    }

    func testOrderedMergeLimitsSkippedFilesAndCancellation() throws {
        let root = try directory()
        for i in 0..<17 {
            let body = i == 6 ? String(repeating: "abc\n\n", count: 106000) : String(repeating: "word ", count: i * 50)
            try Data((body + "\n\n**Leaf**glide").utf8).write(to: root.appendingPathComponent("\(i).md"))
        }
        try Data([0xff, 0xfe, 0xff]).write(to: root.appendingPathComponent("bad.md"))
        for limit in [1, 3, 16, 17, 18] {
            let reference = try scan(root, "Leafglide", 1, limit: limit)
            let expected = reference.flatMap(\.groups)
            XCTAssertEqual(expected.count, min(limit, 17))
            for lanes in [2, 4] {
                let batches = try scan(root, "Leafglide", lanes, limit: limit)
                let groups = batches.flatMap(\.groups)
                XCTAssertEqual(groups.map(\.url), expected.map(\.url))
                XCTAssertEqual(groups.map(\.digest), expected.map(\.digest))
                XCTAssertEqual(groups.flatMap(\.hits).map(\.range), expected.flatMap(\.hits).map(\.range))
                XCTAssertEqual(batches.contains(where: \.truncated), limit < 17)
                XCTAssertEqual(batches.reduce(0) { $0 + $1.skipped }, reference.reduce(0) { $0 + $1.skipped })
            }
        }
        var deliveries = 0
        XCTAssertThrowsError(try FolderTextSearch.scan(.folder(root, hidden: false), query: "Leafglide",
            exact: true, preserve: false, language: .english, lanes: 4, cancelled: { deliveries > 0 }) { _ in
            deliveries += 1
        }) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertEqual(deliveries, 1)
        XCTAssertEqual(try scan(root, "Leafglide", 2).flatMap(\.groups).count, 17)
    }
}
