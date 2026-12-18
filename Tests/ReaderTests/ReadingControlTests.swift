import AppKit
import XCTest

@testable import ReaderRendering

private final class MenuRecorder: TableFormatPicker {
    var presentations = 0
    override func activate() { presentations += 1 }
}

extension RenderingTests {
    @MainActor func testFormatMenuKeyboardAndVoiceOver() throws {
        let host = Flipped(frame: NSRect(x: 0, y: 0, width: 200, height: 40))
        let picker = MenuRecorder("Copy table")
        host.addSubview(picker)
        XCTAssertEqual(picker.accessibilityRole(), .menuButton)
        XCTAssertEqual(picker.accessibilityLabel(), "Copy table")
        XCTAssertTrue(picker.accessibilityPerformShowMenu())
        XCTAssertTrue(picker.accessibilityPerformPress())
        for (index, code) in [UInt16(36), 49, 76, 125, 125].enumerated() {
            for repeatKey in [false, true] {
                let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero,
                    modifierFlags: index == 4 ? [.option] : [], timestamp: 0, windowNumber: 0,
                    context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: repeatKey, keyCode: code))
                picker.keyDown(with: event)
            }
        }
        XCTAssertEqual(picker.presentations, 7)
        picker.isEnabled = false
        XCTAssertFalse(picker.acceptsFirstResponder)
        XCTAssertFalse(picker.accessibilityPerformShowMenu())
        XCTAssertFalse(picker.accessibilityPerformPress())
        XCTAssertEqual(picker.presentations, 7)
    }

    @MainActor func testCodeActionsAndStaleControlsAfterDocumentChange() throws {
        let doc = try parse("~~~python\nprint('中😀')\n~~~")
        let view = reader()
        defer { view.closeDocument() }
        var style = ReadingStyle()
        style.chinese = false
        var output = ""
        var wraps = 0
        view.onCopy = { output = $0 }
        view.onWrap = { wraps += 1 }
        view.show(doc, source: false, style: style, anchor: nil)
        let tile = try XCTUnwrap(view.tiles[0])
        let controls = tile.subviews.compactMap { $0 as? ReadingAction }
        let wrap = try XCTUnwrap(controls.first { $0.title == "Wrap" })
        let copy = try XCTUnwrap(controls.first { $0.title == "Copy code" })
        XCTAssertFalse(wrap.frame.intersects(copy.frame))
        XCTAssertTrue(wrap.accessibilityPerformPress())
        XCTAssertEqual(wraps, 1)
        XCTAssertTrue(copy.accessibilityPerformPress())
        XCTAssertEqual(output, doc.copy(doc.blocks[0].range))
        XCTAssertEqual(view.copyKind, .code)
        view.show(try parse("New document"), source: false, style: style, anchor: nil)
        XCTAssertNil(tile.reader)
        output = ""
        copy.activate()
        wrap.activate()
        XCTAssertEqual(wraps, 1)
        XCTAssertEqual(output, "")
    }

    @MainActor func testDisclosureExposesStateAndUpdatesInBothDirections() throws {
        let view = reader()
        defer { view.closeDocument() }
        let doc = try parse("<details><summary>Notes</summary>\n\nText\n\n</details>")
        var style = ReadingStyle()
        style.chinese = false
        view.show(doc, source: false, style: style, anchor: nil)
        for expanded in [false, true] {
            let tile = try XCTUnwrap(view.tiles[0])
            let button = try XCTUnwrap(tile.subviews.compactMap { $0 as? ReadingAction }.first)
            XCTAssertEqual(button.accessibilityLabel(), expanded ? "Collapse" : "Expand")
            XCTAssertEqual(button.isAccessibilityExpanded(), expanded)
            XCTAssertEqual(button.symbol, expanded ? "chevron.down" : "chevron.right")
            XCTAssertGreaterThanOrEqual(button.frame.width, 24)
            XCTAssertLessThanOrEqual(button.frame.maxX, try XCTUnwrap(tile.texts.first).frame.minX)
            XCTAssertTrue(button.accessibilityPerformPress())
            XCTAssertEqual(view.expanded.isEmpty, expanded)
        }
    }

    @MainActor func testInvalidFormulaIsSelectableAndUsesTextKit2() throws {
        let view = reader()
        defer { view.closeDocument() }
        let tex = #"\unknown{中文+😀}"#
        view.show(try parse("$$\n" + tex + "\n$$"), source: false, style: ReadingStyle(), anchor: nil)
        let tile = try XCTUnwrap(view.tiles[0])
        let text = try XCTUnwrap(tile.subviews.compactMap { $0 as? SourceNotice }.first?.preview)
        XCTAssertTrue(text.isSelectable)
        XCTAssertFalse(text.isEditable)
        XCTAssertNotNil(text.textLayoutManager)
        XCTAssertEqual(text.string, tex)
        let range = (text.string as NSString).range(of: "中文+😀")
        text.setSelectedRange(range)
        XCTAssertEqual(text.selectedRange(), range)
        XCTAssertTrue(tile.bounds.contains(text.convert(text.bounds, to: tile)))
    }

    @MainActor func testTallFormulaFallbackCanReachLastLine() throws {
        let view = reader()
        defer { view.closeDocument() }
        let tex = String(repeating: "\\unknown{x}\n", count: 90) + "last line"
        view.show(try parse("$$\n" + tex + "\n$$"), source: false, style: ReadingStyle(), anchor: nil)
        let tile = try XCTUnwrap(view.tiles[0])
        let notice = try XCTUnwrap(tile.subviews.compactMap { $0 as? SourceNotice }.first)
        let text = notice.preview
        let clip = try XCTUnwrap(text.superview as? NSClipView)
        XCTAssertEqual(text.string, tex)
        XCTAssertEqual(clip.frame.height, 500)
        XCTAssertGreaterThan(text.frame.height, clip.frame.height)
        let expand = try XCTUnwrap(notice.subviews.compactMap { $0 as? ReadingAction }.last)
        let height = tile.frame.height
        XCTAssertTrue(expand.accessibilityPerformPress())
        XCTAssertTrue(notice.expanded)
        XCTAssertEqual(clip.frame.height, text.frame.height)
        XCTAssertGreaterThan(tile.frame.height, height)
        let last = (text.string as NSString).range(of: "last line")
        text.setSelectedRange(last)
        text.scrollRangeToVisible(last)
        XCTAssertEqual(text.selectedRange(), last)
        XCTAssertTrue(expand.accessibilityPerformPress())
        XCTAssertEqual(tile.frame.height, height)
        XCTAssertFalse(notice.expanded)
    }
}

