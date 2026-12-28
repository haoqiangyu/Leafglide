import AppKit
import ReaderCore
import XCTest
@testable import ReaderPreview

final class StreamFeatureTests: XCTestCase {
    private func fixture(_ text: String, raw: Bool = false, _ body: (StreamText) throws -> Void) throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".md")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data(text.utf8).write(to: url)
        try body(StreamText(url: url, stamp: XCTUnwrap(Stamp(url)), language: .english, raw: raw))
    }

    private func matches(_ input: StreamText, _ query: String, exact: Bool = false) throws -> StreamMatches {
        let result = StreamMatches()
        var progress = 0
        try input.search(query, exact: exact, op: BlockOperation()) { batch, percent in
            XCTAssertGreaterThanOrEqual(percent, progress)
            progress = percent
            result.append(batch)
        }
        XCTAssertEqual(progress, 100)
        return result
    }

    func testAcrossCutsAndDenseIrregularResults() throws {
        let step = PreviewSlice.strideBytes
        let source = String(repeating: "a", count: step - 3) + "中👩🏽‍💻汉字" + String(repeating: "aaaaabb", count: 16000)
        try fixture(source, raw: true) { input in
            let hit = try matches(input, "中👩🏽‍💻汉字")
            XCTAssertEqual(hit.count, 1)
            XCTAssertEqual(hit[0].page, 0)
            XCTAssertEqual(hit.highlight(0, on: 0)?.length, 1)
            XCTAssertEqual(hit.highlight(0, on: 1)?.length, "👩🏽‍💻汉字".utf16.count)
            let excerpt = try input.excerpt(hit[0], section: "", op: BlockOperation())
            XCTAssertEqual(excerpt.match, "中👩🏽‍💻汉字")
            var starts = [0]
            try PreviewSlice.scan(input.url, matching: input.stamp, cancelled: { false }) {
                starts.append(starts.last! + $0.raw.utf16.count)
            }
            for query in ["a", "aaa", "bba", "aaaaabb", "missing"] {
                let expected = Search.matches(in: source as NSString, query: query)
                let found = try matches(input, query)
                XCTAssertEqual(found.count, expected.count)
                guard found.count == expected.count else { continue }
                for i in expected.indices {
                    let hit = found[i]
                    XCTAssertEqual(starts[hit.page] + hit.range.location, expected[i].location)
                    XCTAssertEqual(hit.range.length, expected[i].length)
                    if i.isMultiple(of: 250) { XCTAssertEqual(found.nearest(page: hit.page, offset: hit.range.location), i) }
                }
            }
        }
    }

    func testOutlineIgnoresFencesAcrossCutsAndTracksActualPages() throws {
        let source = "\u{feff}---\r\ntitle: YAML\r\n# ignored\r\n---\r\n# 第一章 ##\r\n\r\n```md\n"
            + String(repeating: "# code\n\n", count: 8500)
            + "\n```\n\n  ## **Child**\n\n<!--\n# hidden\n-->\n\n第二章\n===\n\n~~~\n# ignored\n~~~\n"
        try fixture(source) { input in
            var index = StreamOutline()
            try StreamOutline.scan(input.url, stamp: input.stamp, cancelled: { false }) { index.append($0) }
            XCTAssertEqual(index.headings.map(\.title), ["第一章", "Child", "第二章"])
            XCTAssertEqual(index.headings.map(\.level), [1, 2, 1])
            for (i, heading) in index.headings.enumerated() {
                let slice = try PreviewSlice.read(input.url, index: index.pages[i])
                XCTAssertTrue(slice.range.contains(heading.block))
            }
            let outline = HeadingOutline(stream: index.headings, folded: [index.headings[0].id])
            XCTAssertEqual(outline.count, 2)
            XCTAssertEqual(outline.row(forHeading: 1), 0)
        }
    }

    func testReadingAndRawCopySearchAndExport() throws {
        let source = String(repeating: "# **Chapter**\n\n[Visible](https://example.org) 中文\n\n", count: 1200)
        for raw in [false, true] {
            try fixture("\u{feff}" + source, raw: raw) { input in
                let op = BlockOperation()
                var output = Data()
                try input.write(op: op, progress: { _ in }) { output.append($0) }
                if raw { XCTAssertEqual(output, Data(source.utf8)) }
                let text = String(decoding: output, as: UTF8.self)
                XCTAssertEqual(text.contains("**Chapter**"), raw)
                XCTAssertEqual(try matches(input, "visible").count, 1200)
                XCTAssertEqual(try matches(input, "visible", exact: true).count, 0)
                XCTAssertEqual(try matches(input, "example.org").count, raw ? 1200 : 0)
                let url = input.url.appendingPathExtension("txt")
                defer { try? FileManager.default.removeItem(at: url) }
                try Data("old".utf8).write(to: url)
                try input.save(to: url, op: op, progress: { _ in })
                XCTAssertEqual(try Data(contentsOf: url), output)
                XCTAssertThrowsError(try input.save(to: input.url, op: op, progress: { _ in }))
            }
        }
    }

    func testCancelOrChangedFileNeverPublishesPartialExport() throws {
        try fixture(String(repeating: "123\n", count: 50000), raw: true) { input in
            let url = input.url.appendingPathExtension("txt")
            defer { try? FileManager.default.removeItem(at: url) }
            let old = Data("old".utf8)
            try old.write(to: url)
            let op = BlockOperation()
            XCTAssertThrowsError(try input.save(to: url, op: op, progress: { _ in op.cancel() }))
            XCTAssertEqual(try Data(contentsOf: url), old)
            XCTAssertThrowsError(try input.save(to: url, op: BlockOperation(), progress: { _ in
                try? old.write(to: input.url, options: .atomic)
            }))
            XCTAssertEqual(try Data(contentsOf: url), old)
            XCTAssertThrowsError(try matches(input, "123"))
        }
    }

    @MainActor func testOffscreenJumpHighlightAndSelectAll() throws {
        _ = NSApplication.shared
        let source = String(repeating: "正文 content αβ\n\n", count: 6200)
            + "## 目标标题\n\n**Needle**\n\n" + String(repeating: "more\n\n", count: 900)
        for raw in [true, false] {
            try fixture(source, raw: raw) { input in
                let viewer = LeafglidePreview()
                let page = try LeafglidePreview.prepareStream(input.url, bytes: source.utf8.count, progress: 0,
                    source: raw, language: .english, op: BlockOperation(), width: 720)
                viewer.display(page, url: input.url, language: .english)
                let flow = try XCTUnwrap(viewer.stream)
                let hits = try matches(input, "Needle")
                XCTAssertEqual(hits.count, 1)
                viewer.show(hits, index: 0, jump: true)
                let deadline = Date(timeIntervalSinceNow: 5)
                while flow.pending != nil && Date() < deadline { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.005)) }
                XCTAssertEqual(flow.index, hits[0].page)
                let view = try XCTUnwrap(flow.views[flow.index])
                let mark = try XCTUnwrap(view.markedResult)
                let layout = try XCTUnwrap(view.textLayoutManager)
                let offset = layout.offset(from: layout.documentRange.location, to: mark.location)
                XCTAssertEqual((view.string as NSString).substring(with: NSRange(location: offset, length: 6)), "Needle")
                let y = view.lineY(offset) + view.frame.minY
                XCTAssertTrue(flow.visibleRect.minY...flow.visibleRect.maxY ~= y)
                viewer.show(nil, index: -1, jump: false)
                XCTAssertNil(view.markedResult)
                var outline = StreamOutline()
                try StreamOutline.scan(input.url, stamp: input.stamp, cancelled: { false }) { outline.append($0) }
                let heading = try XCTUnwrap(outline.headings.first)
                viewer.visit(page: outline.pages[0], byte: heading.block)
                let line = (view.string as NSString).range(of: "目标标题")
                XCTAssertNotEqual(line.location, NSNotFound)
                let titleY = view.lineY(line.location) + view.frame.minY
                XCTAssertEqual(titleY - flow.visibleRect.minY, 8, accuracy: 1, "raw=\(raw)")
                XCTAssertNotNil(viewer.visibleByte)
                var copied = false
                viewer.bindCopy { copied = true }
                view.selectAll(nil)
                view.copy(nil)
                XCTAssertTrue(copied)
                XCTAssertTrue(viewer.clearDocumentSelection())
                XCTAssertFalse(flow.entire)
                viewer.viewWillDisappear()
            }
        }
    }
}

