import AppKit
import XCTest

@testable import ReaderCore
@testable import ReaderRendering

extension DocumentTests {
    func testLineEndingCoordinatesPreserveRawBytes() throws {
        let parts = ["汉🧭\r", "e\u{301}\r\n", "\r", "\r\n", "😀\n", "end\r", ""]
        let text = parts.joined()
        let raw = Data(("\u{feff}" + text).utf8)
        let s = try Source(raw, url: path)
        var b = 0, u = 0
        XCTAssertEqual(s.lineOffsets.count, parts.count)
        for (i, part) in parts.enumerated() {
            XCTAssertEqual(s.lineBytes[i], b)
            XCTAssertEqual(s.lineOffsets[i], u)
            XCTAssertEqual(s.utf16(b), u)
            XCTAssertEqual(s.previewLine(i), part.trimmingCharacters(in: .newlines))
            XCTAssertEqual(s.copyUTF8(NSRange(location: u, length: part.utf16.count)), Data(part.utf8))
            b += part.utf8.count
            u += part.utf16.count
        }
    }

    func testLineEndingLimitIncludesStandaloneCR() throws {
        let raw = Data(String(repeating: "x\r", count: Source.lineLimit - 1).utf8)
        XCTAssertEqual(try Source(raw, url: path).lineBytes.count, Source.lineLimit)
        XCTAssertThrowsError(try Source(raw + Data([13]), url: path)) { error in
            guard case Failure.complexity = error else { return XCTFail() }
        }
    }

    func testLineEndingProtectedTextAndSourceRanges() throws {
        let lines = ["---", "title: Foo", "---", "", "# Intro", "", "    $skip$", "", "汉 $x$ needle",
                     "", "~~~", "code needle", "~~~", "", "# needle", ""]
        for endings in [["\r"], ["\n"], ["\r\n"], ["\r", "\r\n", "\n"]] {
            let raw = lines.enumerated().map { $0.element + ($0.offset == lines.count - 1 ? "" : endings[$0.offset % endings.count]) }.joined()
            let d = try parse(raw)
            XCTAssertNotNil(d.metadata)
            XCTAssertEqual(d.headings.count, 2)
            XCTAssertEqual(d.objects.count, 1)
            XCTAssertEqual(d.source.lineBytes.count, lines.count)
            let hits = Search.matches(in: d.body, query: "needle")
            XCTAssertEqual(hits.count, 3)
            for (a, b) in zip(hits, Search.matches(in: raw as NSString, query: "needle")) {
                XCTAssertEqual(d.sourcePosition(a.location), b.location)
                XCTAssertEqual(d.position(sourceOffset: b.location), a.location)
            }
        }
    }

    func testLineEndingUnclosedFenceAtEOF() throws {
        for br in ["\r\n", "\r", "\n"] {
            let raw = "~~~" + br + String(repeating: "🧭" + br, count: 20000) + "target"
            let doc = try parse(raw)
            let packet = try SnapshotPacket()
            try packet.encode(doc)
            let restored = try packet.decode(doc.source)
            XCTAssertLessThan(try XCTUnwrap(restored.blocks.first).mappings.count, 600)
            let hit = try XCTUnwrap(Search.matches(in: restored.body, query: "target").first)
            for i in 0...6 {
                let original = raw.utf16.count - 6 + i
                XCTAssertEqual(restored.sourcePosition(hit.location + i), original)
                XCTAssertEqual(restored.position(sourceOffset: original), hit.location + i)
            }
        }
    }

    func testLineEndingCodePacketWithEscapesAndEmoji() throws {
        let prefix = "# Heading\r\n\r\n~~~\r"
        let code = String(repeating: "A", count: 306) + "\r\n" +
            String(repeating: "\\* &amp; 甲🧭\r\nβ\r🦊\n", count: 160)
        let doc = try parse(prefix + code + "~~~\r")
        let packet = try SnapshotPacket()
        try packet.encode(doc)
        for d in [doc, try packet.decode(doc.source)] {
            let block = try XCTUnwrap(d.blocks.last)
            XCTAssertLessThan(block.mappings.count, 30)
            var raw = prefix.utf16.count
            var visible = block.range.location
            var cr = false
            for c in code.utf16 {
                if cr && c == 10 {
                    XCTAssertEqual(d.position(sourceOffset: raw), visible - 1)
                } else {
                    XCTAssertEqual(d.sourcePosition(visible), raw)
                    XCTAssertEqual(d.position(sourceOffset: raw), visible)
                    visible += 1
                }
                raw += 1
                cr = c == 13
            }
        }
    }
}

extension TableMemoryTests {
    func testLineEndingCompactTableJoinedBreaks() throws {
        let table = "| A | B |\r| --- | --- |\r" + String(repeating: "| 汉字🦊 | some words |\n", count: 12000)
        let source = try Source(Data((table + "\n# next\r").utf8), url: URL(fileURLWithPath: "/tmp/table.md"))
        try check(source, requirePlain: true)
        let d = try MarkdownAdapter.parse(source)
        guard case .table(let grid) = d.blocks.first?.kind else { return XCTFail() }
        XCTAssertTrue(grid.markdown.utf8.elementsEqual(table.dropLast().utf8))
        XCTAssertEqual(d.headings.first?.title, "next")
    }
}

extension RenderingTests {
    @MainActor func testLineEndingVirtualSourceKeepsSelectionAndAccessibleRanges() throws {
        let text = "alpha\r汉字\r\n🧭\nomega\r"
        let doc = try parse(text)
        let view = reader()
        defer { view.closeDocument() }
        view.show(doc, source: true, style: ReadingStyle(), anchor: nil)
        XCTAssertEqual(view.model.pieces.count, 5)
        for (i, s) in ["alpha", "汉字", "🧭", "omega"].enumerated() {
            let run = try XCTUnwrap(view.tiles[i]?.texts.first)
            XCTAssertEqual(run.string, s)
            XCTAssertEqual(view.page.documentElement.accessibilityRange(forLine: i), view.model.pieces[i].range)
        }
        view.base = text.utf16.count
        view.focus = 0
        view.changedSelection()
        XCTAssertEqual(view.selectedText, text)
    }
}
