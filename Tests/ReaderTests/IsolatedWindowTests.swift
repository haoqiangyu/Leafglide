import AppKit
import XCTest

@testable import ReaderCore
@testable import ReaderRendering

// This window can never take keyboard focus from another app. AppKit
// routes local key events through its private first responder chain.
private final class IsolatedReaderPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

extension RenderingTests {
    @MainActor func testReaderDestructionLeavesReusedSurfaceNotificationsActive() {
        let center = NotificationCenter.default
        var current = reader()
        let scroll = current.scrollView
        for _ in 0..<64 {
            weak var retired = current
            autoreleasepool { current = ReadingView(frame: current.frame, reusing: current) }
            XCTAssertNil(retired)
            XCTAssertTrue(current.scrollView === scroll)
            center.post(name: NSScrollView.willStartLiveScrollNotification, object: scroll)
            let separate = ReadingView(frame: current.frame, reusing: current)
            XCTAssertFalse(separate.scrollView === scroll)
            center.post(name: NSScrollView.didEndLiveScrollNotification, object: scroll)
        }
    }

    @MainActor func testRetiringHorizontalObserversPreservesOtherBlocks() {
        let center = NotificationCenter.default
        let owner = reader()
        let rect = owner.frame
        let active = Slide(owner, block: 1, frame: rect, width: rect.width + 400)
        let bar = HorizontalControl(frame: rect)
        for x in 1...32 {
            autoreleasepool {
                let transient = Slide(owner, block: 0, frame: rect, width: rect.width + 200)
                transient.sync(20)
                let other = HorizontalControl(frame: rect)
                center.post(name: NSScrollView.willStartLiveScrollNotification, object: other)
                XCTAssertFalse(other.available)
            }
            XCTAssertTrue(bar.available)
            center.post(name: NSScrollView.willStartLiveScrollNotification, object: bar)
            XCTAssertFalse(bar.available)
            center.post(name: NSScrollView.didEndLiveScrollNotification, object: bar)
            active.sync(CGFloat(x))
            center.post(name: NSView.boundsDidChangeNotification, object: active)
            XCTAssertEqual(owner.horizontal[1], CGFloat(x))
        }
    }

    @MainActor func testInactiveReaderWindowRoutesKeysAndDraws() throws {
        let view = reader()
        let panel = IsolatedReaderPanel(
            contentRect: view.frame, styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false)
        panel.contentView = view.scrollView
        let center = NotificationCenter.default
        let tokens = [
            center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: NSApp, queue: nil) { _ in
                XCTFail("Unexpected application activation")
            },
            center.addObserver(forName: NSWindow.didBecomeKeyNotification, object: panel, queue: nil) { _ in
                XCTFail("Unexpected key window")
            },
        ]
        defer {
            view.closeDocument()
            panel.contentView = nil
            tokens.forEach { center.removeObserver($0) }
        }
        var events = 0
        var frames = 0
        func key(_ code: UInt16, _ flags: NSEvent.ModifierFlags = []) throws {
            let event = try XCTUnwrap(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code))
            XCTAssertTrue(panel.firstResponder === view.page)
            panel.sendEvent(event)
            events += 1
            XCTAssertFalse(panel.isKeyWindow || panel.isVisible || panel.isMainWindow || NSApp.isActive)
        }
        func frame() throws -> Data {
            panel.display()
            let rect = view.viewport
            let bitmap = try XCTUnwrap(view.page.bitmapImageRepForCachingDisplay(in: rect))
            view.page.cacheDisplay(in: rect, to: bitmap)
            XCTAssertFalse(panel.isVisible || panel.isKeyWindow || NSApp.isActive)
            frames += 1
            return try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        }

        for name in ["C03", "C04", "C05", "C06"] {
            let doc = try fixture(name)
            for raw in [false, true] {
                var style = ReadingStyle()
                style.dark = raw
                view.show(doc, source: raw, style: style, anchor: nil)
                XCTAssertTrue(panel.makeFirstResponder(view.page))
                try key(115)
                XCTAssertLessThanOrEqual(view.viewport.minY, 1)
                let first = try frame()
                try key(121)
                XCTAssertGreaterThan(view.viewport.minY, 10)
                try key(116)
                XCTAssertLessThanOrEqual(view.viewport.minY, 1)
                try key(119)
                XCTAssertGreaterThan(view.viewport.minY, view.viewport.height)
                let last = try frame()
                XCTAssertNotEqual(first, last)
                XCTAssertGreaterThanOrEqual(view.viewport.maxY + 2, view.model.top(view.model.pieces.count))
                try key(115)
                XCTAssertLessThanOrEqual(view.viewport.minY, 1)
                view.closeDocument()
            }
        }
        let unicode = try parse("👩🏽‍💻e\u{301} tail\n\none more")
        view.show(unicode, source: false, style: ReadingStyle(), anchor: nil)
        XCTAssertTrue(panel.makeFirstResponder(view.page))
        try key(124, .shift)
        XCTAssertEqual(view.selectedText, "👩🏽‍💻")
        try key(124, .shift)
        XCTAssertEqual(view.selectedText, "👩🏽‍💻e\u{301}")
        try key(123, .shift)
        XCTAssertEqual(view.selectedText, "👩🏽‍💻")
        try key(53)
        XCTAssertEqual(view.selection.length, 0)
        print("ISOLATED_WINDOW", events, frames, NSApp.isActive, panel.isKeyWindow, panel.isVisible)
    }
}

