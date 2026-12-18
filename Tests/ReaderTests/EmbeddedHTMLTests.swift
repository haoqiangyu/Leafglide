import Foundation
import XCTest

@testable import ReaderCore
@testable import ReaderRendering

extension DocumentTests {
    // Isolate each workload in a fresh process when run by Benchmarks/embedded.py.
    func testEmbeddedContentMeasurement() throws {
        let env = ProcessInfo.processInfo.environment
        guard let name = env["LEAF_EMBEDDED"] else {
            let document = try parse("<p>Example <kbd>⇧</kbd></p>")
            XCTAssertEqual(document.copy(), "Example ⇧\n")
            return
        }
        let input: String
        let n = Int(env["LEAF_EMBEDDED_COUNT"] ?? "1")!
        switch name {
        case "brackets": input = "<div>\n" + String(repeating: "<", count: n) + " END"
        case "depth":
            input =
                String(repeating: "<details><summary>Group</summary>", count: n)
                + "END" + String(repeating: "</details>", count: n)
        case "attribute":
            input =
                "<div>" + String(repeating: #"<a href="hidden" title="a > b">link</a> "#, count: n) + "END</div>"
        case "image":
            input = #"<img src="data:image/png;base64,"# + String(repeating: "a", count: n) + #""> END"#
        case "groups":
            input =
                String(repeating: "<details><summary>Group</summary><p>inside</p></details>\n", count: n) + "END"
        case "script":
            input =
                "<script>\n" + String(repeating: "let img = '<img src=\"hidden.png\">';\n", count: n)
                + "</script>\n\nEND"
        default: return XCTFail("Unknown case")
        }
        let start = DispatchTime.now().uptimeNanoseconds
        var values: [String: Double] = [:]
        let source = try Source(Data(input.utf8), url: path)
        values["bytes"] = Double(source.size)
        do {
            let doc =
                try env["LEAF_EMBEDDED_PREVIEW"] == "1"
                ? MarkdownAdapter.preview(source, cancelled: { false }) : MarkdownAdapter.parse(source)
            values["ms"] = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
            values["length"] = Double(doc.body.length)
            values["end"] = Double(Search.matches(in: doc.body, query: "END", exactCase: true).count)
            values["copied"] = doc.copy().contains("END") ? 1 : 0
            values["blocks"] = Double(doc.blocks.count)
            values["depth"] = Double(doc.blocks.map(\.folds.count).max() ?? 0)
            values["leaked"] = Double(Search.matches(in: doc.body, query: "data:image/").count)
            values["images"] = Double(
                doc.blocks.reduce(0) { sum, block in
                    sum
                        + block.spans.filter {
                            if case .image = $0.style { return true }
                            return false
                        }.count
                })
            values["attributes"] = Double(Search.matches(in: doc.body, query: "b\">").count)
        } catch Failure.complexity {
            values["ms"] = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
            values["protected"] = 1
        }
        var stats = task_vm_info_data_t()
        var count = mach_msg_type_number_t(
            MemoryLayout<task_vm_info_data_t>.stride / MemoryLayout<integer_t>.stride)
        let status = withUnsafeMutablePointer(to: &stats) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        XCTAssertEqual(status, KERN_SUCCESS)
        values["peak"] = Double(stats.ledger_phys_footprint_peak) / 1_048_576
        print("EMBEDDED " + String(decoding: try JSONSerialization.data(withJSONObject: values), as: UTF8.self))
    }
}

extension DocumentTests {
    func testEmbeddedAttributesAndImageCopy() throws {
        let raw = #"""
            <div><a title='href="wrong" > text' href="report.md#note">link</a>
            <img alt="one > two" src="img.png"><br/>
            <img title='src="decoy"' src="https://example.invalid/f/%E7%8C%AB.png?key=private#top"></div>

            ![](folder/name%20here.png?session=private) and ![](data:image/png;base64,abcdef)
            """#
        let d = try parse(raw)
        let text = d.copy()
        XCTAssertTrue(text.contains("link\none > two"))
        XCTAssertTrue(text.contains("猫.png"))
        XCTAssertTrue(text.contains("name here.png and Image"))
        for hidden in ["private", "example.invalid", "href", "wrong", "abcdef", "session", "decoy"] {
            XCTAssertFalse(text.contains(hidden), hidden)
        }
        let urls = d.blocks.flatMap(\.spans).compactMap { span -> String? in
            switch span.style {
            case .image(let target), .link(let target): return target
            default: return nil
            }
        }
        XCTAssertEqual(urls.count, 5)
        XCTAssertEqual(urls.prefix(2), ["report.md#note", "img.png"])
        XCTAssertTrue(urls[2].contains("?key=private"))
    }

    func testInertExamplesCannotCreateMediaLinksOrFolds() throws {
        for tag in ["script", "pre", "iframe", "style", "table", "textarea"] {
            let example =
                "<\(tag)><img src='demo.png'><a href='hidden'>www.example.com</a><details><summary>title</summary>$x$</details></\(tag)>"
            for value in [example, "<div>" + example + "</div>", "Example " + example + " tail"] {
                let d = try parse(value)
                XCTAssertTrue(d.copy().contains(example), d.copy())
                XCTAssertTrue(d.objects.isEmpty)
                XCTAssertTrue(d.blocks.allSatisfy { $0.folds.isEmpty })
                XCTAssertFalse(
                    d.blocks.flatMap(\.spans).contains { span in
                        switch span.style {
                        case .image, .link, .math: return true
                        default: return false
                        }
                    })
            }
        }
    }

    func testEmbeddedFoldBodyAndSourceRoundTrip() throws {
        for ending in ["\n", "\r\n"] {
            let groups = (0..<120).map { i in
                "<details><summary>重复 👋🏽 \(i)</summary><p>内容 \(i) $a+b$ <kbd>词条-\(i)-🔎</kbd> done</p></details>"
            }
            let raw = "# Test\n\n" + groups.joined(separator: "\n") + "\n\nAfter"
            let doc = try parse(raw.replacingOccurrences(of: "\n", with: ending))
            let source = doc.source.text as NSString
            for i in [0, 1, 39, 119] {
                let word = "词条-\(i)-🔎"
                let hit = try XCTUnwrap(Search.matches(in: doc.body, query: word).first)
                let pos = source.range(of: word).location
                XCTAssertEqual(doc.copy(hit), word)
                XCTAssertEqual(doc.blocks[doc.block(at: hit.location)].folds, [i])
                XCTAssertEqual(doc.position(sourceOffset: pos), hit.location)
                XCTAssertEqual(doc.sourcePosition(hit.location), pos)
            }
            XCTAssertTrue(doc.blocks.last?.folds.isEmpty == true)
            XCTAssertEqual(doc.objects.count, 120)
        }
    }

    func testHTMLSelectionAfterFormulaAndCRLF() throws {
        let raw = "<div>中文 $abcdef$ after-1\r\n第二行 🧪 strict-2\r\n第三行 $x$ end-3</div>"
        let d = try parse(raw)
        for word in ["after-1", "strict-2", "end-3"] {
            let source = (raw as NSString).range(of: word).location
            let hit = try XCTUnwrap(Search.matches(in: d.body, query: word).first)
            XCTAssertEqual(d.sourcePosition(hit.location), source)
            XCTAssertEqual(d.position(sourceOffset: source), hit.location)
        }
    }

    func testEmbeddedBudgetsAndCancellation() throws {
        let open = "<details><summary>Title</summary>"
        let close = "</details>"
        let allowed = try parse(String(repeating: open, count: 80) + "OK" + String(repeating: close, count: 80))
        XCTAssertEqual(allowed.blocks.last?.folds.count, 80)
        for value in [
            String(repeating: open, count: 81), String(repeating: open + "\n\n", count: 81),
            "Text " + String(repeating: "<kbd>", count: 81) + "value",
        ] {
            XCTAssertThrowsError(try parse(value)) { error in
                guard case Failure.complexity = error else { return XCTFail("unexpected error") }
            }
        }
        let raw = "<div>\n" + String(repeating: "<", count: 50000) + "END"
        let doc = try parse(raw)
        XCTAssertTrue(doc.copy().hasSuffix(String(repeating: "<", count: 50000) + "END"))
        let input = try Source(Data(raw.utf8), url: path)
        var calls = 0
        XCTAssertThrowsError(
            try MarkdownAdapter.parse(
                input,
                cancelled: {
                    calls += 1
                    return calls > 7
                })
        ) {
            XCTAssertTrue($0 is CancellationError)
        }
    }

    func testNestedListQuoteAndCodeRemainSearchable() throws {
        let sample = """
            7. Root
               - [x] one
                 - nested &amp; **bold**
               - [ ] two

            > <kbd>Left</kbd> and <sup>right</sup>
            >
            >     let example = "<img src='not-an-image'>"

            End
            """
        let doc = try parse(sample)
        for part in [
            "7. Root", "☑ one", "• nested & bold", "☐ two", "Left and right",
            "let example = \"<img src='not-an-image'>\"", "End",
        ] {
            let hits = Search.matches(in: doc.body, query: part)
            XCTAssertEqual(hits.count, 1, part)
            if let first = hits.first { XCTAssertEqual(doc.copy(first), part) }
        }
        XCTAssertFalse(
            doc.blocks.flatMap(\.spans).contains {
                if case .image = $0.style { return true }
                return false
            })
    }
}

extension RenderingTests {
    @MainActor func testSearchIntoNestedHTMLAndBack() throws {
        let raw = """
            <details><summary>First</summary>one</details>
            <details><summary>Second</summary><details><summary>Inner</summary><kbd>关键 🧭</kbd></details>parent</details>
            <details><summary>Last</summary>later</details>

            Tail
            """
        let doc = try parse(raw)
        let hit = Search.matches(in: doc.body, query: "关键 🧭")
        let view = reader()
        defer { view.closeDocument() }
        view.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        XCTAssertTrue(view.openFolds.isEmpty)
        view.search(hit, index: 0, jump: true)
        XCTAssertEqual(view.openFolds, [1, 2])
        let anchor = try XCTUnwrap(view.visibleAnchor)
        XCTAssertEqual(doc.restore(anchor), try XCTUnwrap(hit.first).location)
        let original = ReadingCoordinates(doc, source: true)
        XCTAssertEqual(original.restore(anchor), (raw as NSString).range(of: "关键 🧭").location)
        view.selectAll(true)
        XCTAssertEqual(view.selectedText, doc.copy())
        XCTAssertTrue(view.selectedText.contains("later"))
    }
}

extension RenderingTests {
    @MainActor func testRepeatedLinksReuseLiteralContentOnly() throws {
        let names = ["a", "é", "é", "e\u{301}", "b", "c"]
        let raw =
            "<div>"
            + names.map { path in
                String(repeating: "<a href=\"\(path)\">link</a> ", count: 104)
            }.joined() + "</div>"
        let doc = try parse(raw)
        let view = reader()
        defer { view.closeDocument() }
        view.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        let tile = Tile(view, 1)
        defer { tile.detach() }
        let run = try XCTUnwrap(tile.texts.first)
        let saved = run.original
        XCTAssertTrue(tile.reuseText(at: 2))
        XCTAssertTrue(saved === run.original)
        XCTAssertEqual(run.range, view.model.pieces[2].range)
        XCTAssertEqual(run.spans.first?.range.location, run.range.location)
        XCTAssertEqual(run.accessibilityCustomActions()?.count, 104)
        var target = ""
        view.onLink = { target = $0 }
        for i in 2...4 {
            if i > 2 {
                XCTAssertTrue(tile.reuseText(at: i))
                XCTAssertFalse(saved === run.original)
            }
            target = ""
            run.activate(run.range.location)
            XCTAssertEqual(Array(target.utf8), Array(names[i].utf8))
            XCTAssertEqual(run.range, view.model.pieces[i].range)
        }
        view.search(Search.matches(in: doc.body, query: "link"), index: 0, jump: false)
        XCTAssertTrue(tile.reuseText(at: 1))
        let found = run.original
        XCTAssertTrue(tile.reuseText(at: 2))
        XCTAssertFalse(found === run.original)
    }
}
