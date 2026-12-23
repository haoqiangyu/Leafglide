import AppKit
import XCTest

@testable import ReaderCore
@testable import ReaderRendering

extension RenderingTests {
    @MainActor func testSourceLineHighlightSurvivesFindBarResize() async throws {
        let v = reader()
        defer { v.closeDocument() }
        let doc = try parse("title\r\n\r\n" + String(repeating: "长行 ", count: 90) + "\n")
        var style = ReadingStyle()
        style.wrap = true
        v.show(doc, source: true, style: style, anchor: nil)
        let lines = doc.source.lineOffsets
        func checkRow(_ row: Int) throws {
            XCTAssertEqual(v.highlightedSourceRow, row)
            let tile = try XCTUnwrap(v.tiles[v.model.index(lines[row])])
            let mark = try XCTUnwrap(tile.subviews.first { $0.layer?.backgroundColor != nil && !($0 is RunView) })
            XCTAssertEqual(mark.frame, tile.bounds)
            XCTAssertEqual(v.selection.length, 0)
            XCTAssertTrue(v.matches.isEmpty)
        }
        v.jumpToSourceLine(at: lines[1])
        v.setFrameSize(NSSize(width: 963, height: 831))
        try checkRow(1)
        v.jumpToSourceLine(at: lines[2] + 4)
        v.setFrameSize(NSSize(width: 650, height: 831))
        try checkRow(2)
        v.jump(to: 0, flash: false)
        XCTAssertNil(v.highlightedSourceRow)
        v.jumpToSourceLine(at: lines[3])
        try checkRow(3)
        try await Task.sleep(nanoseconds: 2_250_000_000)
        XCTAssertNil(v.highlightedSourceRow)
    }

    @MainActor func testBlankSourceJumpFeedback() throws {
        let v = reader()
        let window = NSWindow(contentRect: v.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = v.scrollView
        defer { v.closeDocument(); window.contentView = nil }
        let doc = try parse("alpha\r\n\r\n字\n\nend\r\r")
        v.show(doc, source: true, style: ReadingStyle(), anchor: nil)
        window.display()
        XCTAssertEqual(doc.source.lineOffsets.count, 7)
        for row in [0, 1, 3, 5, 6] {
            let offset = doc.source.lineOffsets[row]
            v.jump(to: offset)
            let mark = try XCTUnwrap(v.jumpInk, "source row \(row + 1)")
            let run = try XCTUnwrap(mark.superview as? RunView)
            XCTAssertEqual(run.range.location, offset)
            XCTAssertEqual(run.range.length == 0, row != 0)
            XCTAssertTrue(run.bounds.contains(mark.frame))
            v.jump(to: offset, flash: false)
            XCTAssertNil(v.jumpInk?.superview)
        }
        XCTAssertFalse(window.isVisible)
        print("MOTION blank=4 control=1 silent=5")
    }

    @MainActor func testMotionPreferenceJumpAndExpiry() async throws {
        let v = reader()
        let window = NSWindow(contentRect: v.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = v.scrollView
        defer { v.closeDocument(); window.contentView = nil }
        let prefix = String(repeating: "x", count: 23) + "👩🏽‍💻"
        let doc = try parse(prefix + " trailing text")
        v.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        window.display()
        v.jump(to: 0)
        let run = try XCTUnwrap(v.jumpInk?.superview as? RunView)
        var expected = NSRect.null
        run.segments(NSRange(location: 0, length: prefix.utf16.count)) { expected = expected.union($0) }
        for reduced in [false, true] {
            let previous = v.jumpInk
            run.indicate(0, reduceMotion: reduced)
            XCTAssertNil(previous?.superview)
            let mark = try XCTUnwrap(v.jumpInk)
            XCTAssertEqual(mark.frame, expected)
            XCTAssertEqual(mark.layer?.animation(forKey: "jump") == nil, reduced)
            XCTAssertNil(mark.hitTest(.zero))
            XCTAssertFalse(mark.isAccessibilityElement())
            XCTAssertEqual(v.selection.length, 0)
        }
        let last = try XCTUnwrap(v.jumpInk)
        try await Task.sleep(nanoseconds: 1_200_000_000)
        XCTAssertNil(last.superview)
        XCTAssertFalse(window.isVisible)
        print("MOTION emoji=1 modes=2 expired=1")
    }

    @MainActor func testDeferredJumpFeedbackOnlyOnce() throws {
        let v = reader()
        let window = NSWindow(contentRect: v.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = v.scrollView
        defer { v.closeDocument(); window.contentView = nil }
        let doc = try parse(String(repeating: "段落\n\n", count: 500))
        let size = v.frame.size
        let offset = doc.source.lineOffsets[881]
        for flash in [true, false] {
            v.closeDocument()
            v.setFrameSize(.zero)
            v.show(doc, source: true, style: ReadingStyle(), anchor: nil)
            v.jump(to: 0, flash: !flash)
            v.jump(to: offset, flash: flash)
            XCTAssertNil(v.jumpInk?.superview)
            v.setFrameSize(size)
            XCTAssertEqual(v.selection.location, offset)
            XCTAssertEqual(v.jumpInk?.superview != nil, flash)
            if flash { XCTAssertEqual((v.jumpInk?.superview as? RunView)?.range.location, offset) }
            v.setFrameSize(.zero)
            v.setFrameSize(size)
            XCTAssertNil(v.jumpInk?.superview)
        }
        v.setFrameSize(.zero)
        v.jump(to: offset)
        v.show(try parse("# Other"), source: false, style: ReadingStyle(), anchor: nil)
        v.setFrameSize(size)
        XCTAssertNil(v.jumpInk?.superview)
        XCTAssertFalse(window.isVisible)
        print("MOTION deferred=2 replaced=1")
    }

    @MainActor func testRecycledJumpFeedbackOnLargeSource() throws {
        let v = reader()
        let window = NSWindow(contentRect: v.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = v.scrollView
        defer { v.closeDocument(); window.contentView = nil }
        let doc = try parse("```text\n" + String(repeating: "x\n\n", count: 299_998) + "```\n")
        v.show(doc, source: true, style: ReadingStyle(), anchor: nil)
        window.display()
        let lines = doc.source.lineOffsets
        let rows = [2, lines.count - 1, 3, 299_998, 501_113, 8]
        weak var old: NSView?
        for i in 0..<60 {
            try autoreleasepool {
                let offset = lines[rows[i % rows.count]]
                v.jump(to: offset)
                XCTAssertNil(old)
                let mark = try XCTUnwrap(v.jumpInk)
                let run = try XCTUnwrap(mark.superview as? RunView)
                XCTAssertEqual(run.range.location, offset)
                XCTAssertTrue(v.viewport.intersects(mark.convert(mark.bounds, to: v.page)))
                XCTAssertTrue(mark.frame.width > 0 && mark.frame.height > 0)
                old = mark
            }
        }
        autoreleasepool {
            v.closeDocument()
            XCTAssertNil(old?.superview)
        }
        XCTAssertNil(old)
        XCTAssertFalse(window.isVisible)
        print("MOTION lines=\(lines.count) jumps=60 liveAfterClose=0")
    }
}
