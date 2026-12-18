import AppKit
import XCTest

@testable import ReaderCore
@testable import ReaderRendering

extension DocumentTests {
    func testInlineSourcePrecisionAcrossReplacements() throws {
        for raw in [
            "🍂 $abcdefghijkl$ immediately needle after $x$ done",
            "See [^detail] now needle after the note\n\n[^detail]: note",
            "first \\* \\[ \\] \\* \\! needle report",
            "&amp; &copy; &gt; \\* \\# needle value",
            "&#x1F9EA; &eacute; &amp; needle value",
            "# inline $abc + d$ needle",
            "> [!NOTE] hello $abc$ needle",
            "a $x$ 🧭 $xyz$ &amp; \\* needle end",
            "text ![needle](image.png) next",
            "| A | B |\r\n|---|---|\r\n| $x^2$ needle | 🧪 |",
        ] {
            let d = try parse(raw)
            let p = (raw as NSString).range(of: "needle")
            let q = d.body.range(of: "needle")
            XCTAssertNotEqual(q.location, NSNotFound, raw)
            guard q.location != NSNotFound else { continue }
            for i in [0, 5] {
                XCTAssertEqual(d.sourcePosition(q.location + i), p.location + i, raw)
                XCTAssertEqual(d.position(sourceOffset: p.location + i), q.location + i, raw)
            }
        }
    }

    func testCodeSourcePrecisionWithPrefixes() throws {
        for (head, line, end) in [
            ("```txt\r\n", "entry 🚀 needle 中文\r\n", "```\r\n"),
            ("  ~~~js\n", "  value = 'needle'\n", "  ~~~\n"),
            ("", "    entry needle 🇨🇳\r\n", ""),
            ("    ```\n", "    entry needle\n", "    ```"),
            ("> ```txt\n", "> quoted needle\n", "> ```\n"),
            ("- example\n\n  ```text\n", "  list needle\n", "  ```\n"),
            ("```\n", "אבג needle 👋🏽\n", "```"),
        ] {
            let raw = head + String(repeating: line, count: 400) + end
            let d = try parse(raw)
            let p = Search.matches(in: raw as NSString, query: "needle")
            let q = Search.matches(in: d.body, query: "needle")
            XCTAssertEqual(q.count, 400)
            for i in [0, 1, 279, 399] where q.indices.contains(i) {
                XCTAssertEqual(d.sourcePosition(q[i].location), p[i].location, head + line)
                XCTAssertEqual(d.position(sourceOffset: p[i].location), q[i].location, head + line)
            }
        }
    }
}

extension RenderingTests {
    @MainActor func testModePreservesReverseSelectionAndCell() throws {
        let view = reader()
        defer { view.closeDocument() }
        for raw in ["[🧭中文](x)", "| Foo | Bar |\n|---|---|\n| hi | 🧭中文 |", "```\r\n🍂\r\n🧭中文\r\n```"] {
            let doc = try parse(raw)
            view.show(doc, source: false, style: ReadingStyle(), anchor: nil)
            let original = doc.body.range(of: "🧭中文")
            view.focus = original.location
            view.base = NSMaxRange(original)
            view.show(doc, source: true, style: ReadingStyle(), anchor: nil)
            XCTAssertEqual(view.selection, (raw as NSString).range(of: "🧭中文"))
            XCTAssertGreaterThan(view.base, view.focus)
            XCTAssertNil(view.cell)
            view.show(doc, source: false, style: ReadingStyle(), anchor: nil)
            XCTAssertEqual(view.selection, original)
            XCTAssertGreaterThan(view.base, view.focus)
            if raw.first == "|" { XCTAssertEqual(view.cell, original) }
            view.setFrameSize(NSSize(width: 500, height: 360))
            XCTAssertEqual(view.selectedText, "🧭中文")
        }
    }

