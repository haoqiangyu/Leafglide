import AppKit
import XCTest
@testable import ReaderCore
@testable import ReaderMarks
@testable import ReaderPreview
@testable import ReaderRendering

final class MarkTests: XCTestCase {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    var file: URL { folder.appendingPathComponent("Reading 100%.md") }
    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

    func parse(_ value: String) throws -> Snapshot {
        try MarkdownAdapter.parse(Source(Data(value.utf8), url: file))
    }
    func testPersistSearchMoveAndConflict() throws {
        let path = folder.appendingPathComponent("db.sqlite")
        let store = MarkStore(file: path)
        XCTAssertTrue(try store.list().isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: path.path))
        let text = "first document with a short excerpt"
        try text.write(to: file, atomically: true, encoding: .utf8)
        let stamp = Stamp(file)
        let point = try XCTUnwrap(MarkPoint(text: text as NSString, range: NSRange(location: 6, length: 8), source: false))
        let first = ReadingMark(path: file.path, point: point, title: "Test", note: "Résumé 印象")
        let other = ReadingMark(path: "/other/track.md", point: point, title: "Another")
        try store.replace(nil, with: first)
        try store.replace(nil, with: other)
        XCTAssertEqual(try MarkStore(file: path).list(path: file.path), [first])
        XCTAssertEqual(try store.list(query: "resume 印象 100%"), [first])
        XCTAssertEqual(try store.list(query: "DOCU").count, 2)
        XCTAssertEqual(try store.list(query: "track"), [other])
        XCTAssertEqual(try store.list(limit: 1).count, 1)
        var changed = first
        changed.note = "edited"
        changed.updated = changed.updated.addingTimeInterval(1)
        try store.replace(first, with: changed)
        XCTAssertThrowsError(try store.replace(first, with: nil))
        XCTAssertThrowsError(try store.replace(first, with: first))
        XCTAssertTrue(try store.list(query: "Résumé").isEmpty)
        XCTAssertEqual(try store.list(query: "edited"), [changed])
        try store.replace(changed, with: first)
        XCTAssertEqual(Stamp(file), stamp)
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), text)
        let renamed = folder.appendingPathComponent("renamed.md")
        try store.move(file, to: renamed)
        XCTAssertTrue(try store.list(path: file.path).isEmpty)
        let row = try XCTUnwrap(store.list(query: "renamed").first)
        XCTAssertEqual(row.id, first.id)
        XCTAssertEqual(row.path, renamed.path)
        try store.replace(row, with: nil)
        XCTAssertEqual(try store.list(), [other])
    }

    func testRevisionReflowAndFormatting() throws {
        let markdown = "# Hello\n\nA sentence with **the important part** near its end."
        let original = try parse(markdown)
        let quote = "the important part"
        let r = original.body.range(of: quote)
        let p = try XCTUnwrap(MarkPoint(document: original, range: r, source: false))
        XCTAssertEqual(p.resolve(original, displayingSource: false), .found(r))
        let moved = try parse("front\n\n" + markdown.replacingOccurrences(of: "**", with: ""))
        XCTAssertEqual(p.resolve(moved, displayingSource: false), .found(moved.body.range(of: quote)))
        let changed = try parse(markdown.replacingOccurrences(of: quote, with: "different"))
        XCTAssertEqual(p.resolve(changed, displayingSource: false), .missing)
        let raw = try XCTUnwrap(MarkPoint(document: original, range: (markdown as NSString).range(of: "**the important part**"), source: true))
        XCTAssertEqual(raw.resolve(original, displayingSource: false), .otherMode)
        XCTAssertEqual(raw.resolve(original, displayingSource: true), .found(raw.range))
    }

    func testClosedRenameFollowsFileButCopyStaysSeparate() throws {
        let value = "A note retained through a Finder rename."
        let store = MarkStore(file: folder.appendingPathComponent("db"))
        try value.write(to: file, atomically: true, encoding: .utf8)
        let p = try XCTUnwrap(MarkPoint(document: parse(value), range: NSRange(location: 2, length: 4), source: false))
        let m = ReadingMark(path: file.path, point: p, title: "Book")
        try store.replace(nil, with: m)
        let copy = folder.appendingPathComponent("copy.md")
        try FileManager.default.copyItem(at: file, to: copy)
        XCTAssertFalse(try store.reconnect(MarkdownAdapter.parse(FileReader.read(copy))))
        let moved = folder.appendingPathComponent("renamed.md")
        try FileManager.default.moveItem(at: file, to: moved)
        XCTAssertTrue(try store.reconnect(MarkdownAdapter.parse(FileReader.read(moved))))
        XCTAssertEqual(try store.list(path: moved.path).first?.id, m.id)
        XCTAssertTrue(try store.list(path: file.path).isEmpty)
    }

    func testRepeatedTextAndCancellation() throws {
        let source = "first chapter: same then a different sentence\n\nsecond chapter: same and another conclusion"
        let text = source as NSString
        let last = text.range(of: "same", options: .backwards)
        let p = try XCTUnwrap(MarkPoint(text: text, range: last, source: false))
        XCTAssertEqual(p.locate(in: text, unchanged: true), last)
        let moved = ("New\n" + source) as NSString
        XCTAssertEqual(p.locate(in: moved, unchanged: false), moved.range(of: "same", options: .backwards))
        XCTAssertNil(p.locate(in: (source + "\n" + source) as NSString, unchanged: false))
        XCTAssertNil(p.locate(in: "unrelated same text", unchanged: false))
        XCTAssertNil(p.locate(in: moved, unchanged: false, cancelled: { true }))
    }

    func testVerifiedRevisionPreservesSecondOccurrence() throws {
        let para = "An identical paragraph, with a repeated phrase in the middle and the same text after."
        let original = try parse(para + "\n\n" + para)
        let p = try XCTUnwrap(MarkPoint(document: original, range: original.body.range(of: "phrase", options: .backwards), source: false))
        let next = try parse("# Introduction\n\n" + para + "\n\n" + para)
        let changes = try XCTUnwrap(RevisionChanges.compare(original.source, next.source))
        XCTAssertEqual(p.resolve(next, displayingSource: false, changes: changes),
                       .found(next.body.range(of: "phrase", options: .backwards)))
        XCTAssertEqual(p.resolve(next, displayingSource: false), .missing)
        let shortened = try parse(para)
        let deleted = try XCTUnwrap(RevisionChanges.compare(original.source, shortened.source))
        XCTAssertEqual(p.resolve(shortened, displayingSource: false, changes: deleted), .missing)
    }

    func testIdenticalChaptersDoNotStealDeletedOrShiftedQuotes() throws {
        let sentence = "A paragraph with identical words before the selected point and exactly the same words that follow it."
        let text = "# Alpha\n\n" + sentence + "\n\n# Beta\n\n" + sentence
        let doc = try parse(text)
        let gone = try parse("# Alpha\n\n" + sentence + "\n\n# Beta\n\nReplacement")
        let shifted = try parse("Another paragraph.\n\n" + text)
        for source in [true, false] {
            let original = source ? text as NSString : doc.body
            let point = try XCTUnwrap(MarkPoint(document: doc, range: original.range(of: "point", options: .backwards), source: source))
            XCTAssertEqual(point.resolve(gone, displayingSource: source), .missing)
            let target = source ? shifted.source.text as NSString : shifted.body
            XCTAssertEqual(point.resolve(shifted, displayingSource: source), .found(target.range(of: "point", options: .backwards)))
        }
    }

    func testSurvivingNeighborsDisambiguateRepeatedBlocksWithinOneSection() throws {
        let repeated = "A paragraph with identical words before the selected point and exactly the same words that follow it."
        let lines = ["# Chapter", repeated, "Before it", repeated, "After it"]
        let doc = try parse(lines.joined(separator: "\n\n"))
        let p = try XCTUnwrap(MarkPoint(document: doc, range: doc.body.range(of: "point", options: .backwards), source: false))
        let moved = try parse((["Intro"] + lines).joined(separator: "\n\n"))
        XCTAssertEqual(p.resolve(moved, displayingSource: false), .found(moved.body.range(of: "point", options: .backwards)))
        let gone = try parse((lines.prefix(3) + lines.suffix(1)).joined(separator: "\n\n"))
        XCTAssertEqual(p.resolve(gone, displayingSource: false), .missing)
    }

    func testFrequentQuotesKeepUniqueContextInBatch() throws {
        let rows = (0..<600).map { "Before row \($0) 「重」 | common text | 之后的内容完全相同。" }
        let doc = try parse(rows.joined(separator: "\n\n"))
        let changed = try parse(rows.map { "added " + $0 }.joined(separator: "\n\n"))
        var points = [MarkPoint](), expected = [MarkResolution]()
        for i in stride(from: 115, to: 410, by: 33) {
            for word in ["重", "common text"] {
                let r = doc.body.range(of: word, range: doc.blocks[i].range)
                points.append(try XCTUnwrap(MarkPoint(document: doc, range: r, source: false)))
                expected.append(.found(changed.body.range(of: word, range: changed.blocks[i].range)))
            }
        }
        XCTAssertEqual(points.prefix(2).map { $0.resolve(changed, displayingSource: false) }, Array(expected.prefix(2)))
        XCTAssertEqual(MarkResolver.resolve(points, in: changed, displayingSource: false), expected)
    }

    func testHiddenDestinationAndVisibleLinkDoNotShareAnAnchor() throws {
        let text = "A [leaf](https://leaf.example/leaf) in a sentence."
        let doc = try parse(text)
        let visible = try XCTUnwrap(MarkPoint(document: doc, range: doc.body.range(of: "leaf"), source: false))
        let hidden = try XCTUnwrap(MarkPoint(document: doc, range: (text as NSString).range(of: "leaf", options: .backwards), source: true))
        XCTAssertEqual(visible.resolve(doc, displayingSource: true), .found((text as NSString).range(of: "leaf")))
        XCTAssertEqual(hidden.resolve(doc, displayingSource: false), .otherMode)
        let moved = try parse("Preface.\n\n" + text)
        XCTAssertEqual(hidden.resolve(moved, displayingSource: true),
                       .found((moved.source.text as NSString).range(of: "leaf", options: .backwards)))
    }

    func testBatchedQuoteLookupAfterEditsAndCancellation() throws {
        let paragraphs = (0..<620).map { "第 \($0) 段 👩🏾‍💻 第 \($0) 次阅读值得在这里停留片刻，关键词 index-\($0) 的内容很重要。" }
        let doc = try parse(paragraphs.joined(separator: "\n\n"))
        let moved = try parse(paragraphs.map { "前言 " + $0 }.joined(separator: "\n\n"))
        let quotes = stride(from: 2, to: paragraphs.count, by: 27).map { "index-\($0) 的内容" }
        let points = try quotes.map { text in
            try XCTUnwrap(MarkPoint(document: doc, range: doc.body.range(of: text), source: false))
        }
        let batch = MarkResolver.resolve(points, in: moved, displayingSource: false)
        XCTAssertEqual(batch, quotes.map { .found(moved.body.range(of: $0)) })
        var checks = 0
        let cancelled = MarkResolver.resolve(points, in: moved, displayingSource: false) {
            checks += 1
            return checks > 2 * points.count + 3
        }
        XCTAssertTrue(cancelled.isEmpty)
    }

    func testSparseStreamRelocationIsBoundedAndRejectsTies() throws {
        let text: NSString = "这本书有一个很难忘的小故事。👩🏾‍💻 独特的文字也可能出现在下一个分段里。"
        let page = 950_000
        let range = text.range(of: "独特的文字")
        let p = try XCTUnwrap(MarkPoint(text: text, range: range, source: true, page: page, stamp: "before"))
        var next = p
        next.page = page + 1
        let fresh = StreamMarkResolver.resolve([p], source: true, revision: "before", pageCount: 1_000_000) { _ in
            XCTFail("An unchanged file must not be read")
            return ""
        }
        XCTAssertEqual(fresh.first?.page, page)
        XCTAssertEqual(fresh.first?.resolution, .found(range))
        let shifted = ("Inserted text. " + (text as String)) as NSString
        var reads = [Int]()
        let moved = StreamMarkResolver.resolve([p, next], source: true, revision: "after", pageCount: 1_000_000) { i in
            reads.append(i)
            return i == page + 1 ? shifted : "Something else"
        }
        XCTAssertEqual(reads, [page - 1, page, page + 1, page + 2])
        XCTAssertEqual(moved.map(\.page), [page + 1, page + 1])
        XCTAssertEqual(moved.first?.resolution, .found(shifted.range(of: "独特的文字")))
        let tied = StreamMarkResolver.resolve([p], source: true, revision: "after", pageCount: 1_000_000) { _ in text }
        XCTAssertEqual(tied.first?.resolution, .missing)
        let incomplete = StreamMarkResolver.resolve([p], source: true, revision: "after", pageCount: 1_000_000) { index in
            if index == page - 1 { throw Failure.encoding }
            return index == page ? text : "Unrelated"
        }
        XCTAssertEqual(incomplete.first?.resolution, .missing)
        let shorter = StreamMarkResolver.resolve([p], source: true, revision: "after", pageCount: page) { _ in text }
        XCTAssertEqual(shorter.first?.page, page - 1)
        let cancelled = StreamMarkResolver.resolve([p], source: true, revision: "after", pageCount: page,
                                                   cancelled: { true }) { _ in XCTFail(); return text }
        XCTAssertTrue(cancelled.isEmpty)
    }

    @MainActor func testRailRemainsFixedAndReleasesForTabReuse() throws {
        _ = NSApplication.shared
        let view = ReadingView(frame: NSRect(x: 0, y: 0, width: 760, height: 600))
        let doc = try parse(String(repeating: "Quiet paragraph.\n\n", count: 500))
        view.bindMarks { _, _, _ in }
        view.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        let rail = try XCTUnwrap(view.markRail)
        let rect = rail.frame
        XCTAssertTrue(rail.subviews.isEmpty)
        view.jump(to: doc.body.length / 2)
        XCTAssertEqual(rail.frame, rect)
        XCTAssertTrue(rail.subviews.isEmpty)
        view.closeDocument()
        XCTAssertNil(rail.superview)
        XCTAssertFalse(rail.hasContent)
    }

    func testEmojiAndExport() throws {
        let emoji = "👩🏾‍💻"
        let text = "Hi " + emoji + " there"
        let p = try XCTUnwrap(MarkPoint(text: text as NSString, range: NSRange(location: 4, length: 1), source: false))
        XCTAssertEqual(p.quote, emoji)
        XCTAssertNil(MarkPoint(text: "a", range: NSRange(location: NSNotFound, length: 1), source: true))
        XCTAssertNil(MarkPoint(text: "  ", range: NSRange(location: 0, length: 2), source: false))
        let m = ReadingMark(path: file.path, point: p, title: "Details", note: "A\n\u{60}\u{60}\u{60}\nB")
        let export = ReadingMark.markdown([m])
        XCTAssertTrue(export.contains(emoji))
        XCTAssertTrue(export.contains("Details"))
        XCTAssertTrue(export.contains(String(repeating: "\u{60}", count: 4)))
        XCTAssertFalse(export.contains(folder.path))
    }

    @MainActor func testNoteMenuForMixedFormattingAndParagraphBoundaries() throws {
        _ = NSApplication.shared
        let view = ReadingView(frame: NSRect(x: 0, y: 0, width: 790, height: 600))
        let win = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: false)
        win.contentView = view.scrollView
        defer { view.closeDocument(); win.contentView = nil }
        var added: MarkHit?
        var invalid = false
        view.bindMarks { event, _, _ in
            if case .annotate(let hit) = event { added = hit }
            if case .invalidSelection = event { invalid = true }
        }
        let text = """
        ## 3.1 总体状态与触发时序

        该应用 **从本地加载配置**，查看 `example.org` 的信息。\(String(repeating: "加粗和行内代码混排后折行。", count: 6))**下一步**。

        选区跨到第二段，保留段落分隔。

        ```mermaid
        graph LR
        A --> B
        ```
        """
        let doc = try parse(text)
        view.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        let start = doc.body.range(of: "该应用").location
        let run = try XCTUnwrap(view.tiles[view.model.index(start)]?.texts.first)
        let box = run.rect(at: start)
        let p = NSPoint(x: box.midX, y: box.midY)
        let title = ReadingStyle().language.text("添加批注", "Add note")
        for end in ["example.org", "下一步", "第二段"] {
            let last = NSMaxRange(doc.body.range(of: end))
            let expected = NSRange(location: start, length: last - start)
            view.base = last
            view.focus = start - 1
            view.changedSelection()
            let original = view.selection
            XCTAssertEqual(view.noteHit?.range, expected)
            let menu = try XCTUnwrap(run.contextMenu(at: p))
            let i = try XCTUnwrap(menu.items.firstIndex(where: { $0.title == title }))
            added = nil
            menu.performActionForItem(at: i)
            let hit = try XCTUnwrap(added)
            XCTAssertEqual(hit.range, expected)
            let point = try XCTUnwrap(MarkPoint(document: doc, range: hit.range, source: false))
            XCTAssertEqual(point.quote, doc.body.substring(with: expected))
            XCTAssertEqual(point.resolve(doc, displayingSource: false), .found(expected))
            let moved = try parse("新增开头。\n\n" + text)
            XCTAssertEqual(point.resolve(moved, displayingSource: false), .found(moved.body.range(of: point.quote)))
            view.visitMark(expected)
            let rects = try XCTUnwrap(view.markRail?.flashRects)
            XCTAssertFalse(rects.isEmpty)
            for (a, b) in zip(rects, rects.dropFirst()) { XCTAssertNotEqual(a, b) }
            XCTAssertEqual(view.selection, original)
        }
        view.base = start - 1
        view.focus = start
        let menu = try XCTUnwrap(run.contextMenu(at: p))
        menu.performActionForItem(at: try XCTUnwrap(menu.items.firstIndex(where: { $0.title == title })))
        XCTAssertTrue(invalid)
        XCTAssertNil(("ab\u{fffc}cd" as NSString).markRange(NSRange(location: 0, length: 5)))
        XCTAssertNil((String(repeating: "字", count: 4097) as NSString).markRange(NSRange(location: 0, length: 4097)))
    }

    @MainActor func testVisitMarkHighlightsQuoteAfterDistantJumpWithoutChangingSelection() throws {
        _ = NSApplication.shared
        let view = ReadingView(frame: NSRect(x: 0, y: 0, width: 820, height: 600))
        let win = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: false)
        win.contentView = view.scrollView
        defer { view.closeDocument(); win.contentView = nil }
        view.bindMarks { _, _, _ in }
        let doc = try parse((0..<500).map { "第\($0)段标记测试，正文部分。" }.joined(separator: "\n\n"))
        for source in [false, true] {
            view.show(doc, source: source, style: ReadingStyle(), anchor: nil)
            let rail = try XCTUnwrap(view.markRail)
            let text = try XCTUnwrap(view.coordinates?.text)
            let original = text.range(of: "第0段")
            view.base = original.location
            view.focus = NSMaxRange(original)
            view.changedSelection()
            view.setMarks([], hidden: true)
            for index in [320, 498, 8, 320] {
                let target = text.range(of: "第\(index)段")
                view.visitMark(target)
                XCTAssertEqual(view.selection, original)
                XCTAssertEqual(rail.flash?.range, target)
                let r = try XCTUnwrap(rail.flashRects.first)
                XCTAssertTrue(rail.bounds.contains(r))
                let run = try XCTUnwrap(view.tiles[view.model.index(target.location)]?.texts.first)
                var expected = [NSRect]()
                run.segments(target) { expected.append(run.convert($0, to: rail)) }
                XCTAssertEqual(rail.flashRects, expected)
            }
            rail.clearHighlight()
            XCTAssertFalse(rail.hasContent)
        }
    }

    @MainActor func testCodeBookmarkStartAcrossLongSoftWrapsAndUnicodeBreaks() throws {
        _ = NSApplication.shared
        let view = ReadingView(frame: NSRect(x: 0, y: 0, width: 850, height: 600))
        let panel = NSPanel(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: false)
        panel.contentView = view.scrollView
        defer { view.closeDocument(); panel.contentView = nil }
        view.bindMarks { _, _, _ in }
        let code = "first\n" + String(repeating: "a", count: 1 << 20) + "\u{2028}标记" +
            String(repeating: "😀", count: 1600) + "\nlast"
        let doc = try parse("# Title\n\n~~~text\n" + code + "\n~~~")
        view.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        let body = doc.body
        let start = NSMaxRange(body.range(of: "first\n"))
        let next = body.range(of: "标记").location
        let last = body.range(of: "last").location
        for offset in [start, start + 780, next - 2, next, next + 2000, last - 2, last] {
            let piece = view.model.pieces[view.model.index(offset)]
            XCTAssertEqual(piece.row, 0)
            XCTAssertEqual(view.bookmarkHit(at: offset)?.range.location, offset < next ? start : offset < last ? next : last)
        }
        XCTAssertEqual(view.model.pieces[view.model.index(next - 2)].codeLineStart, start)
        XCTAssertEqual(view.model.pieces[view.model.index(last - 2)].codeLineStart, next)
    }

    @MainActor func testMarginInkDoesNotReflowCopyOrStealHits() throws {
        _ = NSApplication.shared
        let view = ReadingView(frame: NSRect(x: 0, y: 0, width: 820, height: 690))
        let win = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: false)
        win.contentView = view.scrollView
        defer { view.closeDocument(); win.contentView = nil }
        var actions = 0
        view.bindMarks { _, _, _ in actions += 1 }
        let doc = try parse("# Note\n\nRead this sentence.\n\n" + String(repeating: "more paragraphs\n\n", count: 80))
        view.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        let initial = view.page.frame, range = doc.body.range(of: "this")
        let item = MarkInk(UUID(), range, note: true)
        view.setMarks([item], hidden: false)
        let rail = try XCTUnwrap(view.markRail)
        XCTAssertEqual(view.page.frame, initial)
        XCTAssertNil(rail.hitTest(NSPoint(x: 120, y: 55)))
        let b = try XCTUnwrap(rail.subviews.first as? NSButton)
        b.performClick(nil)
        XCTAssertEqual(actions, 1)
        view.base = range.location
        view.focus = NSMaxRange(range)
        view.changedSelection()
        XCTAssertEqual(view.selectedText, "this")
        XCTAssertEqual(view.noteHit?.range, range)
        view.cancelSelection()
        view.setMarks([item], hidden: true)
        XCTAssertTrue(rail.subviews.isEmpty)
        XCTAssertEqual(view.page.frame, initial)
        XCTAssertEqual(view.viewport.minY, 0)
        view.setMarks([item], hidden: false)
        XCTAssertTrue(rail.hasContent)
        view.show(try parse(""), source: false, style: ReadingStyle(), anchor: nil)
        XCTAssertFalse(rail.hasContent)
        XCTAssertFalse(rail.hasInk)
    }

    @MainActor func testIndexFindsOverlappingLongNotes() {
        let rail = MarkRail()
        let long = MarkInk(UUID(), NSRange(location: 0, length: 4000), note: true)
        rail.set([long] + (0..<10000).map { MarkInk(UUID(), NSRange(location: $0, length: 1), note: true) })
        var ids = [UUID]()
        rail.intersect(NSRange(location: 2345, length: 2)) { ids.append($0.id) }
        XCTAssertTrue(ids.contains(long.id))
        XCTAssertEqual(ids.count, 3)
    }

    func testChangedFileActuallyMovesToNextSliceInBothModes() throws {
        let step = PreviewSlice.strideBytes
        let index = (35 << 20) / step
        let excerpt = "A uniquely placed **火山岩** specimen belongs in this paragraph."
        // Keep every queried slice in valid UTF-8, away from the zero-filled sparse region.
        let margin = String(repeating: "surrounding line\n\n", count: 5400)
        let contents = Data((margin + excerpt + "\n\n" + margin).utf8)
        func write(_ page: Int) throws -> Stamp {
            XCTAssertTrue(FileManager.default.createFile(atPath: file.path, contents: nil))
            let handle = try FileHandle(forWritingTo: file)
            try handle.truncate(atOffset: UInt64(36 << 20))
            try handle.seek(toOffset: UInt64(page * step + step / 2 - margin.utf8.count))
            try handle.write(contentsOf: contents)
            try handle.close()
            return try XCTUnwrap(Stamp(file))
        }
        let old = try write(index)
        let points = try [true, false].map { raw in
            let input = StreamText(url: file, stamp: old, language: .english, raw: raw)
            let text = try input.text(PreviewSlice.read(file, index: index), op: BlockOperation()) as NSString
            return try XCTUnwrap(MarkPoint(text: text, range: text.range(of: "火山岩"), source: raw, page: index,
                                           stamp: input.markRevision))
        }
        let fresh = try write(index + 1)
        XCTAssertNotEqual(old.markRevision, fresh.markRevision)
        for point in points {
            let input = StreamText(url: file, stamp: fresh, language: .english, raw: point.source)
            var reads = 0
            let results = StreamMarkResolver.resolve([point], source: point.source, revision: input.markRevision,
                                                     pageCount: PreviewSlice.sliceCount(bytes: 36 << 20)) { page in
                reads += 1
                let slice = try PreviewSlice.read(self.file, index: page, matching: fresh)
                return try input.text(slice, op: BlockOperation()) as NSString
            }
            XCTAssertEqual(reads, 3)
            XCTAssertEqual(results.first?.page, index + 1)
            let destination = try input.text(PreviewSlice.read(file, index: index + 1), op: BlockOperation()) as NSString
            XCTAssertEqual(results.first?.resolution, .found(destination.range(of: "火山岩")))
        }
    }

    func testDistantStreamRecoveryBatchesAndVerifiesRenderedText() throws {
        let filler = String(repeating: "Unrelated content for the other sections.\n\n", count: 9400)
        let lines = (0..<10).map { "前文第 \($0) 行带有一点背景。火**山岩\($0)**和陨石需要仔细分辨。后面的内容也很重要。" }
        let block = lines.joined(separator: "\n\n")
        try (filler + block + "\n\n" + filler).write(to: file, atomically: true, encoding: .utf8)
        let stamp = try XCTUnwrap(Stamp(file))
        for raw in [false, true] {
            let input = StreamText(url: file, stamp: stamp, language: .english, raw: raw)
            let original = (raw ? block : block.replacingOccurrences(of: "**", with: "")) as NSString
            let points = try lines.indices.map { i in
                let quote = raw ? "火**山岩\(i)**和陨石" : "火山岩\(i)和陨石"
                return try XCTUnwrap(MarkPoint(text: original, range: original.range(of: quote), source: raw,
                                               page: i == 0 ? 800 : 0, stamp: "before"))
            }
            var pages = [Int: NSString]()
            let results = try StreamMarkResolver.recover(points, url: file, stamp: stamp, cancelled: { false }) { slice in
                XCTAssertNil(pages[slice.index])
                let text = try input.text(slice, op: BlockOperation()) as NSString
                pages[slice.index] = text
                return text
            }
            XCTAssertLessThanOrEqual(pages.count, 2)
            XCTAssertEqual(results.count, points.count)
            for (hit, point) in zip(results, points) {
                let page = try XCTUnwrap(hit.page)
                XCTAssertGreaterThan(page, 10)
                let text = try XCTUnwrap(pages[page])
                XCTAssertEqual(hit.resolution, .found(text.range(of: point.quote)))
            }
        }
    }

    func testDistantRecoveryRejectsAmbiguityCancellationAndFileChanges() throws {
        let repeated = "Leading words for this sentence and a distinctive quote followed by the same ending each time."
        let filler = String(repeating: "Other material.\n\n", count: 4500)
        try (repeated + "\n\n" + filler + repeated).write(to: file, atomically: true, encoding: .utf8)
        let point = try XCTUnwrap(MarkPoint(text: repeated as NSString, range: (repeated as NSString).range(of: "distinctive quote"),
                                            source: true, page: 10, stamp: "older"))
        let stamp = try XCTUnwrap(Stamp(file))
        let tied = try StreamMarkResolver.recover([point], url: file, stamp: stamp, cancelled: { false }) { $0.raw as NSString }
        XCTAssertEqual(tied.first?.resolution, .missing)
        var visited = 0
        XCTAssertThrowsError(try StreamMarkResolver.recover([point], url: file, stamp: stamp, cancelled: { visited >= 2 },
            beforeSlice: { visited += 1 }, render: { $0.raw as NSString })) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertEqual(visited, 2)
        try (filler + repeated).write(to: file, atomically: true, encoding: .utf8)
        XCTAssertThrowsError(try StreamMarkResolver.recover([point], url: file, stamp: stamp, cancelled: { false }) { $0.raw as NSString })
    }

    func testDistantLocationCacheCannotOverwriteEditsOrUndo() throws {
        let db = folder.appendingPathComponent("marks.db")
        let store = MarkStore(file: db)
        let point = try XCTUnwrap(MarkPoint(text: "sample", range: NSRange(location: 0, length: 6),
                                            source: true, page: 1, stamp: "older"))
        let mark = ReadingMark(path: file.path, point: point, title: "Example", note: "Important")
        try store.replace(nil, with: mark)
        let hit = StreamLocation(page: 22, resolution: .found(NSRange(location: 72, length: 6)))
        try store.cacheLocations([(mark, hit)], revision: "v2")
        let restored = try MarkStore(file: db).streamLocations(path: file.path, revision: "v2")
        XCTAssertEqual(restored[mark.id]?.page, 22)
        XCTAssertEqual(restored[mark.id]?.resolution, hit.resolution)
        XCTAssertTrue(try store.streamLocations(path: file.path, revision: "v3").isEmpty)
        var changed = mark
        changed.updated = mark.updated.addingTimeInterval(1)
        changed.note = "Changed"
        try store.replace(mark, with: changed)
        try store.cacheLocations([(mark, hit)], revision: "v2")
        XCTAssertTrue(try store.streamLocations(path: file.path, revision: "v2").isEmpty)
        XCTAssertEqual(try store.list(), [changed])
        try store.cacheLocations([(changed, StreamLocation())], revision: "v2")
        XCTAssertEqual(try store.streamLocations(path: file.path, revision: "v2")[mark.id]?.resolution, .missing)
        try store.replace(changed, with: nil)
        try store.replace(nil, with: changed)
        XCTAssertTrue(try store.streamLocations(path: file.path, revision: "v2").isEmpty)
    }

    func testShortDistantQuoteWithOneLongSurvivingContext() throws {
        let old: NSString = "旧段落已经不在原来的位置了。火山岩标本九号和其他矿物材料，来自野外考察期间的地质采集记录。"
        let p = try XCTUnwrap(MarkPoint(text: old, range: old.range(of: "火山岩标本九号"), source: true, page: 0, stamp: "old"))
        let moved = "新的开头。火山岩标本九号和其他矿物材料，来自野外考察期间的地质采集记录。"
        try (String(repeating: "Sample.\n\n", count: 27000) + moved).write(to: file, atomically: true, encoding: .utf8)
        let hit = try StreamMarkResolver.recover([p], url: file, stamp: XCTUnwrap(Stamp(file)), cancelled: { false }) {
            $0.raw as NSString
        }
        XCTAssertGreaterThan(try XCTUnwrap(hit.first?.page), 5)
    }

    @MainActor func testStreamNoteClickAndBookmarkGeometry() throws {
        _ = NSApplication.shared
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 880, height: 640),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        let markdown = "# Big title\n\nA sentence you can annotate.\n\n" + String(repeating: "Another sentence.\n\n", count: 2000)
        try markdown.write(to: file, atomically: true, encoding: .utf8)
        let viewer = LeafglidePreview()
        panel.contentView = viewer.view
        defer { panel.contentView = nil }
        let page = try LeafglidePreview.prepareStream(file, bytes: markdown.utf8.count, progress: 0, source: false,
                                                     language: .english, op: BlockOperation(), width: 820)
        viewer.display(page, url: file, language: .english)
        var opened = [UUID]()
        var annotated: MarkHit?
        viewer.bindMarks(.english) { action, _, _ in
            if case .preview(let ids) = action { opened += ids }
            if case .annotate(let hit) = action { annotated = hit }
        }
        let flow = try XCTUnwrap(viewer.stream)
        let view = try XCTUnwrap(flow.views[0])
        let rail = try XCTUnwrap(flow.markRail)
        let book = view.markText.range(of: "Big title")
        let range = view.markText.range(of: "annotate")
        let note = MarkInk(UUID(), range, note: true)
        func event(_ type: NSEvent.EventType, at p: NSPoint, clicks: Int = 1) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(with: type, location: rail.convert(p, to: nil), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                context: nil, eventNumber: 0, clickCount: clicks, pressure: 1))
        }
        var title = NSRect.zero
        view.markRects(book, in: rail) { title = $0 }
        rail.mouseMoved(with: try event(.mouseMoved, at: NSPoint(x: 15, y: title.midY)))
        let preview = try XCTUnwrap(rail.subviews.first?.frame)
        XCTAssertEqual(preview.midY, title.midY, accuracy: 1)
        viewer.setMarks([0: [MarkInk(UUID(), book, note: false), note]], hidden: false)
        XCTAssertEqual(rail.subviews.first(where: { $0.identifier?.rawValue == "bookmark.fill" })?.frame, preview)
        var rect = NSRect.zero
        view.markRects(range, in: rail) { rect = $0 }
        let p = NSPoint(x: rect.midX, y: rect.midY)
        let release = try event(.leftMouseUp, at: p)
        NSApp.postEvent(release, atStart: true)
        view.mouseDown(with: try event(.leftMouseDown, at: p))
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.22))
        XCTAssertEqual(opened, [note.id])
        func selectWord() throws {
            NSApp.postEvent(try event(.leftMouseUp, at: p, clicks: 2), atStart: true)
            view.mouseDown(with: try event(.leftMouseDown, at: p, clicks: 2))
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.14))
            XCTAssertEqual(viewer.selectedMark?.range, range)
        }
        try selectWord()
        let bar = try XCTUnwrap(rail.selectionToolbar)
        XCTAssertFalse(bar.isHidden)
        let button = try XCTUnwrap(bar.subviews.compactMap { $0 as? NSButton }
            .first { $0.tag == SelectionToolbar.Action.note.rawValue })
        button.performClick(nil)
        XCTAssertEqual(annotated?.range, range)
        XCTAssertEqual(annotated?.page, 0)
        XCTAssertNil(rail.selectionToolbar)
        try selectWord()
        XCTAssertNotNil(rail.selectionToolbar)
        viewer.setSelectionToolbarEnabled(false)
        XCTAssertNil(rail.selectionToolbar)
        try selectWord()
        XCTAssertNil(rail.selectionToolbar)
        XCTAssertEqual(opened, [note.id])
    }

    @MainActor func testLargeFilePageAndLogicalOffset() throws {
        _ = NSApplication.shared
        let start = "# Start\n\n" + String(repeating: "Sample paragraph, hello.\n\n", count: 1450)
        let handle = FileManager.default
        XCTAssertTrue(handle.createFile(atPath: file.path, contents: Data(start.utf8)))
        let writer = try FileHandle(forWritingTo: file)
        try writer.truncate(atOffset: UInt64(36 << 20))
        try writer.seek(toOffset: UInt64(35 << 20))
        let prefix = String(repeating: "another line\n\n", count: 2000)
        try writer.write(contentsOf: Data((prefix + "\n\n**Needle** is here.\n\n" + prefix).utf8))
        try writer.close()
        let index = ((35 << 20) + prefix.utf8.count) / PreviewSlice.strideBytes
        for source in [true, false] {
            let viewer = LeafglidePreview()
            let page = try LeafglidePreview.prepareStream(file, bytes: 36 << 20, progress: 0, source: source,
                                                         language: .english, op: BlockOperation(), width: 720)
            viewer.display(page, url: file, language: .english)
            let flow = try XCTUnwrap(viewer.stream)
            XCTAssertNil(flow.markRail)
            viewer.bindMarks(.english) { _, _, _ in }
            let input = StreamText(url: file, stamp: try XCTUnwrap(page.stamp), language: .english, raw: source)
            let body = try input.text(PreviewSlice.read(file, index: index), op: BlockOperation()) as NSString
            let range = body.range(of: "Needle")
            XCTAssertNotEqual(range.location, NSNotFound)
            let rail = try XCTUnwrap(flow.markRail)
            let frame = rail.frame
            let marks = [MarkInk(UUID(), range, note: true)] + (0..<2000).map {
                MarkInk(UUID(), NSRange(location: $0, length: 1), note: false)
            }
            viewer.setMarks([index: marks], hidden: false)
            viewer.visitMark(page: index, range: range)
            let deadline = Date(timeIntervalSinceNow: 4)
            while flow.pending != nil && Date() < deadline { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01)) }
            let view = try XCTUnwrap(flow.views[index])
            XCTAssertEqual(rail.flash?.page, index)
            XCTAssertEqual(rail.flash?.range, range)
            XCTAssertFalse(rail.flashRects.isEmpty)
            XCTAssertEqual(view.markText.substring(with: range), "Needle")
            XCTAssertTrue(NSLocationInRange(range.location, view.visibleMarkRange))
            XCTAssertLessThan(view.visibleMarkRange.length, body.length / 2)
            XCTAssertNotNil(viewer.streamBookmark)
            XCTAssertLessThan(view.cachedMarkRects.count, 100)
            let displayed = (view.string as NSString).range(of: "Needle")
            view.setSelectedRange(displayed)
            XCTAssertEqual(viewer.selectedMark?.range, range)
            XCTAssertEqual(viewer.selectedMark?.page, index)
            XCTAssertNotNil(viewer.streamBookmark?.byte)
            XCTAssertTrue(rail.hasContent)
            XCTAssertEqual(rail.frame, frame)
            XCTAssertTrue(view.markText === view.markText)
            XCTAssertTrue(rail.superview === flow.enclosingScrollView)
            viewer.setMarks([index: marks], hidden: true)
            XCTAssertFalse(rail.hasContent)
            XCTAssertEqual(viewer.selectedMark?.range, range)
            XCTAssertEqual(view.original(displayed), "Needle")
            XCTAssertLessThanOrEqual(flow.views.count, 3)
        }
    }
}
