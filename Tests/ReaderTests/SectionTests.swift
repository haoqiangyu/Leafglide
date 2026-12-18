import Foundation
import XCTest

@testable import ReaderCore

final class SectionTests: XCTestCase {
    private func input(_ text: String) throws -> Source {
        try Source(Data(text.utf8), url: URL(fileURLWithPath: "/sections.md"))
    }

    private func plan(_ source: Source) throws -> Protection {
        var value = try Protection(source)
        try value.compactLiterals(cancelled: { false })
        value.compactBlocks(source)
        return value
    }

    private func chapter() -> String {
        let entry = "**重点** 👩🏽‍💻 e\u{301} [链接](read.md) 中文 " + String(repeating: "z", count: 135)
        return "## 重复\n\n" + String(repeating: entry + "\n继续阅读\n\n", count: 120)
    }

    // Compare every serialized field, excluding dictionary order. Share
    // the same dictionary storage only after checking keys and positions.
    private func packet(_ doc: Snapshot, targets: [String: Int]) throws -> Data {
        XCTAssertTrue(doc.targets == targets)
        let raw = try SnapshotPacket()
        try raw.encode(Snapshot(source: doc.source, body: doc.body, blocks: doc.blocks, headings: doc.headings,
                                metadata: doc.metadata, targets: targets, objects: doc.objects,
                                imageFallbacks: doc.imageFallbacks, indexAnchors: false))
        var data = Data()
        raw.send { data.append(contentsOf: $0) }
        return data
    }

    private func compare(_ source: Source, preserve: Bool = false, continuous: Bool = false) throws {
        XCTAssertGreaterThanOrEqual(source.size, 256 << 10)
        let p = try plan(source)
        let parts = try XCTUnwrap(continuous ? p.continuousBlocks() : p.sections())
        XCTAssertGreaterThan(parts.count, 2)
        var attempts = 0
        let doc = try MarkdownAdapter.parse(
            source, preserveBreaks: preserve, compact: true, beforeMarkdown: { attempts += 1 })
        XCTAssertEqual(attempts, 1)
        let baseline = try MarkdownAdapter.parse(source, preserveBreaks: preserve, compact: false)
        XCTAssertTrue(try packet(doc, targets: baseline.targets) == packet(baseline, targets: baseline.targets))
        XCTAssertTrue(doc.copy().utf8.elementsEqual(baseline.copy().utf8))
        for part in parts {
            let byte = p.originalOffset(p.starts[part.lines.lowerBound])
            let offset = source.utf16(byte)
            for at in max(0, offset - 2)...(offset + 2) {
                let logical = baseline.position(sourceOffset: at)
                XCTAssertEqual(doc.position(sourceOffset: at), logical)
                XCTAssertEqual(doc.sourcePosition(logical), baseline.sourcePosition(logical))
            }
        }
        for position in stride(from: 0, to: doc.body.length, by: 4051) {
            XCTAssertEqual(doc.sourcePosition(position), baseline.sourcePosition(position))
        }
    }

    func testSectionBreaksAndGlobalHeadingIDs() throws {
        let block = chapter() + "- [ ] Task\n- [x] Closed\n\n> quote\n\n    indented\n\n"
        let raw = "\u{FEFF}---\ntitle: 记录\n---\n\n" + String(repeating: block, count: 46) + "# 重复"
        for end in ["\n", "\r\n", "\r"] {
            try autoreleasepool {
                try compare(input(raw.replacingOccurrences(of: "\n", with: end)), preserve: end == "\r\n")
            }
        }
    }

