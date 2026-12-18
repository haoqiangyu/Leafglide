import AppKit
import ReaderCore
import XCTest

@testable import ReaderRendering

extension RenderingTests {
    @MainActor func testDenseBackgroundRepaintsAndRestores() throws {
        let doc = try parse(String(repeating: "中文中文文中", count: 5000))
        let v = reader()
        let window = NSWindow(contentRect: v.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = v.scrollView
        defer {
            v.closeDocument()
            window.contentView = nil
        }
        v.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        window.display()
        let run = try XCTUnwrap(v.tiles[0]?.texts.first)
        func render() throws -> Data {
            let rect = run.bounds.intersection(NSRect(x: 0, y: 0, width: 260, height: 32))
            let bitmap = try XCTUnwrap(run.bitmapImageRepForCachingDisplay(in: rect))
            run.cacheDisplay(in: rect, to: bitmap)
            return try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        }
        let before = try render()
        let hits = Search.matches(in: doc.body, query: "文中")
        v.search(hits, index: 0, jump: false)
        let a = try render()
        XCTAssertTrue(run.textStorage?.isEqual(to: run.original) == true)
        XCTAssertFalse(a == before)
        v.search(hits, index: 1, jump: false)
        let b = try render()
        XCTAssertFalse(a == b)
        v.base = 0
        v.focus = 7
        v.changedSelection()
        XCTAssertFalse(try render() == b)
        v.focus = 0
        v.changedSelection()
        XCTAssertTrue(try render() == b)
        v.search([], index: -1, jump: false)
        XCTAssertTrue(try render() == before)
        v.search(hits, index: hits.count - 1, jump: true)
        XCTAssertTrue(v.tiles.keys.contains(v.model.index(hits.last!.location)))
        v.search([], index: -1, jump: false)
        v.jump(to: 0, flash: false)
        XCTAssertTrue(v.usesTextKit2)
    }
}
