import AppKit
import ReaderCore
import XCTest

@testable import ReaderRendering

extension RenderingTests {
    @MainActor private func smallPictures(_ raw: String) async throws -> (ReadingView, Snapshot) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let pixels = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 16, pixelsHigh: 16,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0))
        let data = try XCTUnwrap(pixels.representation(using: .png, properties: [:]))
        try data.write(to: root.appendingPathComponent("icon.png"))
        let doc = try MarkdownAdapter.parse(Source(Data(raw.utf8), url: root.appendingPathComponent("R.md")))
        let view = reader()
        view.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        for _ in 0..<200 {
            if view.tiles.values.allSatisfy({ $0.pending == 0 }) { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertTrue(view.tiles.values.allSatisfy { $0.pending == 0 })
        return (view, doc)
    }

    @MainActor func testReadmeLogoUsesDeclaredWidthAboveTitle() async throws {
        let (view, doc) = try await smallPictures("""
            <h1 align="center">
              <img src="icon.png" width="8" alt=""><br>
              Leafglide
            </h1>
            """)
        defer { view.closeDocument() }
        let tile = try XCTUnwrap(view.tiles[0])
        let logo = try XCTUnwrap(tile.subviews.compactMap { $0 as? PictureControl }.first)
        XCTAssertEqual(logo.frame.size, NSSize(width: 8, height: 8))
        XCTAssertTrue(try XCTUnwrap(tile.texts.first).isHidden)
        XCTAssertEqual(doc.headings.first?.title, "Leafglide")
    }

    @MainActor func testInlineIconRetainsCopySearchZoomAndNextLink() async throws {
        let (view, doc) = try await smallPictures("前文 ![路线🧭图标](icon.png) [指南](#guide)\n\n## Guide")
        defer { view.closeDocument() }
        let tile = try XCTUnwrap(view.tiles[0])
        let run = try XCTUnwrap(tile.texts.first)
        let label = doc.body.range(of: "路线🧭图标")
        XCTAssertEqual(run.inlineImage, label)
        XCTAssertEqual(run.original.length, run.range.length)
        XCTAssertEqual(run.accessibilityValue() as? String, "前文 路线🧭图标 指南")
        let rect = run.rect(at: label.location)
        XCTAssertGreaterThan(rect.width, 10)
        XCTAssertLessThan(rect.width, 24)
        XCTAssertEqual(run.rect(at: NSMaxRange(label) - 1), rect)
        let link = run.rect(at: doc.body.range(of: "指南").location)
        XCTAssertGreaterThanOrEqual(link.minX, rect.maxX)
        XCTAssertEqual(link.midY, rect.midY, accuracy: 2)
        let zoom = try XCTUnwrap(tile.subviews.compactMap { $0 as? PictureControl }.first)
        XCTAssertTrue(zoom.frame.contains(NSPoint(x: run.frame.minX + rect.midX, y: run.frame.minY + rect.midY)))
        XCTAssertLessThanOrEqual(tile.frame.height, run.frame.height + 14)
        var preview = false, target = ""
        view.onImage = { _ in preview = true }
        XCTAssertEqual(zoom.accessibilityRole(), .button)
        XCTAssertTrue(zoom.accessibilityPerformPress())
        XCTAssertTrue(preview)
        view.onLink = { target = $0 }
        run.activate(at: NSPoint(x: link.midX, y: link.midY))
        XCTAssertEqual(target, "#guide")
        let hits = Search.matches(in: doc.body, query: "图标")
        XCTAssertEqual(hits.count, 1)
        view.search(hits, index: 0, jump: true)
        XCTAssertNotNil(run.textStorage?.attribute(.backgroundColor, at: label.location, effectiveRange: nil))
        view.selectAll(true)
        XCTAssertEqual(view.selectedText, "前文 路线🧭图标 指南\nGuide")
        view.show(doc, source: true, style: ReadingStyle(), anchor: nil)
        XCTAssertTrue(view.tiles.values.flatMap(\.texts).allSatisfy { $0.inlineImage == nil && !$0.isHidden })
    }

    @MainActor func testInlineIconStandaloneMissingAndLinkedPictures() async throws {
        let (view, doc) = try await smallPictures("""
            ![](icon.png)

            ![标题](icon.png)

            ![](missing.png)

            [![说明](icon.png)](help.md) 文字
            """)
        defer { view.closeDocument() }
        let first = try XCTUnwrap(view.tiles[0])
        XCTAssertTrue(try XCTUnwrap(first.texts.first).isHidden)
        XCTAssertTrue(first.subviews.compactMap { $0 as? PictureControl }.contains { $0.toolTip?.contains("icon.png") == true })
        for i in 1...3 {
            let run = try XCTUnwrap(view.tiles[i]?.texts.first)
            XCTAssertFalse(run.isHidden)
            XCTAssertNil(run.inlineImage)
        }
        view.selectAll(true)
        XCTAssertNotNil(first.mediaHighlight)
        XCTAssertEqual(view.selectedText, doc.copy())
        XCTAssertEqual(view.selectedText, "icon.png\n标题\nmissing.png\n说明 文字")
    }

    @MainActor func testMediaProgressAndImageRetryKeepActionsAvailable() async throws {
        for height: CGFloat in [0, 84] {
            let label = MediaProgress("Loading…", width: 238, reserved: height)
            XCTAssertEqual(label.frame.height, height == 0 ? 30 : height)
            XCTAssertEqual(label.accessibilityRole(), .staticText)
            XCTAssertEqual(label.accessibilityValue() as? String, "Loading…")
            XCTAssertNil(label.hitTest(.zero))
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let raw = "See ![map](map.png)"
        let doc = try MarkdownAdapter.parse(Source(Data(raw.utf8), url: root.appendingPathComponent("note.md")))
        let view = reader()
        defer { view.closeDocument() }
        var style = ReadingStyle()
        style.chinese = false
        view.show(doc, source: false, style: style, anchor: nil)
        let tile = try XCTUnwrap(view.tiles[0])
        for _ in 0..<200 where tile.pending > 0 { try await Task.sleep(nanoseconds: 10_000_000) }
        let notice = try XCTUnwrap(tile.subviews.compactMap { $0 as? ImageNotice }.first)
        let buttons = notice.subviews.compactMap { $0 as? ReadingAction }
        var block = -1
        view.onShowSource = { block = $0 }
        XCTAssertTrue(try XCTUnwrap(buttons.first { $0.title == "View source" }).accessibilityPerformPress())
        XCTAssertEqual(block, 0)
        let pixels = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 12, pixelsHigh: 12,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0))
        try XCTUnwrap(pixels.representation(using: .png, properties: [:])).write(to: root.appendingPathComponent("map.png"))
        XCTAssertTrue(try XCTUnwrap(buttons.first { $0.title == "Retry" }).accessibilityPerformPress())
        for _ in 0..<200 where tile.pending > 0 { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertEqual(tile.pending, 0)
        XCTAssertNil(notice.superview)
        XCTAssertFalse(tile.subviews.contains { $0 is MediaProgress || $0 is ImageNotice })
        XCTAssertEqual(tile.texts.first?.inlineImage, doc.body.range(of: "map"))
    }
}