    func testSectionRestoredParagraphsTablesAndLiterals() throws {
        let header = "| A | B |\n|---|---|\n"
        let rows = String(repeating: "| 值 | e\u{301} |\n", count: 150)
        let prose = String(repeating: "恢复段落 e\u{301} 🪴\n\n", count: 25)
        let rich = "| **首列** | $x$ |\n\n" + prose + "![](image.png) $a+b$\n\n"
        let group = chapter() + header + rows + rich
        let escaped = String(repeating: #"a\*b&amp;"#, count: 4200)
        let raw = String(repeating: group, count: 21) + escaped + "\n\n" + String(repeating: group, count: 21)
        let source = try input(raw)
        let p = try plan(source)
        let sections = try XCTUnwrap(p.sections()).map(p.slice)
        XCTAssertEqual(p.decodedLines.count, 1)
        XCTAssertEqual(p.plainRows.count, 42)
        XCTAssertEqual(p.paragraphs.count, 42)
        XCTAssertEqual(sections.reduce(0) { $0 + $1.restoredCount }, p.restoredCount)
        XCTAssertEqual(sections.reduce(0) { $0 + $1.starts.count }, p.starts.count)
        XCTAssertTrue(sections.map(\.text).joined().utf8.elementsEqual(p.text.utf8))
        try compare(source)
    }

    func testSectionCrossChapterSyntaxStaysTogether() throws {
        let center = String(repeating: chapter(), count: 14)
        for (lead, tail) in [
            ("[see][ref]\n\n", "[ref]:\n  guide.md"),
            ("text[^n]\n\n", "[^n]: note"),
            ("<pre>\n\n", "</pre>"),
            ("~~~\n", "~~~"),
            ("> ```swift\n", "> ```"),
            ("", "~~~unfinished"),
        ] {
            XCTAssertNil(try plan(input(lead + center + tail)).sections())
        }
        let raw = String(repeating: "######ok\n\n####### heading\n\n  # indented\n\n", count: 8500)
        XCTAssertNil(try plan(input(raw)).sections())
    }

    func testSectionSharedLimitsAndCancellation() throws {
        let source = try input(String(repeating: chapter(), count: 46))
        let expected = try MarkdownAdapter.parse(source, compact: false).blocks.count
        XCTAssertEqual(try MarkdownAdapter.parse(source, compact: true, blockLimit: expected).blocks.count, expected)
        XCTAssertThrowsError(try MarkdownAdapter.parse(source, compact: true, blockLimit: expected - 1)) {
            XCTAssertEqual($0 as? Failure, .complexity)
        }
        var calls = 0
        XCTAssertThrowsError(try MarkdownAdapter.parse(source, compact: true, cancelled: {
            calls += 1
            return calls == 1800
        })) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertEqual(calls, 1800)
    }

    func testSectionOversizedChapterAndMixedBreaks() throws {
        let left = String(repeating: chapter(), count: 19).replacingOccurrences(of: "\n", with: "\r\n")
        let middle = "# 独立\n\n" + String(repeating: "🦊", count: 94000) + "\r\r"
        let right = String(repeating: chapter(), count: 18)
        try compare(input(left + middle + right))
    }
}

extension SectionTests {
    func testFencedSectionKeepsFalseHeadingsAndShortClosers() throws {
        let book = String(repeating: chapter(), count: 17)
        let examples = String(repeating: "\n# Hidden\n\n[ref]: bad.md\n<pre>\n```\n~~~\n", count: 8000)
        let sample = "````markdown\n" + examples + "    ````\n````extra\n\n# Still hidden\n\n   ````` \t\n\n"
        let raw = book + sample + book + "~~~info\nx\n~~~"
        for eol in ["\n", "\r\n", "\r"] {
            try autoreleasepool {
                let source = try input(raw.replacingOccurrences(of: "\n", with: eol))
                let parts = try XCTUnwrap(plan(source).sections())
                XCTAssertEqual(parts.reduce(0) { $0 + $1.fences.count }, 2)
                XCTAssertTrue(parts.contains { $0.bytes.count > 300000 })
                try compare(source, preserve: eol == "\r")
                let doc = try MarkdownAdapter.parse(source)
                XCTAssertEqual(doc.headings.count, 34)
                XCTAssertEqual(Search.matches(in: doc.body, query: "# Hidden").count, 8000)
                XCTAssertTrue(doc.copy().contains("    ````\n````extra\n\n# Still hidden\n"))
            }
        }
    }

    func testFencedSectionWithTablesProseAndDiagrams() throws {
        let table = "| A | B |\n| --- | --- |\n" + String(repeating: "| record | 位置 |\n", count: 36)
        let prose = String(repeating: "段落 mixed 🪴\n\n", count: 16)
        let chart = "```mermaid\ngraph TD\n A --> B\n```\n\n"
        let code = "~~~swift `example`\nlet x = a < b\n\tlet y = 2\n~~~~\t\n\n"
        let text = chart + String(repeating: chapter() + table + "\n" + prose + code + chart, count: 46)
        let source = try input(text)
        let p = try plan(source)
        XCTAssertEqual(p.plainRows.count, 46)
        XCTAssertEqual(p.paragraphs.count, 46)
        let parts = try XCTUnwrap(p.sections())
        XCTAssertEqual(parts.reduce(0) { $0 + $1.fences.count }, 93)
        try compare(source)
        let doc = try MarkdownAdapter.parse(source)
        XCTAssertEqual(doc.objects.count, 47)
        XCTAssertEqual(doc.headings.count, 46)
    }

    func testFencedSectionRejectsAmbiguousOpenersAndGlobalDefinitions() throws {
        let book = String(repeating: chapter(), count: 16)
        let long = String(repeating: "~", count: 256)
        for snippet in [
            "> ```\n> x\n> ```", "- ~~~\n  a\n  ~~~", "  ```swift\nx\n  ```",
            "```bad`tag\nx\n```", "~~~\n# unfinished", "````\nx\n```", "```\nx\n    ```",
            "lead\n~~~\ncode\n~~~", long + "\n\n" + long, "  [link]: other.md", "<pre>\nx\n</pre>",
        ] {
            let source = try input(book + snippet + "\n\n" + book)
            XCTAssertNil(try plan(source).sections())
        }
        let full = try input("[link]\n\n" + book + "~~~\n# hidden\n~~~\n\n" + book + "[link]: guide.md")
        try compare(full)
        let doc = try MarkdownAdapter.parse(full)
        XCTAssertEqual(doc.headings.count, 32)
        XCTAssertTrue(doc.blocks[0].spans.contains {
            if case .link("guide.md") = $0.style { return true }
            return false
        })
    }

