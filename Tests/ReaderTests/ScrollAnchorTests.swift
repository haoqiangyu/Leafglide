import AppKit
import ReaderCore
import XCTest

@testable import ReaderRendering

extension RenderingTests {
    // Exercise ordinary wheel-style positions. Explicit jumps and search hits
    // have a different capture path that remembers a navigation destination.
    @MainActor private func checkScroll(
        _ header: String, _ edit: String, _ unit: String,
        _ end: String, raw: Bool = false, file: StaticString = #filePath, line: UInt = #line
    ) throws {
        let old = try parse(header + String(repeating: unit, count: 4000) + end)
        let new = try parse(header + edit + String(repeating: unit, count: 4000) + end)
        let view = reader()
        defer { view.closeDocument() }
        let style = ReadingStyle()
        var largest: CGFloat = 0
        for (before, after) in [(old, new), (new, old)] {
            view.show(before, source: raw, style: style, anchor: nil)
            for percent in [21, 49, 78] {
                view.move(view.model.full * CGFloat(percent) / 100)
                view.scrolled()
                view.move(view.viewport.minY + 173)
                view.scrolled()
                let saved = try XCTUnwrap(view.visibleAnchor)
                XCTAssertNil(saved.navigation, file: file, line: line)
                let expected = before.restore(saved) + after.body.length - before.body.length
                XCTAssertEqual(after.restore(saved), expected, file: file, line: line)
                // Source includes hidden markup and separators. A round trip
                // through rendered text can lose a whole line inside a fence.
                // This fixture edits only the prefix, so derive the expected
                // UTF-16 position directly from the known file length change.
                var position = expected
                if raw {
                    let source = try XCTUnwrap(view.coordinates)
                    let original = source.restore(saved)
                    let delta = after.source.text.utf16.count - before.source.text.utf16.count
                    position = original + delta
                    XCTAssertEqual(abs(delta), edit.utf16.count, file: file, line: line)
                    XCTAssertEqual(
                        before.position(sourceOffset: original), before.restore(saved), file: file, line: line)
                }
                view.show(after, source: raw, style: style, anchor: saved)
                XCTAssertEqual(view.coordinates?.restore(saved), position, file: file, line: line)
                let i = view.model.index(position)
                let tile = try XCTUnwrap(view.tiles[i], file: file, line: line)
                let error = abs(tile.frame.minY + tile.offset(position) - view.viewport.minY - saved.y)
                largest = max(largest, error)
                XCTAssertLessThanOrEqual(error, 24, file: file, line: line)
                XCTAssertTrue(view.usesTextKit2)
                view.show(before, source: raw, style: style, anchor: nil)
            }
        }
        print("SCROLL_ANCHOR", raw, old.body.length, largest)
    }
    @MainActor func testNonNavigationRepeatedParagraphsAndHeadings() throws {
        let added = String(repeating: "插入\n\n", count: 500)
        try checkScroll("# 写入记录\n\n", added, "处理完毕\n\n", "结尾")
        try checkScroll("# 写入记录\n\n", added, "处理完毕\n\n", "结尾", raw: true)
        try checkScroll(
            "# 状态\n\n", String(repeating: "## 相同\n\n新增\n\n", count: 250),
            "## 相同\n\n准备完毕\n\n", "结尾")
    }

    @MainActor func testNonNavigationRepeatedCodeAndTable() throws {
        let added = String(repeating: "prefix\n", count: 1000)
        try checkScroll("# 日志\n\n```txt\n", added, "entry 0\n", "```\n\nEnd")
        try checkScroll("# 日志\n\n```txt\n", added, "entry 0\n", "```\n\nEnd", raw: true)
        try checkScroll(
            "| name | status |\n| --- | --- |\n", String(repeating: "| 前置 | new |\n", count: 1000),
            "| test | done |\n", "\n结尾")
    }
}