    @MainActor func testModeDropsHiddenRewrittenAndStaleSelections() throws {
        let view = reader()
        defer { view.closeDocument() }
        let raw = "[needle](needle) then **bold** &amp; word"
        let doc = try parse(raw)
        for query in ["needle", "then **bold**", "&amp;"] {
            view.show(doc, source: true, style: ReadingStyle(), anchor: nil)
            let r = (raw as NSString).range(of: query, options: .backwards)
            view.base = r.location
            view.focus = NSMaxRange(r)
            view.show(doc, source: false, style: ReadingStyle(), anchor: nil)
            XCTAssertEqual(view.selection.length, 0)
        }
        view.base = 0
        view.focus = 6
        view.show(try parse(raw), source: true, style: ReadingStyle(), anchor: nil)
        XCTAssertEqual(view.selection.length, 0)
    }

    @MainActor func testModeDirectoryFontScope() throws {
        let view = reader()
        defer { view.closeDocument() }
        for (label, font) in [("第3节", ""), ("Part 1", ""), ("第3节", "Menlo"), ("第3节 🧭", ""), ("第3节 שלום", "")] {
            var style = ReadingStyle()
            style.font = font
            let doc = try parse(String(repeating: "[\(label)](p) · ", count: 30))
            view.show(doc, source: false, style: style, anchor: nil)
            let run = try XCTUnwrap(view.tiles[0]?.texts.first)
            let f = try XCTUnwrap(run.original.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)
            if label == "第3节", font.isEmpty {
                XCTAssertTrue(f.fontName.contains("PingFang"))
            } else {
                XCTAssertEqual(f.fontName, style.normal.fontName)
            }
            XCTAssertEqual(Set(run.linkRegions.map(\.span)).count, 30)
        }
    }
}

extension DocumentTests {
    func testModeDenseCheckpointsSurviveWorkerPacket() throws {
        for pattern in [
            "\\! needle ", "&amp; needle ", "&fjlig; &NotEqualTilde; 🧭\\* needle ",
            "啊 &amp;amp; &unknown; &copy; &#x1f9ea; needle ", "&#65; needle&nbsp; 🧭",
        ] {
            let raw = String(repeating: pattern, count: 10000)
            let source = try Source(Data(raw.utf8), url: path)
            let doc = try MarkdownAdapter.parse(source, compact: true, indexAnchors: false)
            let packet = try SnapshotPacket()
            try packet.encode(doc)
            let copy = try packet.decode(source)
            let expected = Search.matches(in: raw as NSString, query: "needle")
            let actual = Search.matches(in: copy.body, query: "needle")
            XCTAssertEqual(actual.count, 10000)
            let mappings = doc.blocks.reduce(0) { $0 + $1.mappings.count }
            XCTAssertLessThanOrEqual(mappings, source.size / 256 + 2, pattern)
            for i in stride(from: 0, to: actual.count, by: 79) {
                XCTAssertEqual(copy.position(sourceOffset: expected[i].location), actual[i].location, pattern)
                XCTAssertEqual(copy.sourcePosition(actual[i].location), expected[i].location, pattern)
            }
            XCTAssertEqual(copy.sourcePosition(actual[9999].location), expected[9999].location, pattern)
        }
    }
}

extension TableMemoryTests {
    func testModeDenseLiteralParityAndFallback() throws {
        let url = URL(fileURLWithPath: "/tmp/literals.md")
        let line = String(repeating: "🍂 &copy; \\! &fjlig; &NotEqualTilde; 你&#x1F9EA; ", count: 1000)
        for raw in [
            line, "# 标题\r\n\r\n" + line + "\r\n\r\n---\r\n",
            "```text\n\n" + line + "\n\n```",
            "<script>\n\n" + line + "\n\n</script>",
            "- Item\n\n" + line + "\n\n" + line,
            String(repeating: "\\! ", count: 20000) + "\n\nlast",
            String(repeating: "&amp; ", count: 10000) + "\n\nlast",
        ] {
            let source = try Source(Data(raw.utf8), url: url)
            var guardText = try Protection(source)
            try guardText.compactLiterals(cancelled: { false })
            XCTAssertFalse(guardText.decodedLines.isEmpty)
            try check(source)
        }
        for suffix in ["**bold**", "<a>", "&unknown;", "[link](url)", "`code`", "http://foo.com"] {
            let source = try Source(Data((line + suffix).utf8), url: url)
            var original = try Protection(source)
            try original.compactLiterals(cancelled: { false })
            XCTAssertTrue(original.decodedLines.isEmpty)
            try check(source)
        }
    }
}