    func testFencedSectionMixedDelimitersAndIndentation() throws {
        var raw = ""
        for index in 0..<48 {
            let symbol = index.isMultiple(of: 2) ? "`" : "~"
            let length = index == 47 ? 255 : 3 + index % 11
            let marks = String(repeating: symbol, count: length)
            let close = String(repeating: " ", count: index % 4) + marks + (index % 3 == 0 ? symbol : "")
            let example = marks + "text\n\n# Hidden\n\n" + String(marks.dropLast()) + "\n" + close + "\t \n\n"
            let block = chapter() + "    indented\n\n" + example
            raw += block.replacingOccurrences(of: "\n", with: ["\n", "\r\n", "\r"][index % 3])
        }
        let source = try input(raw)
        let parts = try XCTUnwrap(plan(source).sections())
        XCTAssertEqual(parts.reduce(0) { $0 + $1.fences.count }, 48)
        try compare(source)
    }

    func testFencedSectionScanCancellation() throws {
        let p = try plan(input("~~~\n" + String(repeating: "\n# hidden\n", count: 120000) + "~~~\n"))
        var calls = 0
        XCTAssertThrowsError(try p.sections {
            calls += 1
            return calls == 3
        }) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertEqual(calls, 3)
    }
}

extension SectionTests {
    func testProseBatchThirtyThousandLinksBelowOneMiB() throws {
        let line = "**Note** with [a link](guide.md)\n\n"
        let source = try input(String(repeating: line, count: 30000) + "GLIDE-END")
        XCTAssertLessThan(source.size, 1 << 20)
        XCTAssertTrue(source.prefersWorker)
        let sections = try XCTUnwrap(plan(source).sections())
        XCTAssertGreaterThan(sections.count, 10)
        XCTAssertLessThan(try XCTUnwrap(sections.map { $0.lines.count }.max()), 8192)
        try compare(source)
        let doc = try MarkdownAdapter.parse(source)
        XCTAssertEqual(doc.copy(), String(repeating: "Note with a link\n", count: 30000) + "GLIDE-END")
        XCTAssertEqual(doc.blocks.count, 30001)
        XCTAssertTrue(doc.headings.isEmpty)
        for i in [0, 1535, 1536, 3072, 29999] {
            let block = doc.blocks[i]
            XCTAssertEqual(block.source.lowerBound, i * line.utf8.count)
            XCTAssertTrue(block.spans.contains {
                if case .link("guide.md") = $0.style { return doc.body.substring(with: $0.range) == "a link" }
                return false
            })
        }
        XCTAssertThrowsError(try MarkdownAdapter.preview(source, cancelled: { false })) {
            XCTAssertEqual($0 as? Failure, .complexity)
        }
    }

    func testProseBatchVaryingLinksImagesAndMixedNewlines() throws {
        var raw = ""
        for i in 0..<12000 {
            let eol = ["\n", "\r", "\r\n"][i % 3]
            let lead = ["**强调**", "段落", "[item](x.md)", "123abc", "![鸟](img.png)", "__输入__"][i % 6]
            raw += "\(lead) [link\(i)](dir/\(i).md) e\u{301} 👩🏽‍💻\(eol)继续\(eol)\(eol)"
        }
        try compare(input(raw), preserve: true)
    }

    func testProseBatchKeepsLooseListNumberingAndCode() throws {
        let list = String(repeating: "3. item **strong**\n\n", count: 15000)
        let source = try input(list)
        XCTAssertNil(try plan(source).sections())
        let doc = try MarkdownAdapter.parse(source)
        XCTAssertTrue(doc.copy().hasSuffix("15002. item strong"))
        let line = "Begin [item](guide.md) e\u{301} data.\n\n"
        let text = String(repeating: line, count: 5100)
        let code = "~~~\n" + String(repeating: line, count: 5500) + "~~~\n\n"
        let grouped = text + list + text + code + text
        let all = try input(grouped)
        let parts = try XCTUnwrap(plan(all).sections())
        for part in parts.dropFirst() {
            XCTAssertEqual(grouped.utf8[grouped.utf8.index(grouped.utf8.startIndex, offsetBy: part.bytes.lowerBound)], 66)
        }
        try compare(all)
    }

    func testProseBatchPreservesEmbeddedBOMAndReferenceScope() throws {
        let chunk = String(repeating: "[start](guide.md)\n\n", count: 1536)
        let group = chunk + "\u{FEFF}stay **visible**\n\n"
        let source = try input(String(repeating: group, count: 13))
        try compare(source)
        let doc = try MarkdownAdapter.parse(source)
        XCTAssertEqual(doc.copy().unicodeScalars.filter { $0.value == 0xFEFF }.count, 13)
        let cross = try input("[before][id]\n\n" + source.text + "[id]: guide.md\n")
        try compare(cross)
        let full = try MarkdownAdapter.parse(cross)
        XCTAssertTrue(full.blocks[0].spans.contains {
            if case .link("guide.md") = $0.style { return true }
            return false
        })
    }

