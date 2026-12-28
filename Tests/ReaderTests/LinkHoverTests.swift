import AppKit
import ReaderCore
import XCTest

@testable import ReaderRendering

extension RenderingTests {
    @MainActor func testLinkTrackingShowsAndDismissesOverlay() async throws {
        let view = reader()
        let window = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = view.scrollView
        defer {
            view.closeDocument()
            window.contentView = nil
        }
        let doc = try parse("前 [本地](file:///tmp/App.ipa) [项目](vscode://file/tmp/a.swift) 后")
        view.onLink = { _ in XCTFail("Hover must not activate a link") }
        view.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        window.display()
        let run = try XCTUnwrap(view.tiles[0]?.texts.first)
        let area = try XCTUnwrap(run.trackingAreas.first { $0.owner === run })
        XCTAssertTrue(area.options.contains([.mouseEnteredAndExited, .mouseMoved, .inVisibleRect, .activeInKeyWindow]))
        func move(_ text: String) throws {
            let rect = run.rect(at: doc.body.range(of: text).location)
            let point = run.convert(NSPoint(x: rect.midX, y: rect.midY), to: nil)
            let event = try XCTUnwrap(NSEvent.mouseEvent(
                with: .mouseMoved, location: point, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 0, pressure: 0))
            run.mouseMoved(with: event)
        }
        try move("前")
        XCTAssertNil(view.linkHover?.hint)
        try move("本")
        XCTAssertNil(view.linkHover?.hint)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertNil(view.linkHover?.hint)
        try move("地")
        try await Task.sleep(for: .milliseconds(320))
        let hint = try XCTUnwrap(view.linkHover?.hint)
        XCTAssertEqual(hint.text, "本地\n→ file:///tmp/App.ipa")
        XCTAssertTrue(hint.superview === view.scrollView)
        XCTAssertTrue(view.scrollView.bounds.contains(hint.frame))
        XCTAssertFalse(hint.frame.intersects(run.convert(hint.anchor, to: view.scrollView)))
        XCTAssertNil(hint.hitTest(NSPoint(x: hint.frame.midX, y: hint.frame.midY)))
        try move("地")
        XCTAssertTrue(view.linkHover?.hint === hint)
        try move("项")
        XCTAssertNil(hint.superview)
        XCTAssertNil(view.linkHover?.hint)
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertEqual(view.linkHover?.hint?.text, "项目\n→ vscode://file/tmp/a.swift")
        try move("后")
        XCTAssertNil(view.linkHover?.hint)
        try move("本")
        try move("后")
        XCTAssertNil(view.linkHover)
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertNil(view.linkHover?.hint)
        try move("项")
        view.scrolled()
        XCTAssertNil(view.linkHover)
        try move("本")
        view.closeDocument()
        XCTAssertNil(view.linkHover)
        XCTAssertFalse(run.trackingAreas.contains { $0.owner === run })
    }

    @MainActor func testDirectoryHoverSurvivesReflowAndNeverOpensLinks() async throws {
        let view = reader()
        let window = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = view.scrollView
        defer {
            view.closeDocument()
            window.contentView = nil
        }
        let doc = try parse((0..<48).map { "[入口\($0)](path-\($0).md)" }.joined(separator: " "))
        view.onLink = { _ in XCTFail("Unexpected link activation") }
        for width: CGFloat in [950, 360] {
            view.setFrameSize(NSSize(width: width, height: 620))
            view.show(doc, source: false, style: ReadingStyle(), anchor: nil, restore: true)
            window.display()
            let run = try XCTUnwrap(view.tiles[0]?.texts.first)
            XCTAssertEqual(run.trackingAreas.filter { $0.owner === run }.count, 1)
            let region = try XCTUnwrap(run.linkRegions.first(where: { $0.span == 3 }))
            let point = run.convert(NSPoint(x: region.rect.midX, y: region.rect.midY), to: nil)
            let event = try XCTUnwrap(NSEvent.mouseEvent(
                with: .mouseMoved, location: point, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 0, pressure: 0))
            run.mouseEntered(with: event)
            XCTAssertNil(view.linkHover?.hint)
            try await Task.sleep(for: .milliseconds(600))
            let hint = try XCTUnwrap(view.linkHover?.hint)
            XCTAssertEqual(hint.text, "入口3\n→ path-3.md")
            XCTAssertTrue(view.scrollView.bounds.contains(hint.frame))
            run.mouseExited(with: event)
            XCTAssertNil(hint.superview)
        }
    }
}
