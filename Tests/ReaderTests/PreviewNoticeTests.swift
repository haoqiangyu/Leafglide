import AppKit
import ReaderCore
import XCTest

@testable import ReaderPreview

extension QuickLookTests {
    func testPreviewByteLimitsAndCancellation() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".md")
        try Data("text".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let output = try FileHandle(forWritingTo: url)
        defer { try? output.close() }
        let previewLimit = 1 << 20
        XCTAssertEqual(FileReader.snapshotBudget, 32 << 20)
        for size in [previewLimit, previewLimit + 1, FileReader.snapshotBudget, FileReader.snapshotBudget + 1] {
            try output.truncate(atOffset: UInt64(size))
            var observed = [Int64]()
            if size == previewLimit {
                // Fill the exact boundary with valid UTF-8 rather than NUL bytes.
                try output.seek(toOffset: 0)
                try output.write(contentsOf: Data(repeating: 65, count: size))
                let result = try FileReader.readRevision(
                    url, limit: previewLimit, matching: nil,
                    onOversize: { observed.append($0) })
                XCTAssertEqual(result.source?.size, size)
                XCTAssertTrue(observed.isEmpty)
                continue
            }
            XCTAssertThrowsError(
                try FileReader.readRevision(
                    url, limit: previewLimit, matching: nil,
                    onOversize: { observed.append($0) })
            ) { error in
                guard case Failure.tooLarge = error else { return XCTFail("Expected a size rejection") }
            }
            XCTAssertEqual(observed, [Int64(size)])
            let page = try PreviewSlice.read(url, index: 0)
            XCTAssertGreaterThan(page.count, 1)
            XCTAssertTrue(page.raw.hasPrefix("AAAA"))
        }
        XCTAssertThrowsError(
            try FileReader.readRevision(
                url, limit: previewLimit, matching: nil,
                onOversize: { _ in XCTFail("Cancelled before file access") }, cancelled: { true })
        ) {
            XCTAssertTrue($0 is CancellationError)
        }
    }

    @MainActor func testPreviewRetryCurrentFileAndCancelOldAction() throws {
        _ = NSApplication.shared
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".md")
        defer { try? FileManager.default.removeItem(at: url) }
        let preview = LeafglidePreview()
        let body = try body(preview)
        let proxy = preview.previewFile
        show(url, in: preview)
        XCTAssertEqual(preview.view.subviews.count, 1)
        let retry = try XCTUnwrap(proxy.retry)
        XCTAssertTrue(retry.isEnabled)
        XCTAssertFalse(retry.isHidden)
        XCTAssertFalse(retry.title.isEmpty)
        XCTAssertNotNil(retry.accessibilityHelp())
        try Data("# Recovered file\n\nNow available".utf8).write(to: url)
        let firstAction = try XCTUnwrap(body.accessibilityCustomActions()?.first)
        XCTAssertEqual(firstAction.name, retry.title)
        XCTAssertEqual(firstAction.handler?(), true)
        let deadline = Date(timeIntervalSinceNow: 4)
        while !body.string.contains("Now available"), Date() < deadline {
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.005))
        }
        XCTAssertTrue(body.string.contains("Recovered file"))
        XCTAssertEqual(body.textContainerInset, NSSize(width: 26, height: 20))
        XCTAssertTrue(retry.isHidden)
        XCTAssertFalse(retry.isEnabled)
        XCTAssertEqual(proxy.title, url.lastPathComponent)

        try Data([255, 0, 254]).write(to: url)
        show(url, in: preview)
        XCTAssertTrue(retry.isEnabled)
        XCTAssertEqual(firstAction.handler?(), false)
        try Data("# Previously selected".utf8).write(to: url)
        retry.performClick(nil)
        show(file("C01"), in: preview)
        XCTAssertTrue(retry.isHidden)
        XCTAssertFalse(retry.isEnabled)
        retry.performClick(nil)
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
        XCTAssertEqual(proxy.title, "C01.md")
        XCTAssertTrue(body.string.contains("GLIDE-END"))
        XCTAssertFalse(body.string.contains("Previously selected"))
        show(file("C13-invalid"), in: preview)
        preview.viewWillDisappear()
        preview.viewDidDisappear()
        XCTAssertTrue(retry.isHidden)
        XCTAssertFalse(retry.isEnabled)
        XCTAssertEqual(preview.view.subviews.count, 1)
        XCTAssertTrue(body.string.isEmpty)
    }

    @MainActor func testPreviewRetryKeyboard() throws {
        _ = NSApplication.shared
        let preview = LeafglidePreview()
        let text = try body(preview)
        for code: UInt16 in [36, 76] {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".md")
            defer { try? FileManager.default.removeItem(at: url) }
            show(url, in: preview)
            let retry = try XCTUnwrap(preview.previewFile.retry)
            XCTAssertTrue(retry.isEnabled)
            let content = "Recovered with key \(code)"
            try Data(content.utf8).write(to: url)
            let key = code == 36 ? "\r" : "\u{3}"
            let event = try XCTUnwrap(
                NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: code == 76 ? .numericPad : [],
                    timestamp: 0, windowNumber: 0, context: nil, characters: key,
                    charactersIgnoringModifiers: key, isARepeat: false, keyCode: code))
            text.keyDown(with: event)
            let deadline = Date(timeIntervalSinceNow: 4)
            while !text.string.contains(content), Date() < deadline {
                RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.005))
            }
            XCTAssertTrue(text.string.contains(content))
            XCTAssertEqual(preview.previewFile.title, url.lastPathComponent)
            XCTAssertFalse(retry.isEnabled)
            XCTAssertTrue(retry.isHidden)
        }
    }

    @MainActor func testPreviewNoticeLayoutAndRecovery() throws {
        _ = NSApplication.shared
        let preview = LeafglidePreview()
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 760, height: 580),
            styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentViewController = preview
        let text = try body(preview)
        let scroll = try XCTUnwrap(text.enclosingScrollView)
        let proxy = preview.previewFile
        let panel = preview.view
        let output = ProcessInfo.processInfo.environment["LEAF_PREVIEW_IMAGES"]
        for key in ["C03", "C15-A", "S08", "C13-invalid", "nonexistent"] {
            show(file(key), in: preview)
            let recover = key == "C13-invalid" || key == "nonexistent"
            XCTAssertEqual(panel.subviews.count, 1)
            XCTAssertEqual(proxy.retry?.isEnabled ?? false, recover)
            XCTAssertFalse(text.string.contains("GLIDE-END"))
            let message = text.string
            if !recover {
                XCTAssertTrue(proxy.count > 1 || proxy.source)
                XCTAssertGreaterThan(message.utf16.count, 100)
                XCTAssertFalse(message.contains("1 MiB"))
            }
            let storage = try XCTUnwrap(text.textStorage)
            let detail = storage.attribute(
                .foregroundColor, at: storage.length - 1, effectiveRange: nil) as? NSColor
            for (width, height, dark) in [
                (760, 580, false), (340, 400, true), (320, 220, false),
                (540, 320, true), (760, 580, true),
            ] {
                window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                window.setContentSize(NSSize(width: width, height: height))
                panel.layoutSubtreeIfNeeded()
                window.display()
                CATransaction.flush()
                let info = "\(key) \(width) x \(height)"
                XCTAssertFalse(window.isVisible || window.isKeyWindow)
                if recover { XCTAssertEqual(text.string, message) }
                XCTAssertEqual(panel.bounds.size, NSSize(width: width, height: height))
                XCTAssertEqual(scroll.contentView.bounds.minY, 0, accuracy: 1, info)
                if !recover {
                    XCTAssertEqual(scroll.frame, panel.bounds)
                    XCTAssertFalse(scroll.hasHorizontalScroller)
                    continue
                }
                XCTAssertLessThanOrEqual(text.frame.height, scroll.contentSize.height + 1, info)
                let button = try XCTUnwrap(proxy.retry)
                let rect = button.convert(button.bounds, to: panel)
                XCTAssertTrue(panel.bounds.contains(rect), info)
                XCTAssertTrue(scroll.frame.contains(rect), info)
                XCTAssertTrue(panel.hitTest(NSPoint(x: rect.midX, y: rect.midY)) === button, info)
                XCTAssertGreaterThan(rect.height, 18, info)
                XCTAssertGreaterThan(rect.width, 45, info)
                var lightness: CGFloat = -1
                window.effectiveAppearance.performAsCurrentDrawingAppearance {
                    lightness = detail?.usingColorSpace(.sRGB)?.redComponent ?? -1
                }
                XCTAssertGreaterThanOrEqual(lightness, 0)
                XCTAssertTrue(dark ? lightness > 0.75 : lightness < 0.25, info)
                if let output {
                    let rep = try XCTUnwrap(panel.bitmapImageRepForCachingDisplay(in: panel.bounds))
                    panel.cacheDisplay(in: panel.bounds, to: rep)
                    let file = "preview-\(key)-\(width)-\(dark ? "dark" : "light").png"
                    try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(
                        to: URL(fileURLWithPath: output).appendingPathComponent(file))
                }
            }
        }
        show(file("C01"), in: preview)
        XCTAssertEqual(text.textContainerInset, NSSize(width: 26, height: 20))
        XCTAssertEqual(proxy.title, "C01.md")
        XCTAssertTrue(text.string.contains("GLIDE-END"))
        XCTAssertFalse(text.subviews.contains { $0 is PreviewNoticeIcon })
        XCTAssertTrue(text.isVerticallyResizable)
        XCTAssertGreaterThan(text.frame.height, scroll.contentSize.height)
        XCTAssertTrue(text.accessibilityCustomActions()?.isEmpty ?? true)
    }
}

