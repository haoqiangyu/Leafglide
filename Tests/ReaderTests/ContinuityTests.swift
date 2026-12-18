import AppKit
import ReaderCore
import XCTest

@testable import ReaderRendering

extension RenderingTests {
    @MainActor func testLayoutReusesWithinPressureButNeverAcrossTurns() {
        _ = NSApplication.shared
        let previous = RunView.poolSuspended
        RunView.purge()
        RunView.poolSuspended = true
        defer {
            RunView.purge()
            RunView.poolSuspended = previous
        }
        let initial = RunView.acquire()
        RunView.beginLayout()
        RunView.beginLayout()
        initial.recycle()
        RunView.endLayout()
        let handedOff = RunView.acquire()
        XCTAssertTrue(handedOff === initial)
        handedOff.recycle()
        RunView.endLayout()
        let next = RunView.acquire()
        XCTAssertFalse(next === initial)
        next.recycle()
        XCTAssertFalse(RunView.acquire() === next)
    }

    func testRawBookmarkRestoresInsideHiddenMetadata() throws {
        let head = "---\r\n"
        let tail = "private: 👩🏽‍💻private-key\r\n---\r\n"
        let old = ReadingCoordinates(try parse(head + tail), source: true)
        let pos = old.text.range(of: "👩🏽‍💻").location
        let saved = try XCTUnwrap(old.anchor(at: pos + 1, y: 72))
        let bytes = try JSONEncoder().encode(saved)
        XCTAssertFalse(String(decoding: bytes, as: UTF8.self).contains("private-key"))
        let decoded = try JSONDecoder().decode(Anchor.self, from: bytes)
        XCTAssertEqual(old.restore(decoded), pos)
        let new = ReadingCoordinates(
            try parse(head + String(repeating: "note: 汉字\r\n", count: 1000) + tail), source: true)
        XCTAssertEqual(new.restore(decoded), new.text.range(of: "👩🏽‍💻").location)
        XCTAssertEqual(old.restore(new.anchor(at: new.restore(decoded))), pos)
    }

    func testSourceBookmarkFallbackAndLegacySession() throws {
        let doc = try parse("## Old\n\n[text](private-link.md)\n\n")
        let text = ReadingCoordinates(doc, source: false)
        let raw = ReadingCoordinates(doc, source: true)
        let logical = doc.body.range(of: "text").location
        let old = try XCTUnwrap(text.anchor(at: logical))
        let legacy = try JSONDecoder().decode(Anchor.self, from: JSONEncoder().encode(old))
        XCTAssertEqual(raw.restore(legacy), doc.sourcePosition(logical))
        let url = raw.text.range(of: "private-link").location
        let current = try XCTUnwrap(raw.anchor(at: url))
        XCTAssertEqual(raw.restore(current), url)
        XCTAssertEqual(text.restore(current), doc.position(sourceOffset: url))
        XCTAssertEqual(raw.restore(nil), 0)
    }

    func testMatchingAfterInsertionAndDeletion() throws {
        let body = String(repeating: "entry needle\n", count: 100000)
        let a = ReadingCoordinates(try parse("```txt\n" + body + "```\n"), source: false)
        let b = ReadingCoordinates(
            try parse("```txt\n" + String(repeating: "add needle\n", count: 1500) + body + "```\n"), source: false
        )
        let hits = Search.matches(in: a.text, query: "needle")
        let more = Search.matches(in: b.text, query: "needle")
        let saved = try XCTUnwrap(a.anchor(at: hits[75000].location))
        XCTAssertEqual(b.nearestMatch(to: saved, in: more), 76500)
        XCTAssertNil(b.nearestMatch(to: saved, in: []))
        let back = try XCTUnwrap(b.anchor(at: more[76500].location))
        XCTAssertEqual(a.nearestMatch(to: back, in: hits), 75000)
        XCTAssertEqual(a.nearestMatch(to: saved, in: [hits[74997], hits[75001]]), 1)
        XCTAssertEqual(a.nearestMatch(to: saved, in: [hits[75001], hits[75002]]), 0)
    }

    @MainActor func testSelectionSurvivesNewRevisionWithoutRetainingText() throws {
        let input = "a word here"
        let view = reader()
        view.show(try parse(input), source: false, style: ReadingStyle(), anchor: nil)
        view.base = 6
        view.focus = 2
        view.cell = NSRange(location: 2, length: 4)
        let saved = try XCTUnwrap(view.savedSelection(preserve: false))
        view.closeDocument()
        XCTAssertNil(view.coordinates)
        view.show(try parse(input), source: false, style: ReadingStyle(), anchor: nil)
        var busy = false
        view.onBusy = { busy = $0 }
        XCTAssertTrue(view.restoreSelection(saved, preserve: false))
        XCTAssertTrue(busy)
        XCTAssertEqual(view.base, 6)
        XCTAssertEqual(view.focus, 2)
        XCTAssertEqual(view.cell, NSRange(location: 2, length: 4))
        XCTAssertEqual(view.selectedText, "word")
        view.interacting = true
        XCTAssertNil(view.savedSelection(preserve: false))
    }

    @MainActor func testSelectionRejectedWhenCoordinatesChange() throws {
        let view = reader()
        let doc = try parse("some text")
        view.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        view.selectAll(true)
        let saved = try XCTUnwrap(view.savedSelection(preserve: false))
        view.closeDocument()
        let other = try MarkdownAdapter.parse(
            Source(Data("some text".utf8), url: URL(fileURLWithPath: "/tmp/another.md")))
        for (item, raw, preserve) in [
            (doc, true, false), (doc, false, true), (try parse("same size"), false, false), (other, false, false),
        ] {
            view.show(item, source: raw, style: ReadingStyle(), anchor: nil)
            XCTAssertFalse(view.restoreSelection(saved, preserve: preserve))
            XCTAssertEqual(view.selection.length, 0)
        }
    }

    @MainActor func testRawNavigationThroughZeroSizeAndReflow() throws {
        let doc = try parse("---\n" + String(repeating: "field: needle\n", count: 2500) + "---\n# Notes\n")
        let view = reader()
        view.setFrameSize(.zero)
        view.show(doc, source: true, style: ReadingStyle(), anchor: nil)
        let c = try XCTUnwrap(view.coordinates)
        let p = Search.matches(in: c.text, query: "needle")[1000].location
        view.jump(to: p, flash: false)
        for size in [
            NSSize(width: 850, height: 600), NSSize(width: 500, height: 600), NSSize(width: 500, height: 500),
        ] {
            view.setFrameSize(size)
            XCTAssertEqual(c.restore(view.capture()), p)
        }
    }
}
