import AppKit
import ReaderCore
import XCTest
@testable import ReaderRendering

final class ListLayoutTests: XCTestCase {
    private func parse(_ text: String) throws -> Snapshot {
        try MarkdownAdapter.parse(Source(Data(text.utf8), url: URL(fileURLWithPath: "/lists.md")))
    }

    @MainActor func testMarkerAndWrapGeometry() throws {
        let reader = ReadingView(frame: NSRect(x: 0, y: 0, width: 700, height: 650))
        let text = String(repeating: "word ", count: 29)
        for size: CGFloat in [12, 16, 24] {
            var style = ReadingStyle()
            style.size = size
            style.width = 520
            if size == 24 { style.font = "Times New Roman" }
            for (i, prefix) in ["1. ", "12345. ", "123456789. ", "- ", "- [ ] ", "- [x] "].enumerated() {
                let indent = String(repeating: " ", count: prefix.first == "-" ? 2 : prefix.count)
                let doc = try parse(prefix + text + " \n" + indent + "next line")
                reader.show(doc, source: false, style: style, anchor: nil)
                let block = doc.blocks[0]
                let run = try XCTUnwrap(reader.tiles[0]?.texts.first)
                let a = doc.body.range(of: "word").location
                let b = doc.body.range(of: "next line").location
                XCTAssertEqual(doc.blocks.count, 1)
                XCTAssertEqual(run.range, block.range)
                XCTAssertTrue(reader.usesTextKit2)
                let first = run.rect(at: a)
                let wrapped = try XCTUnwrap(stride(from: a + 5, to: b, by: 5).lazy.map { run.rect(at: $0) }
                    .first { $0.midY > first.maxY })
                let hard = run.rect(at: b)
                XCTAssertGreaterThan(hard.midY, wrapped.midY)
                print("LIST_GEOMETRY", Int(size), i, first.minX, wrapped.minX, hard.minX)
                XCTAssertEqual(wrapped.minX, first.minX, accuracy: 1)
                XCTAssertEqual(hard.minX, first.minX, accuracy: 1)
            }
        }
    }

    @MainActor func testDeepListReadableWidth() throws {
        let reader = ReadingView(frame: NSRect(x: 0, y: 0, width: 740, height: 900))
        let text = (0..<20).map { String(repeating: "  ", count: $0) + "- item\($0)" }.joined(separator: "\n")
        let doc = try parse(text)
        XCTAssertEqual(doc.blocks.count, 20)
        for width: CGFloat in [240, 360, 620] {
            var style = ReadingStyle()
            style.width = width
            reader.show(doc, source: false, style: style, anchor: nil)
            let runs = try (0..<20).map { try XCTUnwrap(reader.tiles[$0]?.texts.first) }
            let widths = runs.map { $0.frame.width }
            print("LIST_DEPTH", Int(width), widths.first!, widths[2], widths.last!)
            XCTAssertGreaterThanOrEqual(widths.last!, width * 0.60)
            XCTAssertTrue(zip(widths, widths.dropFirst()).allSatisfy { $0 > $1 })
            reader.selectAll(true)
            XCTAssertEqual(reader.selectedText, doc.copy())
        }
    }
}

extension ListLayoutTests {
    @MainActor func testLooseListAndLongItemKeepIndentAcrossTiles() throws {
        let reader = ReadingView(frame: NSRect(x: 0, y: 0, width: 750, height: 700))
        let long = String(repeating: "word ", count: 6500)
        let doc = try parse("12345. parent\n       - child\n\n       second paragraph\n\n12346. " + long + "END")
        XCTAssertEqual(doc.blocks.count, 4)
        var style = ReadingStyle()
        for size: CGFloat in [14, 24, 16] {
            style.size = size
            reader.show(doc, source: false, style: style, anchor: nil)
            reader.jump(to: 0, flash: false)
            let top = try XCTUnwrap(reader.tiles[0]?.texts.first)
            let next = try XCTUnwrap(reader.tiles[2]?.texts.first)
            let parentX = top.rect(at: doc.body.range(of: "parent").location).minX
            XCTAssertEqual(next.rect(at: next.range.location).minX, parentX, accuracy: 1)
            let label = try XCTUnwrap(reader.tiles[3]?.texts.first)
            let start = label.range.location
            let startX = label.rect(at: doc.body.range(of: "word").location).minX
            let target = doc.body.range(of: "END")
            reader.search([target], index: 0, jump: true)
            let last = try XCTUnwrap(reader.tiles[reader.model.index(target.location)]?.texts.first)
            XCTAssertGreaterThan(last.range.location, start)
            XCTAssertEqual(last.rect(at: last.range.location).minX, startX, accuracy: 1)
            XCTAssertTrue(reader.viewport.intersects(last.convert(last.rect(at: target.location), to: reader.page)))
            reader.selectAll(true)
            XCTAssertEqual(reader.selectedText, doc.copy())
            reader.search([], index: 0, jump: false)
        }
    }
}