extension StreamFeatureTests {
    func testOutlineCacheStoresOnlyLocationsAndRejectsReplacement() throws {
        try fixture("---\n# Hello\n\nTitle\n===\n\n## 子标题\n") { input in
            let cache = input.url.appendingPathExtension("index")
            defer { try? FileManager.default.removeItem(at: cache) }
            func scan() throws -> [String] {
                var titles = [String]()
                try StreamOutline.scan(input.url, stamp: XCTUnwrap(Stamp(input.url)), cache: cache, cancelled: { false }) {
                    titles += $0.headings.map(\.title)
                }
                return titles
            }
            let titles = ["Hello", "Title", "子标题"]
            XCTAssertEqual(try scan(), titles)
            let path = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: cache, includingPropertiesForKeys: nil).first)
            let data = try Data(contentsOf: path)
            XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("Hello"))
            XCTAssertEqual(try scan(), titles)
            try Data("invalid".utf8).write(to: path)
            XCTAssertEqual(try scan(), titles)
            try Data("# New\n".utf8).write(to: input.url, options: .atomic)
            XCTAssertEqual(try scan(), ["New"])
        }
    }

    func testCancellationStopsSearchAndOutline() throws {
        try fixture(String(repeating: "## Header\n\nText\n\n", count: 12000)) { input in
            let op = BlockOperation()
            XCTAssertThrowsError(try input.search("Text", exact: false, op: op) { _, _ in op.cancel() }) {
                XCTAssertTrue($0 is CancellationError)
            }
            var stop = false
            XCTAssertThrowsError(try StreamOutline.scan(input.url, stamp: input.stamp, cancelled: { stop }) { _ in
                stop = true
            }) { XCTAssertTrue($0 is CancellationError) }
        }
    }

    func testActualOversizeFileThroughFinalByte() throws {
        let row = String(repeating: "a", count: 4094) + "\n\n"
        let source = "# Beginning\n\n" + String(repeating: row, count: FileReader.snapshotBudget / 4096)
            + "\n## End\n\n**final中文**\n"
        try fixture(source) { input in
            XCTAssertThrowsError(try FileReader.read(input.url)) { error in
                guard case Failure.tooLarge = error else { return XCTFail() }
            }
            var outline = StreamOutline()
            try StreamOutline.scan(input.url, stamp: input.stamp, cancelled: { false }) { outline.append($0) }
            XCTAssertEqual(outline.headings.map(\.title), ["Beginning", "End"])
            let found = try matches(input, "final中文")
            XCTAssertEqual(found.count, 1)
            XCTAssertEqual(found[0].page, outline.pages.last)
            let raw = StreamText(url: input.url, stamp: input.stamp, language: .english, raw: true)
            var size = 0
            try raw.write(op: BlockOperation(), progress: { _ in }) { size += $0.count }
            XCTAssertEqual(size, source.utf8.count)
        }
    }
}