extension RenderingTests {
    @MainActor func testModeLargeExactAndReturnPaths() throws {
        let view = reader()
        defer { view.closeDocument() }
        for (id, word) in ["abcdefghi ", "中英混排🙂e\u{301}", "👩🏽‍💻🇨🇳", "אבגדה مرحبا"].enumerated() {
            try autoreleasepool {
                let line = String(repeating: word, count: 13) + "\n"
                let body = String(repeating: line, count: 2800)
                let prefix = "## Heading\n\n```txt\n"
                let doc = try parse(prefix + body + "```\n\nLast")
                let logical = try XCTUnwrap(doc.blocks.first { if case .code = $0.kind { return true }; return false })
                let raw = NSRange(location: prefix.utf16.count, length: body.utf16.count)
                XCTAssertEqual(logical.range.length, raw.length)
                view.show(doc, source: false, style: ReadingStyle(), anchor: nil)
                view.base = NSMaxRange(logical.range)
                view.focus = logical.range.location
                view.show(doc, source: true, style: ReadingStyle(), anchor: nil)
                let there = view.selection == raw && view.base > view.focus
                XCTAssertTrue(there)
                if there { XCTAssertTrue(view.selectedText.utf8.elementsEqual(body.utf8)) }
                view.show(doc, source: false, style: ReadingStyle(), anchor: nil)
                let back = view.selection == logical.range && view.base > view.focus
                print("MODE_EXACT", id, raw.length, there ? 1 : 0, back ? 1 : 0)
                XCTAssertTrue(back)
                if back { XCTAssertTrue(view.selectedText.utf8.elementsEqual(body.utf8)) }
            }
        }
    }

    @MainActor func testModeLargeUnmappableReturn() throws {
        let view = reader()
        defer { view.closeDocument() }
        let raw = "# Title\n\n" + String(repeating: "regular **bold** [link](file.md) 🪴\n\n", count: 4200)
        for source in [false, true] {
            let doc = try parse(raw)
            view.show(doc, source: source, style: ReadingStyle(), anchor: nil)
            view.selectAll(true)
            let range = view.selection
            let text = view.selectedText
            view.show(doc, source: !source, style: ReadingStyle(), anchor: nil)
            XCTAssertEqual(view.selection.length, 0)
            XCTAssertTrue(view.selectedText.isEmpty)
            view.show(doc, source: source, style: ReadingStyle(), anchor: nil)
            let restored = view.selection == range && view.selectedText.utf8.elementsEqual(text.utf8)
            print("MODE_RETURN", source ? 1 : 0, range.length, restored ? 1 : 0)
            XCTAssertTrue(restored)
        }
    }
}

