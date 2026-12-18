import AppKit
import ReaderCore
import XCTest

@testable import ReaderRendering

final class RenderingTests: XCTestCase {
    func fixture(_ id: String) throws -> Snapshot {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        let url = root.appendingPathComponent("Fixtures/generated/\(id).md")
        if !FileManager.default.fileExists(atPath: url.path) { throw XCTSkip("Generate fixtures first") }
        return try MarkdownAdapter.parse(FileReader.read(url))
    }
    func parse(_ string: String) throws -> Snapshot {
        try MarkdownAdapter.parse(Source(Data(string.utf8), url: URL(fileURLWithPath: "/tmp/Leafglide.md")))
    }
    // Tests that require live caches explicitly set their starting state.
    // A host warning may have suspended pooling before the test began.
    @MainActor func normalRenderingCaches() -> @MainActor () -> Void {
        let resources = Resources.shared
        let suspended = RunView.poolSuspended
        resources.applyPressure(.normal)
        return { resources.applyPressure(suspended ? .warning : .normal) }
    }

    @MainActor func reader() -> ReadingView {
        _ = NSApplication.shared
        return ReadingView(frame: NSRect(x: 0, y: 0, width: 963, height: 751))
    }
    @MainActor func testVirtualSearchCopyAndEngines() throws {
        for name in ["C03", "C04", "C05", "C06", "C08", "C09"] {
            let doc = try fixture(name)
            let view = reader()
            let start = Date()
            view.show(doc, source: false, style: ReadingStyle(), anchor: nil)
            let build = Date()
            XCTAssertFalse(view.tiles.isEmpty)
            XCTAssertTrue(view.usesTextKit2)
            XCTAssertLessThan(view.tiles.count, 100)
            XCTAssertTrue(
                view.tiles.values.flatMap(\.texts).allSatisfy({
                    !$0.isEditable && $0.isSelectable && !$0.allowsUndo
                }))
            let hits = Search.matches(in: doc.body, query: "GLIDE-END")
            if let hit = hits.last {
                let begin = Date()
                view.search(hits, index: hits.count - 1, jump: true)
                let stop = Date()
                let tile = try XCTUnwrap(view.tiles[view.model.index(hit.location)])
                let t = try XCTUnwrap(tile.texts.first { NSLocationInRange(hit.location, $0.range) })
                let rect = t.convert(t.rect(at: hit.location), to: view.page)
                print(
                    "MEASURE \(name) mount \(build.timeIntervalSince(start)*1000) jump \(stop.timeIntervalSince(begin)*1000) ms, viewport \(view.viewport) result \(rect), tile \(tile.frame), run \(t.frame)"
                )
                if name == "C04" || name == "C05" {
                    for tile in view.tiles.values {
                        let run = tile.texts[0]
                        let end = run.rect(at: NSMaxRange(run.range) - 1)
                        let lines = run.string.split(separator: "\n").count
                        print(
                            "GEOMETRY", name, lines, run.frame,
                            run.textLayoutManager!.usageBoundsForTextContainer, end)
                        XCTAssertLessThan(abs(run.frame.height - end.maxY), 32)
                    }
                }
                XCTAssertTrue(view.viewport.intersects(rect), name)
                XCTAssertTrue(view.usesTextKit2)
            }
            view.selectAll(true)
            XCTAssertEqual(view.selectedText, doc.copy(), name)
            view.show(doc, source: true, style: ReadingStyle(), anchor: view.visibleAnchor)
            view.selectAll(true)
            XCTAssertEqual(view.selectedText, doc.source.text)
        }
    }
    @MainActor func testOffscreenSelectionBothDirections() throws {
        let doc = try fixture("C03")
        let view = reader()
        view.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        let first = view.hit(NSPoint(x: 102, y: 106)).0
        view.move(view.viewport.height * 22)
        view.scrolled()
        let end = view.hit(NSPoint(x: 310, y: view.viewport.minY + 130)).0
        let expected = doc.body.substring(with: NSRange(location: first, length: end - first))
        XCTAssertGreaterThan(end - first, 10000)
        for (a, b) in [(first, end), (end, first)] {
            view.base = a
            view.focus = b
            view.changedSelection()
            view.bottom()
            XCTAssertEqual(view.selectedText, expected)
        }
    }
    @MainActor func testReflowAndReplacement() throws {
        let body = (0..<2500).map { "Paragraph \($0) with 👩🏽‍💻 and 中文." }.joined(separator: "\n\n")
        let doc = try parse(body)
        let view = reader()
        var style = ReadingStyle()
        view.show(doc, source: false, style: style, anchor: nil)
        view.jump(to: doc.blocks[1350].range.location, y: 0, flash: false)
        let old = try XCTUnwrap(view.visibleAnchor)
        let replaced = try parse(String(repeating: "First.\n\n", count: 1000) + body)
        view.show(replaced, source: false, style: style, anchor: old)
        let new = try XCTUnwrap(view.visibleAnchor)
        XCTAssertEqual(old.fingerprint, new.fingerprint)
        XCTAssertLessThan(abs(old.y - new.y), 22)
        style.size = 28
        style.width = 560
        view.show(replaced, source: false, style: style, anchor: new)
        XCTAssertEqual(view.visibleAnchor?.fingerprint, old.fingerprint)
        view.setFrameSize(NSSize(width: 480, height: 660))
        XCTAssertEqual(view.visibleAnchor?.fingerprint, old.fingerprint)
    }
    @MainActor func testReadOnlyAndCellFocus() throws {
        let doc = try fixture("C01")
        let old = try doc.source.url.resourceValues(forKeys: [.contentModificationDateKey])
        let view = reader()
        view.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        let cell = try XCTUnwrap(view.tiles.values.flatMap(\.texts).first(where: { $0.isCell }))
        view.cell = cell.range
        view.selectAll(false)
        XCTAssertEqual(view.selectedText, cell.string)
        view.selectAll(true)
        XCTAssertEqual(view.selectedText, doc.copy())
        XCTAssertEqual(try FileReader.read(doc.source.url).digest, doc.source.digest)
        XCTAssertEqual(
            try doc.source.url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
            old.contentModificationDate)
    }
    @MainActor func testReaderLifecycle() throws {
        let doc = try fixture("C01")
        for _ in 0..<100 {
            weak var held: ReadingView?
            autoreleasepool {
                let v = reader()
                v.show(doc, source: false, style: ReadingStyle(), anchor: nil)
                held = v
            }
            XCTAssertNil(held)
        }
    }
}