extension RenderingTests {
    @MainActor func testPicturePressKeyboardAndCancellation() throws {
        var activated = 0
        let button = PictureControl(NSImage(size: NSSize(width: 40, height: 24))) { activated += 1 }
        button.frame = NSRect(x: 12, y: 12, width: 40, height: 24)
        let host = Flipped(frame: NSRect(x: 0, y: 0, width: 150, height: 80))
        let window = NSPanel(contentRect: host.frame, styleMask: [.borderless, .nonactivatingPanel],
                             backing: .buffered, defer: false)
        window.contentView = host
        defer { window.contentView = nil }
        host.addSubview(button)
        window.display()
        XCTAssertFalse(window.isVisible || window.isKeyWindow)
        XCTAssertEqual(button.hitArea, button.bounds)
        func mouse(_ kind: NSEvent.EventType, _ x: CGFloat) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(with: kind, location: button.convert(NSPoint(x: x, y: 10), to: nil),
                modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                pressure: 1))
        }
        button.mouseDown(with: try mouse(.leftMouseDown, 10))
        button.mouseUp(with: try mouse(.leftMouseUp, 80))
        XCTAssertEqual(activated, 0)
        button.mouseDown(with: try mouse(.leftMouseDown, 10))
        button.mouseUp(with: try mouse(.leftMouseUp, 10))
        XCTAssertEqual(activated, 1)
        for code: UInt16 in [36, 49, 76] {
            for repeated in [false, true] {
                let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, characters: code == 49 ? " " : "\r",
                    charactersIgnoringModifiers: code == 49 ? " " : "\r", isARepeat: repeated, keyCode: code))
                button.keyDown(with: event)
            }
        }
        XCTAssertEqual(activated, 4)
        button.removeFromSuperview()
        XCTAssertFalse(button.accessibilityPerformPress())
    }
}