extension RenderingTests {
    @MainActor func testModeParkedSelectionAcrossTabsAndVersions() throws {
        let text = "head **bold** 👩🏽‍💻\nsecond line"
        let view = reader()
        defer { view.closeDocument() }
        let original = try parse(text)
        view.show(original, source: false, style: ReadingStyle(), anchor: nil)
        view.base = original.body.length
        view.focus = 1
        let copy = view.selectedText
        view.show(original, source: true, style: ReadingStyle(), anchor: nil)
        XCTAssertNil(view.savedSelection(preserve: false))
        let parked = try XCTUnwrap(view.parkedSelection)
        XCTAssertTrue(view.selectedText.isEmpty)
        view.closeDocument()
        XCTAssertNil(view.parkedSelection)
        let other = try MarkdownAdapter.parse(Source(Data(text.utf8), url: URL(fileURLWithPath: "/different.md")))
        for (doc, preserve) in [(other, false), (try parse(text + "x"), false), (try parse(text), true)] {
            view.show(doc, source: true, style: ReadingStyle(), anchor: nil)
            XCTAssertFalse(view.restoreSelection(parked, preserve: preserve, allowParking: true))
            XCTAssertNil(view.parkedSelection)
        }
        let reopened = try parse(text)
        view.show(reopened, source: true, style: ReadingStyle(), anchor: nil)
        XCTAssertTrue(view.restoreSelection(parked, preserve: false, allowParking: true))
        var style = ReadingStyle()
        style.size = 21
        view.show(reopened, source: true, style: style, anchor: nil, restore: true)
        XCTAssertNotNil(view.parkedSelection)
        view.show(reopened, source: false, style: style, anchor: nil, restore: true)
        XCTAssertEqual(view.selectedText, copy)
        XCTAssertGreaterThan(view.base, view.focus)
        XCTAssertNil(view.parkedSelection)
        view.show(reopened, source: true, style: style, anchor: nil)
        XCTAssertNotNil(view.parkedSelection)
        view.show(try parse("other"), source: false, style: style, anchor: nil)
        XCTAssertNil(view.parkedSelection)
        XCTAssertEqual(view.selection.length, 0)
    }

    @MainActor func testModeParkedCanBeClearedOrReplaced() throws {
        let view = reader()
        defer { view.closeDocument() }
        for action in 0...3 {
            let doc = try parse("**strong** plain")
            view.show(doc, source: false, style: ReadingStyle(), anchor: nil)
            view.selectAll(true)
            view.show(doc, source: true, style: ReadingStyle(), anchor: nil)
            XCTAssertNotNil(view.parkedSelection)
            XCTAssertEqual(view.selection.length, 0)
            view.onCopy = { _ in XCTFail("Hidden selection was copied") }
            view.copySelection()
            switch action {
            case 0:
                view.discardParkedSelection()
            case 1:
                let escape = try XCTUnwrap(NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                    context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
                    isARepeat: false, keyCode: 53))
                XCTAssertTrue(view.handle(escape))
            case 2:
                let r = view.model.text.range(of: "plain")
                view.base = r.location
                view.focus = NSMaxRange(r)
                view.changedSelection()
            default:
                view.selectAll(true)
            }
            XCTAssertNil(view.parkedSelection)
            view.show(doc, source: false, style: ReadingStyle(), anchor: nil)
            XCTAssertEqual(view.selectedText, action == 2 ? "plain" : "")
            if action == 3 {
                view.show(doc, source: true, style: ReadingStyle(), anchor: nil)
                XCTAssertEqual(view.selectedText, "**strong** plain")
            }
        }
    }

    @MainActor func testModeReturnRestoresCellButNeverSplitsACharacter() throws {
        let view = reader()
        defer { view.closeDocument() }
        let doc = try parse("A | B\n--- | ---\n**em** and e\u{301} | value")
        view.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        guard case let .table(grid) = doc.blocks[0].kind else { return XCTFail() }
        let cell = grid.rows[1][0]
        view.cell = cell
        view.base = NSMaxRange(cell)
        view.focus = cell.location
        let expected = view.selectedText
        view.show(doc, source: true, style: ReadingStyle(), anchor: nil)
        XCTAssertNil(view.cell)
        XCTAssertEqual(view.selection.length, 0)
        view.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        XCTAssertEqual(view.cell, cell)
        XCTAssertEqual(view.selectedText, expected)
        XCTAssertGreaterThan(view.base, view.focus)
        let cluster = try parse("e\u{301} 👩🏽‍💻")
        view.show(cluster, source: false, style: ReadingStyle(), anchor: nil)
        for r in [NSRange(location: 0, length: 1), NSRange(location: 3, length: 2)] {
            view.restoreModeSelection(.init(range: r, text: cluster.body, original: r, reversed: false))
            XCTAssertEqual(view.selection.length, 0)
        }
    }

    @MainActor func testModeExactUnitChecksAndSizeBoundary() throws {
        let view = reader()
        defer { view.closeDocument() }
        for size in [4095, 4096, 4097, 65535, 65536, 65537, 100000] {
            let raw = String(repeating: "A", count: size)
            let doc = try parse("**" + raw + "**")
            view.show(doc, source: false, style: ReadingStyle(), anchor: nil)
            view.selectAll(true)
            view.show(doc, source: true, style: ReadingStyle(), anchor: nil)
            XCTAssertEqual(view.selection, NSRange(location: 2, length: size))
            XCTAssertEqual(view.selectedText, raw)
            XCTAssertNil(view.parkedSelection)
            let r = NSRange(location: 1, length: size + 2)
            let a = ("x" + raw + "e\u{301}") as NSString
            let b = ("z" + raw + "e\u{341}") as NSString
            XCTAssertTrue(a.substring(with: r) == b.substring(with: r))
            XCTAssertFalse(ReadingView.identical(a, r, b, r))
        }
        let prefix = String(repeating: "a", count: 4095)
        let a = ("x" + prefix + "🌱") as NSString
        let b = ("yy" + prefix + "🌱") as NSString
        XCTAssertTrue(ReadingView.identical(a, .init(location: 1, length: 4097), b, .init(location: 2, length: 4097)))
    }

    @MainActor func testModeBoundedComparison() throws {
        func memory() -> Int64 {
            var metrics = task_vm_info_data_t()
            var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.stride / MemoryLayout<integer_t>.stride)
            let status = withUnsafeMutablePointer(to: &metrics) { ptr in
                ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                    task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
                }
            }
            precondition(status == KERN_SUCCESS)
            return Int64(metrics.phys_footprint)
        }
        for (id, token) in ["abcdefgh", "中文👩🏽‍💻e\u{301}"].enumerated() {
            autoreleasepool {
                let text = String(repeating: token, count: (10 << 20) / token.utf8.count)
                let raw = ("```txt\n" + text + "\n```") as NSString
                let body = text as NSString
                let a = NSRange(location: 7, length: body.length)
                let b = NSRange(location: 0, length: body.length)
                var times = [UInt64]()
                let before = memory()
                var high = before
                for _ in 0..<20 {
                    let start = DispatchTime.now().uptimeNanoseconds
                    XCTAssertTrue(ReadingView.identical(raw, a, body, b))
                    times.append(DispatchTime.now().uptimeNanoseconds - start)
                    high = max(high, memory())
                }
                times.sort()
                print("MODE_COMPARE", id, text.utf8.count, body.length, high - before, times[9], times[18], times[19])
            }
        }
    }
}

