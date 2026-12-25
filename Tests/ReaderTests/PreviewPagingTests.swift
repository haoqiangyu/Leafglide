import AppKit
import ReaderCore
import XCTest

@testable import ReaderPreview

extension QuickLookTests {
    func testPageCoverageAndUnicode() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".md")
        defer { try? FileManager.default.removeItem(at: url) }
        let stride = PreviewSlice.strideBytes
        let family = "👩🏽‍💻e\u{301}汉字"
        let text = String(repeating: "a", count: stride - 3) + String(repeating: family, count: 40_000)
        for sample in [
            text, String(repeating: "一段话\r\n\r\n", count: 110_000),
            String(repeating: "x\r", count: 275_000),
            String(repeating: "y", count: stride * 2 + (24 << 10) + 1),
        ] {
            let original = Data(sample.utf8)
            try original.write(to: url)
            let first = try PreviewSlice.read(url, index: 0)
            var joined = Data()
            for i in 0..<first.count {
                let part = try PreviewSlice.read(url, index: i, matching: first.stamp)
                XCTAssertEqual(joined.count, part.range.lowerBound)
                XCTAssertLessThanOrEqual(part.bytes.count, stride + (36 << 10))
                XCTAssertEqual(Data(part.raw.utf8), part.bytes)
                XCTAssertFalse(part.raw.hasPrefix("\n"))
                if sample == text && i > 0 {
                    XCTAssertTrue(["👩🏽‍💻", "e\u{301}", "汉", "字"].contains(String(part.raw.first!)))
                }
                joined.append(part.bytes)
            }
            XCTAssertEqual(joined, original)
            XCTAssertThrowsError(try PreviewSlice.read(url, index: first.count))
            XCTAssertThrowsError(try PreviewSlice.read(url, index: 0, cancelled: { true })) {
                XCTAssertTrue($0 is CancellationError)
            }
            try Data("changed".utf8).write(to: url, options: .atomic)
            XCTAssertThrowsError(try PreviewSlice.read(url, index: 1, matching: first.stamp)) {
                guard case Failure.unstable = $0 else { return XCTFail() }
            }
        }
    }

    @MainActor private func waitForSection(_ preview: LeafglidePreview) {
        let deadline = Date(timeIntervalSinceNow: 4)
        while preview.stream?.pending != nil && Date() < deadline {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.003))
        }
        XCTAssertFalse(preview.stream?.pending != nil)
    }

    @MainActor func testReaderStreamResumesBeyondSnapshotBudget() throws {
        _ = NSApplication.shared
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".md")
        defer { try? FileManager.default.removeItem(at: url) }
        let size = (5 << 30) + 127
        let tail = Data((String(repeating: "## 章节\n\n正文内容 🧭\n\n", count: 6000) + "END").utf8)
        try Data().write(to: url)
        let file = try FileHandle(forWritingTo: url)
        try file.seek(toOffset: UInt64(size - tail.count))
        try file.write(contentsOf: tail)
        try file.close()
        for raw in [false, true] {
            let viewer = LeafglidePreview()
            let page = try LeafglidePreview.prepareStream(
                url, bytes: size, progress: 1, source: raw, language: .english, op: BlockOperation(), width: 720)
            XCTAssertEqual(page.index, page.count - 1)
            XCTAssertEqual(page.source, raw)
            var progress = 0.0
            viewer.onProgress = { progress = $0 }
            viewer.display(page, url: url, language: .english)
            viewer.view.setFrameSize(NSSize(width: 510, height: 380))
            viewer.view.layoutSubtreeIfNeeded()
            waitForSection(viewer)
            XCTAssertEqual(progress, 1)
            let stream = try XCTUnwrap(viewer.stream)
            XCTAssertEqual(stream.index, page.index)
            XCTAssertEqual(stream.frame.width, stream.enclosingScrollView?.contentSize.width)
            XCTAssertEqual(try body(viewer).frame.width, stream.frame.width)
            XCTAssertTrue(try body(viewer).string.contains("END"))
            XCTAssertEqual(try body(viewer).string.contains("## "), raw)
            stream.scrollTo(stream.top(page.index - 2))
            waitForSection(viewer)
            XCTAssertLessThan(progress, 1)
            XCTAssertLessThanOrEqual(stream.views.count, 3)
            viewer.viewWillDisappear()
        }
        let operation = BlockOperation()
        operation.cancel()
        XCTAssertThrowsError(try LeafglidePreview.prepareStream(
            url, bytes: size, progress: 0, source: false, language: .english, op: operation, width: 720)
        ) { XCTAssertTrue($0 is CancellationError) }
    }

    @MainActor func testPagedQuickLookEndAndReplacement() throws {
        _ = NSApplication.shared
        let preview = LeafglidePreview()
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1060, height: 820),
            styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentViewController = preview
        let text = try body(preview)
        let pager = preview.previewFile
        show(file("C03"), in: preview)
        XCTAssertGreaterThan(pager.count, 90)
        let stream = try XCTUnwrap(preview.stream)
        let scroll = try XCTUnwrap(stream.enclosingScrollView)
        XCTAssertTrue(scroll.documentView === stream)
        scroll.contentView.scroll(to: NSPoint(x: 0, y: stream.frame.height - scroll.contentSize.height))
        waitForSection(preview)
        XCTAssertEqual(stream.index, pager.count - 1)
        XCTAssertTrue(try body(preview).string.contains("GLIDE-END"))
        XCTAssertEqual(scroll.contentView.bounds.maxY, stream.frame.height, accuracy: 1)
        stream.scrollTo(stream.top(1))
        XCTAssertNotNil(stream.pending)
        show(file("C01"), in: preview)
        XCTAssertEqual(pager.count, 0)
        XCTAssertTrue(text.string.contains("GLIDE-END"))
        XCTAssertEqual(pager.title, "C01.md")
        XCTAssertFalse(window.isVisible)
    }

    @MainActor func testPagingSparseFileAndSourceFallback() throws {
        _ = NSApplication.shared
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".md")
        defer { try? FileManager.default.removeItem(at: url) }
        let chunk = Data(repeating: 65, count: 160 << 10)
        try chunk.write(to: url)
        let handle = try FileHandle(forWritingTo: url)
        try handle.seek(toOffset: 5 << 30)
        try handle.write(contentsOf: chunk)
        try handle.write(contentsOf: Data("END-AT-5-GIB".utf8))
        try handle.close()
        let preview = LeafglidePreview()
        let text = try body(preview)
        show(url, in: preview)
        let pager = preview.previewFile
        XCTAssertGreaterThan(pager.count, 50_000)
        XCTAssertTrue(pager.source)
        XCTAssertTrue(text.string.hasPrefix("AAA"))
        let stream = try XCTUnwrap(preview.stream)
        let first = try XCTUnwrap(stream.views[0])
        let clip = try XCTUnwrap(stream.enclosingScrollView?.contentView)
        for _ in 0..<100 { stream.advance(by: 0.5) }
        XCTAssertEqual(clip.bounds.minY - first.frame.minY, 50, accuracy: 1)
        for _ in 0..<100 { stream.advance(by: -0.5) }
        XCTAssertEqual(clip.bounds.minY - first.frame.minY, 0, accuracy: 1)
        stream.scrollTo(stream.frame.height)
        waitForSection(preview)
        XCTAssertTrue(try body(preview).string.hasSuffix("END-AT-5-GIB"))
        try Data("replacement".utf8).write(to: url, options: .atomic)
        stream.scrollTo(0)
        waitForSection(preview)
        XCTAssertTrue(pager.retry?.isEnabled == true)
        XCTAssertFalse(text.string.contains("END-AT-5-GIB"))
    }

    @MainActor func testTableWithoutHeaderInNextSection() throws {
        _ = NSApplication.shared
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".md")
        defer { try? FileManager.default.removeItem(at: url) }
        let rows = String(repeating: "| 导航 | 100% | 中文项目 | 2026 |\n", count: 31000)
        try Data(("| 模块 | 进度 | 名称 | 年份 |\n|---|---|---|---|\n" + rows).utf8).write(to: url)
        let preview = LeafglidePreview()
        show(url, in: preview)
        let stream = try XCTUnwrap(preview.stream)
        let first = try XCTUnwrap(stream.views[0])
        let edge = first.frame.maxY
        stream.scrollTo(edge - 1000)
        waitForSection(preview)
        XCTAssertEqual(try XCTUnwrap(stream.views[1]).frame.minY, edge, accuracy: 1)
        XCTAssertEqual(stream.visibleRect.minY, edge - 1000, accuracy: 1)
        stream.scrollTo(edge + 2)
        XCTAssertEqual(stream.index, 1)
        let content = try body(preview).string
        let rowsInSlice = try PreviewSlice.read(url, index: 1).raw.split(separator: "\n").count
        XCTAssertGreaterThan(rowsInSlice, 300)
        XCTAssertEqual(content.split(separator: "\n").count, rowsInSlice)
        XCTAssertTrue(content.contains("中文项目"))
    }

    @MainActor func testNativeScrollRangeDoesNotDriftWithMixedContent() throws {
        _ = NSApplication.shared
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".md")
        defer { try? FileManager.default.removeItem(at: url) }
        let unit = PreviewSlice.strideBytes
        func section(_ line: String) -> String {
            let size = line.utf8.count
            return String(repeating: line, count: (unit - 2) / size)
                + String(repeating: "x", count: (unit - 2) % size) + "\n\n"
        }
        let pair = section(String(repeating: "中文", count: 128) + "\n\n") + section("- a short item\n")
        let data = Data((String(repeating: pair, count: 24) + String(repeating: "Z", count: 10000)).utf8)
        try data.write(to: url)
        let preview = LeafglidePreview()
        show(url, in: preview)
        let flow = try XCTUnwrap(preview.stream)
        let scroll = try XCTUnwrap(flow.enclosingScrollView)
        let clip = scroll.contentView
        let bar = try XCTUnwrap(scroll.verticalScroller)
        let height = flow.frame.height
        let knob = bar.knobProportion
        var heights = [CGFloat]()
        for fraction: CGFloat in [0.1, 0.5, 0.9, 0.31, 0.99, 1, 0] {
            // Exercise AppKit's clip change notification directly, without scrollTo.
            let y = ((height - clip.bounds.height) * fraction).rounded()
            clip.scroll(to: NSPoint(x: 0, y: y))
            scroll.reflectScrolledClipView(clip)
            waitForSection(preview)
            let expected = min(preview.previewFile.count - 1, Int(CGFloat(data.count) * fraction / CGFloat(unit)))
            XCTAssertEqual(flow.index, expected)
            XCTAssertEqual(flow.frame.height, height)
            XCTAssertEqual(bar.knobProportion, knob, accuracy: 0.000001)
            XCTAssertEqual(bar.doubleValue, fraction, accuracy: 1 / (height - clip.bounds.height))
            XCTAssertEqual(clip.bounds.minY, y, accuracy: 0.5)
            let view = try XCTUnwrap(flow.views[flow.index])
            XCTAssertTrue(view.frame.intersects(clip.bounds))
            heights.append(view.frame.height)
            if fraction == 1 { XCTAssertEqual(view.frame.maxY, clip.bounds.maxY, accuracy: 1) }
            XCTAssertLessThanOrEqual(flow.views.count, 3)
        }
        XCTAssertGreaterThan(heights.max()!, heights.min()! * 2)
    }

    @MainActor func testPreciseWheelCrossesSeamsInBothDirections() throws {
        _ = NSApplication.shared
        let preview = LeafglidePreview()
        show(file("C03"), in: preview)
        let flow = try XCTUnwrap(preview.stream)
        let clip = try XCTUnwrap(flow.enclosingScrollView?.contentView)
        flow.scrollTo(flow.top(1) - 120)
        waitForSection(preview)
        let first = try XCTUnwrap(flow.views[0])
        let second = try XCTUnwrap(flow.views[1])
        for delta: Int32 in [72, 72, 72, -72, -72, -72] {
            let cg = try XCTUnwrap(
                CGEvent(
                    scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: -delta, wheel2: 0,
                    wheel3: 0))
            let event = try XCTUnwrap(NSEvent(cgEvent: cg))
            let before = clip.bounds.minY - first.frame.minY
            try XCTUnwrap(flow.views[flow.index]).scrollWheel(with: event)
            XCTAssertEqual(clip.bounds.minY - first.frame.minY, before + CGFloat(delta), accuracy: 1)
            XCTAssertEqual(first.frame.maxY, second.frame.minY, accuracy: 0.5)
            XCTAssertTrue(first.frame.union(second.frame).contains(clip.bounds))
        }
        XCTAssertEqual(flow.index, 0)
    }

    @MainActor func testPageMeasurement() throws {
        _ = NSApplication.shared
        let preview = LeafglidePreview()
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1060, height: 820),
            styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentViewController = preview
        let env = ProcessInfo.processInfo.environment
        let url = env["LEAF_PAGED_INPUT"].map { URL(fileURLWithPath: $0) } ?? file("C15-A")
        let bar = preview.previewFile
        let runs = Int(env["LEAF_PAGED_ROUNDS"] ?? "") ?? 1
        var count = 0
        for i in 0..<runs {
            try autoreleasepool {
                let start = CACurrentMediaTime()
                if i == 0 || env["LEAF_PAGED_SEEK"] == nil {
                    show(url, in: preview)
                    count = bar.count
                } else {
                    let target = i == runs - 1 ? count - 1 : i % count
                    let stream = try XCTUnwrap(preview.stream)
                    stream.scrollTo(stream.top(target) + 1)
                    waitForSection(preview)
                    XCTAssertEqual(stream.index, target)
                    XCTAssertLessThanOrEqual(stream.views.count, 3)
                }
                preview.view.layoutSubtreeIfNeeded()
                window.display()
                CATransaction.flush()
                let elapsed = CACurrentMediaTime() - start
                XCTAssertFalse(window.isVisible || window.isKeyWindow)
                XCTAssertGreaterThan(bar.count, 1)
                let text = try body(preview)
                XCTAssertFalse(text.string.isEmpty)
                XCTAssertLessThan(text.string.utf16.count, 300_000)
                var usage = task_vm_info_data_t()
                var n = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.stride / 4)
                let status = withUnsafeMutablePointer(to: &usage) { ptr in
                    ptr.withMemoryRebound(to: integer_t.self, capacity: Int(n)) {
                        task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &n)
                    }
                }
                XCTAssertEqual(status, KERN_SUCCESS)
                print(
                    "SECTION", i, preview.stream?.index ?? 0, bar.count, bar.source, elapsed * 1000,
                    usage.phys_footprint,
                    usage.ledger_phys_footprint_peak)
                fflush(stdout)
                if let path = env["LEAF_PAGED_SCREEN"], i == 0 {
                    let view = preview.view
                    let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
                    view.cacheDisplay(in: view.bounds, to: rep)
                    try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
                }
            }
        }
    }

    @MainActor func testContinuousPreviewKeepsAnchorThroughReversalAndRapidSeeks() throws {
        _ = NSApplication.shared
        let preview = LeafglidePreview()
        defer {
            preview.viewWillDisappear()
            preview.viewDidDisappear()
        }
        show(file("C03"), in: preview)
        let flow = try XCTUnwrap(preview.stream)
        let scroll = try XCTUnwrap(flow.enclosingScrollView)
        let clip = scroll.contentView
        for i in [1, 2, 3, 4, 3, 2, 1, 0] {
            flow.scrollTo(flow.top(i) + 140)
            waitForSection(preview)
            XCTAssertEqual(flow.index, i)
            XCTAssertEqual(clip.bounds.minY - flow.top(i), 140, accuracy: 1)
            XCTAssertTrue(try XCTUnwrap(flow.views[i]).frame.intersects(clip.bounds))
            XCTAssertLessThanOrEqual(flow.subviews.count, 3)
            XCTAssertEqual(flow.subviews.count, flow.views.count)
        }
        for step in [0.98, 0.11, 0.83, 0.31] { flow.scrollTo(flow.bounds.height * step) }
        let target = flow.index
        waitForSection(preview)
        XCTAssertEqual(flow.index, target)
        XCTAssertNotNil(flow.views[target])
        XCTAssertEqual(preview.view.subviews.count, 1)
        XCTAssertTrue(scroll.hasVerticalScroller)
        XCTAssertFalse(scroll.hasHorizontalScroller)
        preview.viewWillDisappear()
        preview.viewDidDisappear()
        XCTAssertTrue(flow.views.isEmpty)
        XCTAssertNil(flow.pending)
    }
}