    func testProseBatchLineIndexRejectsSolidBlocksAndChecksCancellation() throws {
        for eol in ["\r", "\r\n", "\n"] {
            let noGap = String(repeating: "soft *line* with text" + eol, count: 15000)
            let source = try input(noGap)
            XCTAssertFalse(source.lineBytes.mayHaveEmptyLine)
            XCTAssertNil(try plan(source).sections())
            XCTAssertTrue(try input(noGap + eol + "after").lineBytes.mayHaveEmptyLine)
            var entered = false
            XCTAssertThrowsError(
                try MarkdownAdapter.parse(
                    source, compact: true, beforeMarkdown: { entered = true }, cancelled: { entered })
            ) { XCTAssertTrue($0 is CancellationError) }
        }
    }
}

extension SectionTests {
    func testContinuousParagraphPreservesHardAndSoftBreaksAcrossBatches() throws {
        let line = "第一行 *test* 后接中文\r\nsecond **marked** e\u{301} 🦊  \rline _marked_ text\n"
        let raw = "# 标题\r\n\r\n" + String(repeating: line, count: 5500) + "GLIDE-END"
        let source = try input(raw)
        try compare(source, continuous: true)
        try compare(source, preserve: true, continuous: true)
        let result = try MarkdownAdapter.parse(source)
        XCTAssertEqual(result.blocks.count, 2)
        XCTAssertEqual(result.copy(), "标题\n"
            + String(repeating: "第一行 test 后接中文second marked e\u{301} 🦊\nline marked text ", count: 5500)
            + "GLIDE-END")
    }

    func testContinuousParagraphHardBreakAtEveryCut() throws {
        let line = "Record **bold** and _italic_  \r\n"
        let source = try input(String(repeating: line, count: 10000))
        try compare(source, continuous: true)
        let result = try MarkdownAdapter.preview(source, cancelled: { false })
        XCTAssertEqual(result.blocks.count, 1)
        XCTAssertEqual(result.copy(), String(repeating: "Record bold and italic\n", count: 9999) + "Record bold and italic")
    }

    func testContinuousListPreservesFirstNumberAndChangingDigits() throws {
        var raw = "# Top\n\n"
        for i in 0..<15000 {
            raw += "\(i == 0 ? 999999999 : i % 31)) 第 \(i) 项 **重点** [链接](file\(i).md)\r\n"
            if i.isMultiple(of: 3) { raw += "\r\n" }
        }
        let source = try input(raw + "\r\nGLIDE-END")
        try compare(source, continuous: true)
        let doc = try MarkdownAdapter.parse(source)
        XCTAssertEqual(doc.blocks.count, 15002)
        XCTAssertTrue(doc.copy().hasSuffix("1000014998. 第 14999 项 重点 链接\nGLIDE-END"))
        XCTAssertThrowsError(try MarkdownAdapter.preview(source, cancelled: { false })) {
            XCTAssertEqual($0 as? Failure, .complexity)
        }
    }

    func testContinuousTaskListCheckboxAndContentOrigins() throws {
        let row = "- [x] 已完成 $x+y$ **第一步**\r- [ ] 阅读 ![示例](a.png)\r"
        let source = try input(String(repeating: row, count: 5000) + "\rGLIDE-END")
        try compare(source, continuous: true)
        let doc = try MarkdownAdapter.parse(source)
        XCTAssertEqual(doc.objects.count, 5000)
        XCTAssertTrue(doc.copy().hasSuffix("☐ 阅读 示例\nGLIDE-END"))
    }

    func testContinuousBlockRejectsAmbiguousStructuresAndLateDefinitions() throws {
        let prose = String(repeating: "no *break* here\n", count: 9000)
        let list = String(repeating: "3. item **strong**\n\n", count: 8500)
        for example in ["soft *open\nclose**", "soft [a\nb](doc.md", "a `code\nspan``",
                        "line &amp; <a>", "line\n---", "www.test.org", "line\n\nnew paragraph",
                        "\u{FEFF}hidden", "line [note][a]", "first\n1. item"] {
            XCTAssertNil(try plan(input(prose + example + "\n" + prose)).continuousBlocks())
        }
        for example in ["  - underindented", "\t- tab", "3)  new marker", "[id]: where", "3. ~~~",
                        "3. <pre>", "3. [id]: test", "3.  continuation", "3. ", "> lazy"] {
            XCTAssertNil(try plan(input(list + example + "\n" + list)).continuousBlocks())
        }
        let cross = try input("3. [text][id]\n\n" + list + "[id]: where")
        XCTAssertNotNil(try plan(cross).continuousBlocks())
        XCTAssertTrue(try MarkdownAdapter.parse(cross).blocks[0].spans.contains {
            if case .link("where") = $0.style { return true }
            return false
        })
    }