extension RenderingTests {
    @MainActor func testModeRevealAfterNavigationOrWaitingForSize() throws {
        let view = reader()
        defer { view.closeDocument() }
        let raw = String(repeating: "ordinary paragraph\n\n", count: 2500) + "**Final** mixed\n"
        let doc = try parse(raw)
        let r = doc.body.range(of: "Final mixed")
        view.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        view.base = NSMaxRange(r)
        view.focus = r.location
        let size = view.frame.size
        view.setFrameSize(.zero)
        view.show(doc, source: true, style: ReadingStyle(), anchor: nil)
        XCTAssertNotNil(view.parkedSelection)
        view.setFrameSize(size)
        view.jump(to: 0, flash: false)
        view.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        view.revealSelection()
        XCTAssertEqual(view.selectedText, "Final mixed")
        XCTAssertGreaterThan(view.base, view.focus)
        let tile = try XCTUnwrap(view.tiles[view.model.index(r.location)])
        XCTAssertTrue(view.viewport.intersects(tile.frame))
    }

    @MainActor func testModeWholeDocumentRoundTripsAndLocalFiles() throws {
        var files = [URL]()
        if let directory = ProcessInfo.processInfo.environment["LEAF_MODE_FILES"] {
            let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
            let urls = try FileManager.default.contentsOfDirectory(
                at: URL(fileURLWithPath: directory), includingPropertiesForKeys: Array(keys))
            var sizes = [URL: Int]()
            for url in urls where Paths.extensions.contains(url.pathExtension.lowercased()) {
                let info = try url.resourceValues(forKeys: keys)
                if info.isSymbolicLink != true, info.isRegularFile == true, let size = info.fileSize,
                    ((1 << 20)...(32 << 20)).contains(size) { sizes[url] = size }
            }
            files = Array(sizes.keys.sorted { sizes[$0]! > sizes[$1]! }.prefix(9))
        }
        let view = reader()
        defer { view.closeDocument() }
        for i in -2..<files.count {
            try autoreleasepool {
                let url = i < 0
                    ? URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
                        .deletingLastPathComponent().appendingPathComponent(i == -2 ? "Fixtures/generated/C04.md" : "Fixtures/generated/C05.md")
                    : files[i]
                if i < 0 && !FileManager.default.fileExists(atPath: url.path) { throw XCTSkip("Generate fixtures first") }
                func modified() throws -> Date? {
                    try URL(fileURLWithPath: url.path).resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
                }
                let date = try modified()
                let source = try FileReader.read(url)
                let doc = try MarkdownAdapter.parse(source)
                for raw in [false, true] {
                    view.show(doc, source: raw, style: ReadingStyle(), anchor: nil)
                    view.selectAll(true)
                    let entire = view.selection
                    XCTAssertGreaterThan(entire.length, 65536)
                    let start = DispatchTime.now().uptimeNanoseconds
                    view.show(doc, source: !raw, style: ReadingStyle(), anchor: nil)
                    let middle = DispatchTime.now().uptimeNanoseconds
                    let hidden = view.parkedSelection != nil
                    XCTAssertEqual(view.selection.length == 0, hidden)
                    view.show(doc, source: raw, style: ReadingStyle(), anchor: nil)
                    let finish = DispatchTime.now().uptimeNanoseconds
                    XCTAssertEqual(view.selection, entire)
                    XCTAssertNil(view.parkedSelection)
                    let expected = raw ? source.text : doc.copy()
                    XCTAssertTrue(view.selectedText.utf8.elementsEqual(expected.utf8))
                    print("MODE_FILE", i, raw ? 1 : 0, source.size, entire.length, hidden ? 1 : 0,
                          middle - start, finish - middle)
                    view.closeDocument()
                }
                XCTAssertTrue(try FileReader.read(url).digest == source.digest)
                XCTAssertEqual(try modified(), date)
            }
        }
    }
}

