import Foundation
import XCTest

@testable import ReaderCore

final class TableMemoryTests: XCTestCase {
    func check(_ source: Source, requirePlain: Bool = false) throws {
        let compact = try MarkdownAdapter.parse(source)
        let full = try MarkdownAdapter.parse(source, compact: false)
        if requirePlain {
            var p = try Protection(source)
            p.compactBlocks(source)
            XCTAssertFalse(p.plainRows.isEmpty)
        }
        // Never include input, path, or content in assertion messages.
        XCTAssertTrue(compact.body.isEqual(to: full.body as String))
        XCTAssertTrue(compact.copy() == full.copy())
        XCTAssertEqual(compact.blocks.count, full.blocks.count)
        XCTAssertEqual(compact.headings.count, full.headings.count)
        XCTAssertTrue(compact.targets == full.targets)
        var cells = 0
        for (a, b) in zip(compact.blocks, full.blocks) {
            guard a.range == b.range, a.source == b.source, a.fingerprint == b.fingerprint,
                a.mappings.count == b.mappings.count, a.spans.count == b.spans.count
            else {
                XCTFail("Block mismatch at \(a.source.lowerBound)")
                return
            }
            for (x, y) in zip(a.mappings, b.mappings) {
                if x.bytes != y.bytes || x.logical != y.logical || x.needsReplay != y.needsReplay {
                    XCTFail("Mapping \(x.bytes) vs \(y.bytes) at \(x.logical) vs \(y.logical)")
                    return
                }
            }
            for (x, y) in zip(a.spans, b.spans) {
                XCTAssertTrue(x.range == y.range && String(describing: x.style) == String(describing: y.style))
            }
            if case .table(let x) = a.kind {
                guard case .table(let y) = b.kind else { return XCTFail("Missing table") }
                XCTAssertTrue(
                    x.rows == y.rows && x.widths == y.widths && x.align == y.align && x.markdown == y.markdown)
                cells += x.rows.reduce(0) { $0 + $1.count }
            }
        }
        print("PARITY \(source.size) \(compact.blocks.count) \(cells)")
    }
    func testPlainTablesAndMixedContent() throws {
        let table =
            "| A | B | C |\n| --- | :---: | ---: |\n"
            + String(repeating: "| 内容😊 |  1234  | www.example.com |\n|  |é|   |\n", count: 5400)
        let all =
            "# Before\n\n" + table
            + "\n# After\n\n| H | J |\n|---|---|\n| *rich* | [a][b] |\n\n[b]: https://example.org"
        for text in [all, all.replacingOccurrences(of: "\n", with: "\r\n"), table] {
            try check(Source(Data(text.utf8), url: URL(fileURLWithPath: "/test.md")), requirePlain: true)
        }
    }
    func testTableInCodeIsLeftIntactAndAmbiguousHTMLFallsBack() throws {
        let table = "\n| a | b |\n|---|---|\n" + String(repeating: "| abc | 中文 |\n", count: 18000)
        let code = "~~~text\n" + table + "\n~~~\n\n# After"
        let url = URL(fileURLWithPath: "/test.md")
        let source = try Source(Data(code.utf8), url: url)
        var p = try Protection(source)
        p.compactBlocks(source)
        XCTAssertTrue(p.plainRows.isEmpty)
        try check(source)
        let ambiguous = "<pre> example\n" + table + "\n</pre>\n\n# After"
        try check(Source(Data(ambiguous.utf8), url: url), requirePlain: true)
    }
    func testDenseTablesAndOptionalLocalComparison() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        try check(FileReader.read(root.appendingPathComponent("Fixtures/generated/C06.md")))
        guard let path = ProcessInfo.processInfo.environment["LEAF_COMPARE_TABLES"] else { return }
        let urls = try FileManager.default.contentsOfDirectory(
            at: URL(fileURLWithPath: path), includingPropertiesForKeys: nil)
        for url in urls where url.pathExtension.lowercased() == "md" {
            let info = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
            guard info.isRegularFile == true, info.isSymbolicLink != true, let size = info.fileSize,
                size >= 1 << 20, size <= 32 << 20
            else { continue }
            try autoreleasepool { try check(FileReader.read(url)) }
        }
    }
}

extension TableMemoryTests {
    func testProtectedTextAndInterleavedRows() throws {
        let header = "| 版本 | 标题 | 内容 | 数量 |\n|---|:---:|---|---:|\n"
        let run = String(repeating: "| 12 | 中文标题 | 说明文字和数据记录 | 1000 |\n", count: 1800)
        let rich = "| x | $x+y$ | [A](guide.md) | **重点** |\n"
        let table = header + run + rich + run + rich + run
        let details = "---\ntitle: Test\n---\n\n# 记录\n\n$x+y$ 与脚注[^1]\n\n"
        for text in [details + table + "\n[^1]: 说明\n", table + "\n\n" + table + "\n\n尾部 $x$"] {
            for value in [text, text.replacingOccurrences(of: "\n", with: "\r\n")] {
                let source = try Source(Data(value.utf8), url: URL(fileURLWithPath: "/mixed.md"))
                try check(source, requirePlain: true)
            }
        }
    }
    func testBorderlessRowsAndRangeBudget() throws {
        let header = "name|value|cost\n---|---|---\n"
        let run = String(repeating: "0-0|中文🦊|9999\n", count: 10000)
        let all = header + run + "test|**链接**|123\n" + run
        for text in [all, all.replacingOccurrences(of: "\n", with: "\r\n")] {
            let source = try Source(Data(text.utf8), url: URL(fileURLWithPath: "/bare.md"))
            try check(source, requirePlain: true)
            let doc = try MarkdownAdapter.parse(source)
            guard case .table(let grid) = doc.blocks.first?.kind else { return XCTFail() }
            XCTAssertEqual(grid.rows.count, 20002)
            XCTAssertLessThan(grid.rows.byteCost, grid.rows.count * 40)
            XCTAssertEqual(MemoryLayout<Mapping>.stride, 16)
            XCTAssertEqual(doc.body.substring(with: grid.rows[10000][1]), "中文🦊")
            for i in [0, 1, 10000, 10001, 20001] {
                let r = grid.rows[i]
                XCTAssertEqual(grid.rows.bounds(of: i), NSUnionRange(r[0], r[2]))
            }
        }
    }
}