    func testContinuousBlockCancellationAndTreeFallback() throws {
        let raw = String(repeating: "1. record **complete**\n", count: 16000)
        let p = try plan(input(raw))
        var polls = 0
        XCTAssertThrowsError(try p.continuousBlocks {
            polls += 1
            return polls == 8
        }) { XCTAssertTrue($0 is CancellationError) }
        let malformed = try input(raw + "1. ***\n")
        XCTAssertNotNil(try plan(malformed).continuousBlocks())
        var attempts = 0
        let doc = try MarkdownAdapter.parse(malformed, compact: true, beforeMarkdown: { attempts += 1 })
        XCTAssertEqual(attempts, 2)
        let full = try MarkdownAdapter.parse(malformed, compact: false)
        XCTAssertTrue(try packet(doc, targets: full.targets) == packet(full, targets: full.targets))
    }
}

extension SectionTests {
    func testContinuousParagraphBoundariesAtMixedLengthsAndEntityOffsets() throws {
        var raw = "---\ntitle: Sample\n---\n# Report\n\n"
        let endings = ["\n", "\r", "\r\n"]
        let words = ["Report &amp; &#x4E2D;  ", "数字 *item* 中文", "e\u{301}\t", "🙂 $x+y$ done  ",
                     "42abc __record__ ", "example **abc** tail", "word _em_ ", "last &lt;item&gt;"]
        for row in 0..<9600 {
            raw += words[(row * 17 + row / 7) % words.count]
            raw += String(repeating: "z", count: (row * 37) % 161)
            raw += endings[(row + row / 5) % endings.count]
        }
        let source = try input(raw + "GLIDE-END")
        try compare(source, preserve: true, continuous: true)
        let doc = try MarkdownAdapter.parse(source)
        XCTAssertEqual(doc.blocks.count, 2)
        XCTAssertGreaterThan(doc.objects.count, 0)
        XCTAssertTrue(doc.copy().hasSuffix("GLIDE-END"))
    }
}

extension SectionTests {
    func testReferenceGroupOrderingCaseFoldAndTitle() throws {
        let row = "[link][A b] ![图][IMG] [img][] [A   B] **bold** " + String(repeating: "词", count: 60) + "\n\n"
        let start = "[a   B]: <first.md> \"Title\"\n[img]: pic.png\n\n"
        let middle = "[A b]: ignored.md\n\n"
        let chapter = "# [top][A B]\n\n" + String(repeating: row, count: 1300)
        let raw = chapter + start + chapter + middle + chapter
        for eol in ["\r", "\n", "\r\n"] {
            let source = try input(raw.replacingOccurrences(of: "\n", with: eol))
            try compare(source, preserve: eol == "\r\n")
            let doc = try MarkdownAdapter.parse(source)
            XCTAssertEqual(doc.headings.map(\.title), ["top", "top", "top"])
            for index in [1, 1300, 1302, 2603, 3902] {
                let block = doc.blocks[index]
                let targets = block.spans.compactMap { span -> String? in
                    switch span.style {
                    case .link(let path), .image(let path): return path
                    default: return nil
                    }
                }
                XCTAssertEqual(targets, ["first.md", "pic.png", "pic.png", "first.md"])
            }
        }
    }

    func testReferenceGroupCodeExamplesAndRestoredTables() throws {
        let code = "````text\n\n[id]: wrong.md\n\n```\n````\n\n"
        let table = "| A | B |\n|---|---|\n" + String(repeating: "| 内容 | value |\n", count: 70)
            + "| [表格][id] | $a$ |\n\n"
        let header = "---\ntitle: Sample\n---\n[read][id]\n\n"
        let source = try input(header + String(repeating: chapter() + code + table, count: 24) + "[id]: doc.md")
        let p = try plan(source)
        XCTAssertEqual(p.plainRows.count, 24)
        let sections = try XCTUnwrap(p.sections())
        XCTAssertEqual(sections.reduce(0) { $0 + $1.fences.count }, 24)
        XCTAssertTrue(sections.allSatisfy { $0.references?.text == "[id]: doc.md\n\n" })
        try compare(source)
        let doc = try MarkdownAdapter.parse(source)
        XCTAssertEqual(doc.objects.count, 24)
        XCTAssertTrue(doc.blocks[0].spans.contains {
            if case .link("doc.md") = $0.style { return true }
            return false
        })
    }

    func testReferenceGroupLateDefinitionOnNumberedList() throws {
        let row = "7. [阅读][guide] ![图][image] 记录和说明文字 **complete**\r\n\r\n"
        let items = String(repeating: row, count: 14500)
        for tail in ["", "\r\n\r\nGLIDE-END"] {
            let source = try input(items + "[guide]: file.md\r\n[image]: 1.png" + tail)
            try compare(source, continuous: true)
            let doc = try MarkdownAdapter.parse(source)
            XCTAssertEqual(doc.blocks.count, 14500 + (tail.isEmpty ? 0 : 1))
            XCTAssertTrue(doc.body.substring(with: doc.blocks[14499].range).hasPrefix("14506. 阅读 图"))
            XCTAssertTrue(doc.blocks[14499].spans.contains {
                if case .link("file.md") = $0.style { return true }
                return false
            })
            XCTAssertThrowsError(try MarkdownAdapter.preview(source, cancelled: { false })) {
                XCTAssertEqual($0 as? Failure, .complexity)
            }
        }
    }