extension RenderingTests {
    @MainActor func testTableIconsAreBoundedAndPurgeOnPressure() throws {
        let restore = normalRenderingCaches()
        defer { restore() }
        let host = Flipped(frame: NSRect(x: 0, y: 0, width: 156, height: 42))
        let window = NSPanel(contentRect: host.frame, styleMask: [.borderless, .nonactivatingPanel],
                             backing: .buffered, defer: false)
        window.contentView = host
        defer { window.contentView = nil }
        ReadingAction.purgeIcons()
        for width in 90...108 {
            let picker = TableFormatPicker(width.isMultiple(of: 2) ? "Copy table" : "复制表格")
            picker.frame = NSRect(x: 4, y: 4, width: width, height: 26)
            picker.color = ReadingStyle().green
            host.addSubview(picker)
            window.display()
            CATransaction.flush()
            picker.removeFromSuperview()
            XCTAssertLessThanOrEqual(ReadingAction.iconBytes, 12 * 112 * 28 * 16)
        }
        XCTAssertFalse(window.isVisible || window.isKeyWindow)
        XCTAssertGreaterThan(ReadingAction.iconBytes, 0)
        Resources.shared.applyPressure(.warning)
        XCTAssertEqual(ReadingAction.iconBytes, 0)
        let picker = TableFormatPicker("Copy table")
        host.addSubview(picker)
        window.display()
        CATransaction.flush()
        XCTAssertEqual(ReadingAction.iconBytes, 0)
    }
}