extension DocumentTests {
    func testSourceIndexSearchIncludesSplitScalarsAndLineEndings() throws {
        let dense = String(repeating: "汉字🍂 **e\u{301}** [^n] &amp; ", count: 120)
        let original = try parse(
            "# 👩🏽‍💻 登录\r\n\r\n" + dense + "\n\n| 甲 | 乙 |\n|---|---|\n| `🍂` | 例[^n] |\n\n"
            + "> 📝附录\r\n\r\n[^n]: 📖\n")
        let packet = try SnapshotPacket()
        try packet.encode(original)
        for doc in [original, try packet.decode(original.source)] {
            let source = doc.source
            let starts = doc.blocks.map { source.utf16($0.source.lowerBound) }
            let mapped = doc.blocks.map { $0.mappings.map { source.utf16($0.bytes.lowerBound) } }
            var text = source.text
            text.withUTF8 { buffer in
                for offset in -1...(source.text.utf16.count + 1) {
                    let byte = source.boundary(offset, in: buffer).byte
                    let index = starts.floorIndex(offset)
                    XCTAssertEqual(doc.blocks.floorIndex(byte) { $0.source.lowerBound }, index)
                    XCTAssertEqual(
                        doc.blocks[index].mappings.floorIndex(byte) { $0.bytes.lowerBound },
                        mapped[index].floorIndex(offset))
                }
            }
        }
    }
}