    func testReferenceGroupRetainsWholeFileExpansionBudget() throws {
        // Each definition fits the syntax limits, but charging the target
        // per reference eventually exceeds cmark's whole-file allowance.
        let url = String(repeating: "a", count: 40) + ".md"
        let raw = String(repeating: "Read [x][id]\n\n", count: 23000) + "[id]: \(url)"
        let source = try input(raw)
        XCTAssertNil(try plan(source).sections())
        let doc = try MarkdownAdapter.parse(source)
        let baseline = try MarkdownAdapter.parse(source, compact: false)
        XCTAssertTrue(try packet(doc, targets: baseline.targets) == packet(baseline, targets: baseline.targets))
        XCTAssertTrue(doc.copy().hasPrefix("Read x\n"))
        XCTAssertTrue(doc.copy().hasSuffix("Read [x][id]"))
        // The first part alone exceeds the per-tree limit even though
        // expansion fits in the much larger original document.
        let dense = String(repeating: "[id] [id] [id]\n\n", count: 1600)
        let mixed = try input(dense + String(repeating: chapter(), count: 23) + "[id]: \(url)")
        XCTAssertNil(try plan(mixed).sections())
        let safe = try MarkdownAdapter.parse(mixed)
        XCTAssertTrue(safe.copy().hasPrefix(String(repeating: "id id id\n", count: 1600)))
    }

    func testReferenceGroupAmbiguousDefinitionsStayTogether() throws {
        let base = String(repeating: chapter(), count: 18)
        for raw in ["[a]: first.md\n  \"title\"", "[a]: <unclosed", "[a]:\n  next.md", "   [a]: file",
                    "prefix\n[a]: file", "> [a]: nested", "- [a]: child", "[]: bad",
                    "[a]: doc.md\nvisible", "[a]: file\n---", "[a\\]]: file", "note[^a]\n\n[^a]: note",
                    "[a]: " + String(repeating: "a", count: 4097),
                    String(repeating: "[a]: a.md\n", count: 513)] {
            XCTAssertNil(try plan(input(base + raw + "\n\n" + base)).sections(), String(raw.prefix(40)))
        }
        // Unused note definitions are local extension tokens. They require
        // no shared link map, but must still serialize identically.
        try compare(input(base + "[^a]: note\n\n" + base))
    }

    func testReferenceGroupCancellationDuringExpansionScan() throws {
        let source = try input(String(repeating: chapter(), count: 30) + "[id]: guide.md")
        let p = try plan(source)
        let linearChecks = (p.text.utf8.count - 1) / (128 << 10) + 1
        var polls = 0
        XCTAssertThrowsError(try p.sections {
            polls += 1
            return polls > linearChecks
        }) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertEqual(polls, linearChecks + 1)
    }
}

extension SectionTests {
    func testNestedBatchTasksMultipleLevelsAndContinuationParagraphs() throws {
        let rows = "4. parent **strong**\n   - [x] completed\n\n     8) grandchild [link](a.md)\n   - [ ] waiting\n\n   第二段 $x$\n\n"
        let source = try input("# List\n\n" + String(repeating: rows, count: 5000) + "GLIDE-END")
        try compare(source, continuous: true)
        let doc = try MarkdownAdapter.parse(source)
        guard doc.blocks.count == 25002 else { return XCTFail("Unexpected list size \(doc.blocks.count)") }
        XCTAssertEqual(doc.objects.count, 5000)
        for i in [0, 307, 308, 1536, 4999] {
            let first = i * 5 + 1
            for (n, expected) in [1, 2, 3, 2, 1].enumerated() {
                guard case .list(let depth) = doc.blocks[first + n].kind else { return XCTFail("lost level") }
                XCTAssertEqual(depth, expected)
            }
            let a = doc.blocks[first].range.location
            let b = doc.blocks[first + 4].range.location
            XCTAssertEqual(doc.body.substring(with: NSRange(location: a, length: b - a)),
                "\(i + 4). parent strong\n☑ completed\n8. grandchild link\n☐ waiting\n")
        }
        XCTAssertThrowsError(try MarkdownAdapter.preview(source, cancelled: { false })) {
            XCTAssertEqual($0 as? Failure, .complexity)
        }
    }

    func testNestedBatchRestartAtAndInsideCut() throws {
        // Alternate markers exactly at a cut, then inside the next part.
        var raw = String(repeating: "8. first **abc**\n   - child\n", count: 768)
        let group = "9) second parent\n   + nested\n3) next **value**\n+ new list\n- another\n"
        raw += String(repeating: group, count: 5500)
        for eol in ["\r", "\r\n"] {
            let source = try input(raw.replacingOccurrences(of: "\n", with: eol))
            try compare(source, preserve: true, continuous: true)
            let doc = try MarkdownAdapter.parse(source)
            XCTAssertEqual(doc.blocks.count, 1536 + 5500 * 5)
            XCTAssertTrue(doc.copy().hasSuffix("9. second parent\n• nested\n10. next value\n• new list\n• another"))
        }
    }