extension RenderingTests {
    @MainActor func testReusedScrollSurfaceIsolatesSelectionFocusAndObservers() throws {
        let first = reader()
        let scroll = first.scrollView
        let panel = IsolatedReaderPanel(
            contentRect: first.frame, styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false)
        panel.contentView = scroll
        defer { panel.contentView = nil }
        let previous = try parse(String(repeating: "# A\n\n原文\n\n", count: 120))
        let next = try parse(String(repeating: "新文档 👩🏽‍💻\n\n", count: 200))
        var oldCopies = [String]()
        var newCopies = [String]()
        first.onCopy = { oldCopies.append($0) }
        first.show(previous, source: true, style: ReadingStyle(), anchor: nil, folds: [42])
        first.bottom()
        XCTAssertGreaterThan(first.viewport.minY, 100)
        first.selectAll(true)
        XCTAssertTrue(panel.firstResponder === first.page)
        first.closeDocument()
        let second = ReadingView(frame: first.frame, reusing: first)
        second.onCopy = { newCopies.append($0) }
        XCTAssertTrue(second.scrollView === scroll && scroll.reader === second)
        XCTAssertNil(first.documentView)
        XCTAssertNil(first.window)
        XCTAssertNil(first.page.window)
        XCTAssertFalse(panel.firstResponder === first.page)
        var oldReports = 0
        first.onPosition = { _, _, _ in oldReports += 1 }
        var newReports = 0
        second.onPosition = { _, _, _ in newReports += 1 }
        second.show(next, source: false, style: ReadingStyle(), anchor: nil)
        second.takeFocus()
        XCTAssertTrue(panel.firstResponder === second.page)
        XCTAssertEqual(second.viewport.minY, 0, accuracy: 1)
        XCTAssertTrue(second.openFolds.isEmpty)
        XCTAssertTrue(second.selectedText.isEmpty)
        XCTAssertEqual(second.page.documentElement.accessibilityNumberOfCharacters(), next.body.length)
        XCTAssertEqual(first.page.documentElement.accessibilityNumberOfCharacters(), 0)
        first.page.copy(nil)
        second.selectAll(true)
        second.page.copy(nil)
        XCTAssertEqual(newCopies, [next.copy(NSRange(location: 0, length: next.body.length))])
        XCTAssertTrue(oldCopies.isEmpty)
        newReports = 0
        second.move(700)
        XCTAssertGreaterThan(newReports, 0)
        XCTAssertEqual(oldReports, 0)
        // A late request on the retired controller must not address the new document.
        first.move(0)
        XCTAssertGreaterThan(second.viewport.minY, 100)
        first.show(previous, source: true, style: ReadingStyle(), anchor: nil)
        XCTAssertFalse(first.scrollView === scroll)
        XCTAssertTrue(scroll.documentView === second.page)
        XCTAssertFalse(panel.isKeyWindow || panel.isVisible || panel.isMainWindow)
        second.closeDocument()
        first.closeDocument()
    }

    @MainActor func testScrollSurfaceStaysWithOpenDocumentOrActiveGesture() throws {
        let original = reader()
        let scroll = original.scrollView
        let doc = try parse(String(repeating: "Hello\n\n", count: 100))
        original.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        let independent = ReadingView(frame: original.frame, reusing: original)
        XCTAssertFalse(scroll === independent.scrollView)
        XCTAssertTrue(scroll.documentView === original.page)
        let center = NotificationCenter.default
        center.post(name: NSScrollView.willStartLiveScrollNotification, object: scroll)
        original.closeDocument()
        let after = ReadingView(frame: original.frame, reusing: original)
        XCTAssertFalse(scroll === after.scrollView)
        after.show(doc, source: true, style: ReadingStyle(), anchor: nil)
        after.move(400)
        let position = after.viewport.minY
        center.post(name: NSScrollView.didLiveScrollNotification, object: scroll)
        center.post(name: NSScrollView.didEndLiveScrollNotification, object: scroll)
        XCTAssertGreaterThan(position, 0)
        XCTAssertEqual(after.viewport.minY, position)
        after.closeDocument()
    }

    @MainActor func testRecentWheelInputRetiresScrollSurface() throws {
        let first = reader()
        let scroll = first.scrollView
        let event = try XCTUnwrap(CGEvent(
            scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
            wheel1: 12, wheel2: 0, wheel3: 0))
        var browsed = false
        first.onBrowse = { browsed = true }
        scroll.scrollWheel(with: try XCTUnwrap(NSEvent(cgEvent: event)))
        XCTAssertTrue(browsed)
        first.closeDocument()
        let second = ReadingView(frame: first.frame, reusing: first)
        XCTAssertFalse(scroll === second.scrollView)
    }
}