extension QuickLookTests {
    /// Measure presentation in fresh processes, holding text and host geometry
    /// constant. No coordination, parsing, file access or worker start-up here.
    @MainActor func testPreviewNoticeComponents() throws {
        _ = NSApplication.shared
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 760, height: 660),
            styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let preview = LeafglidePreview()
        window.contentViewController = preview
        let text = try XCTUnwrap(try body(preview) as? PreviewTextView)
        let notice = PreviewNotice(Failure.encoding, language: .chinese)
        let string = notice.title + "\n" + notice.detail
        let mode = ProcessInfo.processInfo.environment["LEAF_NOTICE_PART"] ?? "button"
        XCTAssertTrue(["plain", "styled", "layout", "button"].contains(mode))
        preview.view.layoutSubtreeIfNeeded()
        let start = CACurrentMediaTime()
        let message =
            mode == "plain"
            ? NSAttributedString(
                string: string,
                attributes: [.font: NSFont.systemFont(ofSize: 16), .foregroundColor: NSColor.labelColor])
            : notice.display
        preview.previewFile.present(nil, action: mode == "button" ? .retry : .reader)
        preview.view.layoutSubtreeIfNeeded()
        text.present(
            PreviewLayout(message: message), notice: mode == "layout" || mode == "button" ? notice : nil,
            retry: preview.previewFile.retry)
        text.textLayoutManager?.ensureLayout(for: text.visibleRect)
        window.display()
        CATransaction.flush()
        let elapsed = (CACurrentMediaTime() - start) * 1000
        var stats = task_vm_info_data_t()
        var count = mach_msg_type_number_t(
            MemoryLayout<task_vm_info_data_t>.stride / MemoryLayout<integer_t>.stride)
        let status = withUnsafeMutablePointer(to: &stats) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        XCTAssertEqual(status, KERN_SUCCESS)
        XCTAssertEqual(text.string, string)
        XCTAssertFalse(window.isVisible || window.isKeyWindow)
        XCTAssertEqual(preview.previewFile.retry?.superview === text, mode == "button")
        print("NOTICE_PART", mode, elapsed, stats.ledger_phys_footprint_peak, stats.phys_footprint)
    }
}