    func testNestedBatchChangingPaddingReferencesAndCode() throws {
        var raw = ""
        for n in 0..<6200 {
            let tag = "\(n % 571 + 1). "
            let pad = String(repeating: " ", count: tag.count)
            raw += "\(tag)parent \(n) [see][id]\n\(pad)- child **text**  \n\(pad)  next\n\n"
            if n.isMultiple(of: 9) { raw += "\(pad)```txt\n\(pad)1. code\n\(pad)```\n\n" }
        }
        let source = try input(raw + "[id]: a.md\n\nGLIDE-END")
        try compare(source, continuous: true)
        let doc = try MarkdownAdapter.parse(source)
        XCTAssertTrue(doc.copy().contains("6200. parent 6199 see"))
        XCTAssertTrue(doc.blocks[0].spans.contains {
            if case .link("a.md") = $0.style { return true }
            return false
        })
    }

    func testNestedBatchRejectsUncertainContinuations() throws {
        let continued = try MarkdownAdapter.parse(input("4. parent\n   - [x] completed\n     8) continuation"))
        XCTAssertEqual(continued.copy(), "4. parent\n☑ completed 8) continuation")
        let base = String(repeating: "100. parent **item**\n     - child\n", count: 5300)
        for ambiguous in ["    - child", "     [link]: target", "     <div>", "     " + String(repeating: "a", count: 32768),
                          "\t- child", "> quote", "lazy line"] {
            XCTAssertNil(try plan(input(base + ambiguous + "\n" + base)).continuousBlocks())
        }
        let p = try plan(input(base + base))
        var polls = 0
        XCTAssertThrowsError(try p.continuousBlocks {
            polls += 1
            return polls == 7
        }) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertEqual(polls, 7)
    }
}

extension SectionTests {
    func testNestedBatchSingleParentChildNumberingAndTaskStates() throws {
        for (parent, marker, eol) in [("- parent", "4) child [link](a.md)", "\n"),
                                      ("123456789. parent", "- [x] 完成 **task**", "\r\n"),
                                      ("- [ ] parent", "1. child with formula $x$", "\r")] {
            let padding = String(repeating: " ", count: parent.first == "-" ? 2 : 11)
            let rows = String(repeating: padding + marker + eol, count: 16500)
            let source = try input("# Top" + eol + parent + eol + eol + rows + eol + "GLIDE-END")
            try compare(source, preserve: true, continuous: true)
            let doc = try MarkdownAdapter.parse(source)
            guard doc.blocks.count == 16503 else { return XCTFail("Lost parent or child") }
            XCTAssertEqual(doc.copy().components(separatedBy: "parent").count, 2)
            let last = doc.body.substring(with: doc.blocks[16501].range)
            if marker.hasPrefix("4") { XCTAssertEqual(last, "16503. child link") }
            if marker.hasPrefix("-") { XCTAssertEqual(last, "☑ 完成 task") }
            if marker.hasPrefix("1") { XCTAssertEqual(doc.objects.count, 16500) }
            XCTAssertThrowsError(try MarkdownAdapter.preview(source, cancelled: { false })) {
                XCTAssertEqual($0 as? Failure, .complexity)
            }
        }
    }

    func testNestedBatchSingleParentLazyFirstNumberNeedsFullContext() throws {
        // A first child numbered 4 cannot interrupt the parent's paragraph.
        let text = "- parent\n" + String(repeating: "  4) continuation **text**\n", count: 10500)
        let source = try input(text)
        XCTAssertNotNil(try plan(source).continuousBlocks())
        var passes = 0
        let doc = try MarkdownAdapter.parse(source, compact: true, beforeMarkdown: { passes += 1 })
        XCTAssertEqual(passes, 2)
        XCTAssertEqual(doc.blocks.count, 1)
        let full = try MarkdownAdapter.parse(source, compact: false)
        XCTAssertTrue(try packet(doc, targets: full.targets) == packet(full, targets: full.targets))
    }
}

extension SectionTests {
    func testMultilineSpansStayTogetherAtNominalCut() throws {
        let body = String(repeating: "ordinary paragraph text\n", count: 1535)
        for pair in ["soft *open\nclose*", "soft [a\nb](doc.md)", "a `code\nspan`",
                     "**中文\n举例**  ", "test __one\ntwo__ is strong", "``code\nmore ` *text*`` end"] {
            let source = try input(String(repeating: body + pair + "\n", count: 8) + "end")
            let parts = try XCTUnwrap(plan(source).continuousBlocks())
            XCTAssertEqual(parts.first?.lines.upperBound, 1537)
            XCTAssertTrue(parts.dropLast().allSatisfy { $0.lines.count == 1537 })
            try compare(source, continuous: true)
        }
    }