extension TableMemoryTests {
    func testPlainRunFlushesBeforeLinksAndWideUnicodeCells() throws {
        let header = "| 名 | 值 | 备注 |\n|---|---|---|\n"
        let rows = String(repeating: "| e\u{301} 🦊 | 中文 |   |\n", count: 3900)
        let long = String(repeating: "🚀", count: 17000)
        let contact = "| www.example.com | a@example.com | https://example.org/x |\n"
        let raw = header + rows + contact + "| " + long + " | 2 | 3 |\n" + rows + contact + rows
        for text in [raw, raw.replacingOccurrences(of: "\n", with: "\r\n")] {
            let input = try Source(Data(text.utf8), url: URL(fileURLWithPath: "/buffer.md"))
            try check(input, requirePlain: true)
            let doc = try MarkdownAdapter.parse(input)
            XCTAssertEqual(
                doc.blocks[0].spans.filter {
                    if case .link = $0.style { return true }
                    return false
                }.count, 6)
        }
    }
}

extension TableMemoryTests {
    private func shortGrid(_ text: String, expected: Int, retained: Int) throws {
        let src = try Source(Data(text.utf8), url: URL(fileURLWithPath: "/short.md"))
        var p = try Protection(src)
        p.compactBlocks(src)
        XCTAssertEqual(p.plainRows.count, expected)
        XCTAssertTrue(p.plainRows.values.allSatisfy { $0.retained == retained })
        var passes = 0
        let doc = try MarkdownAdapter.parse(src, compact: true, beforeMarkdown: { passes += 1 })
        XCTAssertEqual(passes, 1)
        XCTAssertEqual(doc.blocks.filter { if case .table = $0.kind { return true }; return false }.count, expected)
        try check(src, requirePlain: true)
    }

    func testSingleRowTablesRestoreCellsSourceEndAndLinks() throws {
        let table = "| **表头** | 说明 | 网址 |\n| :--- | ---: | :---: |\n| e\u{301}🍐 |  | https://example.com |\n"
        let repeated = String(repeating: table + "\n", count: 3200)
        for eol in ["\n", "\r\n"] {
            let text = "# Start\n\n" + repeated + "## End\n\n" + table
            try shortGrid(text.replacingOccurrences(of: "\n", with: eol), expected: 3201, retained: 0)
        }
    }

    func testShortRunsBetweenStyledRowsAndAfterFinalFormula() throws {
        let table = "name|value\n---|---\nfirst|一\nx|**bold**\ny|二\nz|$x+1$\nlast|🚀\n\n"
        let text = "---\ntitle: 记录\n---\n\n" + String(repeating: table, count: 4100) + "# End\n"
        try shortGrid(text, expected: 4100, retained: 2)
    }

    func testRepeatedReferencesKeepTheSameExpansionLimitAfterTableReduction() throws {
        let table = "| A | B |\n|---|---|\n" + String(repeating: "| value | 记录 |\n", count: 16000)
        let refs = String(repeating: "[reference][r] ", count: 350)
        let url = "https://example.org/" + String(repeating: "x", count: 900)
        let text = "# Title\n\n" + table + "\n" + refs + "\n\n[r]: " + url + "\n"
        try shortGrid(text, expected: 1, retained: 0)
    }
}

extension TableMemoryTests {
    func testUnterminatedLastLineAndMixedSourcePositions() throws {
        let tail = "| a | b |\n|---|---|\n| one | 二 |\n| final | e\u{301} |"
        let raw = tail + "\n\n" + String(repeating: "| A | B |\n|---|---|\n| ab | cd |\n\n", count: 8900)
            + "![图][a]\n\n[a]: example.png\n\n" + tail
        for eol in ["\n", "\r\n"] {
            let data = Data(raw.replacingOccurrences(of: "\n", with: eol).utf8)
            let src = try Source(data, url: URL(fileURLWithPath: "/last.md"))
            let doc = try MarkdownAdapter.parse(src)
            let last = try XCTUnwrap(doc.blocks.last)
            XCTAssertEqual(last.source.upperBound, data.count)
            guard case .table(let grid) = last.kind else { return XCTFail("Missing table") }
            XCTAssertEqual(grid.rows.count, 3)
            XCTAssertEqual(grid.markdown, tail.replacingOccurrences(of: "\n", with: eol))
            try check(src, requirePlain: true)
        }
    }
}
