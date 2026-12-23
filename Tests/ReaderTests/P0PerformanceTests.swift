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
        XCTAssertTrue(try packet(original) == packet(candidate))
        XCTAssertTrue(original.copy().utf8.elementsEqual(candidate.copy().utf8))
    }

    private let paragraphs = String(repeating: "**中文** 👩🏽‍💻 e\u{301} &amp; [*read*](guide.md?a=1&amp;b=2)\r\n\r\n", count: 4600)

    func testDirectMappingAndCancellation() throws {
        let source = try input(paragraphs)
        let plan = try Protection(source)
        let parts = try XCTUnwrap(plan.sections())
        XCTAssertGreaterThan(parts.count, 1)
        let direct = try Builder.directParagraphs(parts, plan: plan, source: source, preserveBreaks: false, cancelled: { false })
        XCTAssertEqual(direct?.blocks.count, 4600)
        for preserve in [true, false] { try assertEquivalent(source, preserve: preserve) }
        var checks = 0
        XCTAssertThrowsError(try Builder.directParagraphs(parts, plan: plan, source: source, preserveBreaks: false) {
            checks += 1
            return checks > 1000
        }) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertThrowsError(try MarkdownAdapter.parse(source, preserveBreaks: false, compact: true,
                                                      blockLimit: 20, directParagraphs: true)) {
            guard case Failure.complexity = $0 else { return XCTFail("Lost block limit") }
        }
    }

    func testUnsupportedTailDiscardsPartialOutput() throws {
        for tail in ["end `code`", "~~removed~~", "- [x] done", "a | b\n:-| -:\nx | y", "<b>html</b>"] {
            let source = try input(paragraphs + tail)
            let plan = try Protection(source)
            if let parts = try plan.sections() {
                XCTAssertNil(try Builder.directParagraphs(parts, plan: plan, source: source,
                                                          preserveBreaks: false, cancelled: { false }))
            }
            try assertEquivalent(source)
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