    func testMultilineStylesLinksAndCodeRepeatWithMixedNewlines() throws {
        let group = "soft *open\nclose* and `a\nb` end  \r\n[跨行\n链接](https://example.test/intro?q=2)\r"
            + "解释 **重点\n章节** 春天 e\u{301} 👩🏽‍💻 _also\nitalic_ **bold**\r\n"
        let source = try input("# Report\n\n" + String(repeating: group, count: 2800) + "end")
        for preserve in [false, true] {
            try compare(source, preserve: preserve, continuous: true)
        }
        let doc = try MarkdownAdapter.parse(source)
        XCTAssertEqual(doc.blocks.count, 2)
        XCTAssertEqual(doc.blocks[1].spans.count, 2800 * 6)
        XCTAssertEqual(doc.blocks[1].spans.filter {
            if case .link("https://example.test/intro?q=2") = $0.style { return true }
            return false
        }.count, 2800)
        let preview = try MarkdownAdapter.preview(source, cancelled: { false })
        XCTAssertEqual(doc.copy(), preview.copy())
    }

    func testMultilineOpenSpanAcrossByteLimit() throws {
        let field = String(repeating: "a", count: 160)
        let group = "raw **begin\n" + String(repeating: field + "\n", count: 6) + "end** text\n"
        let source = try input(String(repeating: group, count: 650))
        let parts = try XCTUnwrap(plan(source).continuousBlocks())
        XCTAssertTrue(parts.allSatisfy { $0.lines.lowerBound % 8 == 0 })
        XCTAssertTrue(parts.dropLast().allSatisfy { $0.bytes.count >= 128 << 10 })
        try compare(source, preserve: true, continuous: true)
    }

    func testMultilineUncertainBoundariesFallBack() throws {
        let text = String(repeating: "ordinary *word* here\n", count: 6500)
        let head = String(repeating: "normal text\n", count: 1535)
        for invalid in [
            "open *never", "open **a\nclose* or *word**", "word `a\nspan``", "plain *a\nb*c",
            "open *a\nb_ end", "open *a\nb*.", "a [b\nc][ref]", "a ![x\ny](pic.jpg)", "a [b\nc](x(y))",
            "a [b\nc](x \"Title\")", "a `b\n```swift\nx\n```\nc`", "a `b\n# Heading\nc`",
            "a _open\nmiddle\n\nclose_", "a *one **nested*\ntwo**", "word `open\n---\nclose`",
            "a [a\nb]: where", "a *\u{3000}bad\nclose*", "a \\`b\nc`", "a `b\n\nc`",
            "a `b\n" + String(repeating: "line\n", count: 3200) + "close`",
            "a `b\n" + String(repeating: String(repeating: "y", count: 30000) + "\n", count: 10) + "close`",
        ] {
            XCTAssertNil(try plan(input(head + invalid + "\n" + text)).continuousBlocks())
        }
    }

    func testMultilineCancellationAfterSeveralCompletedBatches() throws {
        let raw = String(repeating: "paragraph `one\ntwo` *open\nclose* end\n", count: 8800)
        let p = try plan(input(raw))
        var checks = 0
        XCTAssertThrowsError(try p.continuousBlocks {
            checks += 1
            return checks == 18
        }) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertEqual(checks, 18)
    }
}

extension SectionTests {
    func testMultilineNestedEmphasisAndIncompleteCodeAtEOF() throws {
        let part = "*level **deeper\nsecond** and `a\nb` end* after\n"
        let head = String(repeating: part, count: 6600)
        let source = try input(head + "literal `unfinished\nplain-text")
        try compare(source, continuous: true)
        let doc = try MarkdownAdapter.parse(source)
        XCTAssertEqual(doc.blocks[0].spans.count, 6600 * 3)
        XCTAssertTrue(doc.copy().hasSuffix("literal `unfinished plain-text"))
        for tail in ["incomplete `one\n*two*", "plain *start `open", "plain `a\nb``",
                     String(repeating: "*first ", count: 9) + String(repeating: "end* ", count: 9)] {
            XCTAssertNil(try plan(input(head + tail)).continuousBlocks())
        }
    }

    func testMultilineReferencePrefixAndDetachedTail() throws {
        let core = String(repeating: "see [first\nsecond][id] and *bold\ntext* next\n", count: 6600)
        let group = "[ID]: read.md\n[id]: other.md\n\n"
        for end in ["", "After **word** end"] {
            let source = try input(("# Title\n\n" + core + "\n" + group + end)
                .replacingOccurrences(of: "\n", with: "\r\n"))
            try compare(source, preserve: true, continuous: true)
            let doc = try MarkdownAdapter.parse(source)
            XCTAssertEqual(doc.blocks.count, end.isEmpty ? 2 : 3)
            XCTAssertEqual(doc.blocks[1].spans.filter {
                if case .link("read.md") = $0.style { return true }
                return false
            }.count, 6600)
        }
        for bad in ["", "[id]: " + String(repeating: "q", count: 120),
                    "[id]: a.md\nlazy", "[id]:\n  path", group + "tail [label][id]"] {
            XCTAssertNil(try plan(input(core + "\n" + bad)).continuousBlocks())
        }
    }
}
