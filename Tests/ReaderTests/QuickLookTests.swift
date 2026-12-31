import AppKit
import CryptoKit
import ReaderCore
import XCTest

@testable import ReaderPreview

final class QuickLookTests: XCTestCase {
    func file(_ name: String) -> URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Fixtures/generated/\(name).md")
    }

    @MainActor func body(_ preview: LeafglidePreview) throws -> NSTextView {
        let scroll = try XCTUnwrap(preview.view.subviews.compactMap { $0 as? NSScrollView }.first)
        if let flow = preview.stream {
            return try XCTUnwrap(flow.views[flow.index])
        }
        return try XCTUnwrap(scroll.documentView as? NSTextView)
    }

    @MainActor func show(_ url: URL, in preview: LeafglidePreview) {
        let ready = expectation(description: "preview \(url.lastPathComponent)")
        preview.preparePreviewOfFile(at: url) { error in
            XCTAssertNil(error)
            ready.fulfill()
        }
        wait(for: [ready], timeout: 6)
    }

    @MainActor func testQuickLookRapidReplacement() throws {
        _ = NSApplication.shared
        let preview = LeafglidePreview()
        let done = expectation(description: "each Quick Look request finishes once")
        done.expectedFulfillmentCount = 32
        done.assertForOverFulfill = true
        var completed = Set<Int>()
        for index in 0..<32 {
            preview.preparePreviewOfFile(at: file(index == 31 ? "C01" : "C02")) { error in
                XCTAssertTrue(Thread.isMainThread)
                XCTAssertNil(error)
                XCTAssertTrue(completed.insert(index).inserted)
                done.fulfill()
            }
            if index == 15 { preview.viewWillDisappear() }
        }
        wait(for: [done], timeout: 6)
        XCTAssertEqual(completed.count, 32)
        let text = try body(preview)
        XCTAssertTrue(text.string.contains("GLIDE-END"))
        XCTAssertLessThan(text.string.utf8.count, 120000)
    }

    @MainActor func testQuickLookOversizeMissingAndRecovery() throws {
        _ = NSApplication.shared
        let preview = LeafglidePreview()
        for name in ["C03", "nonexistent"] {
            show(file(name), in: preview)
            let text = try body(preview)
            if name == "C03" {
                XCTAssertGreaterThan(preview.previewFile.count, 1)
                XCTAssertGreaterThan(text.string.utf16.count, 1000)
            } else { XCTAssertTrue(text.string.contains("Leafglide")) }
            XCTAssertFalse(text.string.contains("GLIDE-END"))
            if name == "nonexistent" { XCTAssertLessThan(text.string.count, 150) }
            XCTAssertFalse(text.isEditable)
        }
        show(file("C12-N"), in: preview)
        let text = try body(preview)
        XCTAssertTrue(text.string.contains("flowchart"))
        XCTAssertNil(text.textStorage?.attribute(.attachment, at: 0, effectiveRange: nil))
    }

    @MainActor func testLongLineClipboardAndReuse() throws {
        _ = NSApplication.shared
        let preview = LeafglidePreview()
        let view = try XCTUnwrap(try body(preview) as? PreviewTextView)
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let pattern =
            String(repeating: "a", count: 4095) + "👩🏽‍💻"
            + String(repeating: "e\u{301}汉字𐍈", count: 1800)
        let value = pattern + "\r\n" + String(repeating: "汉字 🙂 ", count: 1800) + "\n\nFin"
        let layout = try PreviewLayout(NSAttributedString(string: value))
        view.present(layout)
        XCTAssertGreaterThan(view.breaks.count, 3)
        let visible = view.string as NSString
        for cut in view.breaks {
            XCTAssertEqual(visible.character(at: cut), 10)
            let original = cut - view.breaks.count(in: 0..<cut)
            XCTAssertEqual((value as NSString).rangeOfComposedCharacterSequence(at: original).location, original)
        }
        view.setSelectedRange(NSRange(location: 0, length: visible.length))
        XCTAssertEqual(view.writablePasteboardTypes, [.string])
        XCTAssertTrue(view.writeSelection(to: board, types: view.writablePasteboardTypes))
        XCTAssertEqual(try XCTUnwrap(board.string(forType: .string)).utf8.map { $0 }, Array(value.utf8))
        let cut = try XCTUnwrap(view.breaks.first)
        view.setSelectedRange(NSRange(location: cut - 4, length: 5 + "👩🏽‍💻".utf16.count))
        XCTAssertTrue(view.writeSelection(to: board, types: view.writablePasteboardTypes))
        XCTAssertEqual(board.string(forType: .string), "aaaa👩🏽‍💻")
        XCTAssertEqual(view.original(NSRange(location: cut, length: 1)), "")
        show(file("C01"), in: preview)
        XCTAssertTrue(view.breaks.isEmpty)
        XCTAssertTrue(view.string.contains("GLIDE-END"))
    }

    func testPreviewBoundariesAndCancellation() throws {
        for count in [0, 4095, 4096, 4097, 8192, 8193] {
            let text = String(repeating: "a", count: count)
            let layout = try PreviewLayout(NSAttributedString(string: text))
            XCTAssertEqual(layout.display.string.replacingOccurrences(of: "\n", with: ""), text)
            XCTAssertEqual(layout.breaks.count, max(0, (count - 1) / 4096))
        }
        let large = NSAttributedString(string: String(repeating: "abcdefgh ", count: 9000))
        XCTAssertThrowsError(try PreviewLayout(large, cancelled: { true })) {
            XCTAssertTrue($0 is CancellationError)
        }
    }

    func testImageProbeAndDecodeBudgets() throws {
        let url = file("C01")
        var items = PreviewImages(document: url)
        for _ in 0..<100 {
            guard case .remote = items.item("https://example.invalid/p.png") else { return XCTFail() }
            guard case .remote = items.item("http://example.invalid/p.png") else { return XCTFail() }
        }
        XCTAssertEqual(items.probes, 0)
        for _ in 0..<100 {
            guard case .unavailable = items.item("missing.png") else { return XCTFail() }
        }
        XCTAssertEqual(items.probes, 1)
        for i in 0..<30 { _ = items.item("missing-\(i).png") }
        XCTAssertEqual(items.probes, 16)
        guard case .limited = items.item("good.png") else { return XCTFail() }
        var fresh = PreviewImages(document: url)
        for _ in 0..<5 {
            guard case .thumbnail(let image) = fresh.item("good.png") else { return XCTFail() }
            XCTAssertLessThanOrEqual(max(image.width, image.height), 900)
        }
        XCTAssertEqual(fresh.probes, 1)
        guard case .limited = fresh.item("good.png") else { return XCTFail() }
    }

    @MainActor func testInlineResourceOrderAndFallback() throws {
        _ = NSApplication.shared
        let parent = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: parent) }
        try FileManager.default.copyItem(
            at: file("C01").deletingLastPathComponent().appendingPathComponent("good.png"),
            to: parent.appendingPathComponent("good.png"))
        let path = parent.appendingPathComponent("sample.md")
        let source =
            (1...6).map { "![item\($0)](good.png)" }.joined(separator: " ")
            + "\n\nInline $x$.\n\n$$y^2$$\n\nFINAL"
        try Data(source.utf8).write(to: path)
        let preview = LeafglidePreview()
        show(path, in: preview)
        let body = try body(preview).string
        // Five local thumbnails and two rendered formulas.
        XCTAssertEqual(body.filter { $0 == "\u{fffc}" }.count, 7)
        XCTAssertFalse(body.contains("item1"))
        XCTAssertTrue(body.contains("item6"))
        XCTAssertFalse(body.contains("$x$"))
        XCTAssertFalse(body.contains("TeX"))
        XCTAssertFalse(body.contains("$$y^2$$"))
        XCTAssertTrue(body.contains("FINAL"))
    }

    func testPreviewBlockLimitIsIndependentOfReader() throws {
        let line = "Small block.\n\n"
        let input = String(repeating: line, count: 12_000)
        let bounded = try Source(Data(input.utf8), url: file("budget"))
        XCTAssertEqual(try MarkdownAdapter.preview(bounded, cancelled: { false }).blocks.count, 12_000)
        let over = try Source(Data((input + line).utf8), url: file("budget"))
        XCTAssertThrowsError(try MarkdownAdapter.preview(over, cancelled: { false })) { error in
            guard case Failure.complexity = error else { return XCTFail("Expected complexity feedback") }
        }
        XCTAssertEqual(try MarkdownAdapter.parse(over).blocks.count, 12_001)
    }

    func testPreviewErrorsAreDistinctAndLocalized() {
        let conditions: [Failure] = [
            .encoding, .complexity, .unstable, .missing, .permission, .unreadable,
        ]
        for zh in [true, false] {
            let messages = conditions.map { PreviewNotice($0, language: zh ? .chinese : .english).display.string }
            XCTAssertEqual(Set(messages).count, conditions.count)
            XCTAssertTrue(messages.allSatisfy { $0.contains("Leafglide") && $0.count < 150 })
            XCTAssertTrue(messages[0].contains("UTF-8"))
            XCTAssertFalse(messages.contains { $0.contains("1 MiB") })
        }
    }

    @MainActor func testPreviewMetrics() throws {
        let env = ProcessInfo.processInfo.environment
        let id = env["LEAF_QUICK_CASE"] ?? "C01"
        let repeats = min(100, max(1, Int(env["LEAF_QUICK_ROUNDS"] ?? "") ?? 1))
        let url = file(id)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        _ = NSApplication.shared
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 760, height: 660), styleMask: [.borderless],
            backing: .buffered, defer: false)
        let preview = LeafglidePreview()
        window.contentViewController = preview
        let text = try body(preview)
        for index in 0..<repeats {
            autoreleasepool {
                let start = CACurrentMediaTime()
                show(url, in: preview)
                let parsed = CACurrentMediaTime()
                window.contentView?.layoutSubtreeIfNeeded()
                window.display()
                CATransaction.flush()
                let displayed = CACurrentMediaTime()
                let value =
                    (text as? PreviewTextView)?.original(NSRange(location: 0, length: text.string.utf16.count))
                    ?? text.string
                let digest = SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
                var stats = task_vm_info_data_t()
                var n = mach_msg_type_number_t(
                    MemoryLayout<task_vm_info_data_t>.stride / MemoryLayout<integer_t>.stride)
                let status = withUnsafeMutablePointer(to: &stats) { ptr in
                    ptr.withMemoryRebound(to: integer_t.self, capacity: Int(n)) {
                        task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &n)
                    }
                }
                XCTAssertEqual(status, KERN_SUCCESS)
                let record: [String: Any] = [
                    "round": index, "prepared": (parsed - start) * 1000, "displayed": (displayed - start) * 1000,
                    "length": value.utf16.count, "digest": digest, "end": value.contains("GLIDE-END"),
                    "peak": Double(stats.ledger_phys_footprint_peak) / 1_048_576,
                    "live": Double(stats.phys_footprint) / 1_048_576,
                ]
                XCTAssertFalse(text.isEditable)
                XCTAssertNotNil(text.textLayoutManager)
                print(
                    "PREVIEW "
                        + String(decoding: try! JSONSerialization.data(withJSONObject: record), as: UTF8.self))
                fflush(stdout)
            }
        }
    }

    @MainActor func testQuickLookC01() throws {
        _ = NSApplication.shared
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 760, height: 660), styleMask: [.borderless],
            backing: .buffered, defer: false)
        let preview = LeafglidePreview()
        window.contentViewController = preview
        let text = try body(preview)
        let samples = ProcessInfo.processInfo.environment["LEAF_QL_BENCH"] == "1" ? 30 : 1
        for i in 0..<samples {
            let start = CACurrentMediaTime()
            show(file("C01"), in: preview)
            window.contentView?.layoutSubtreeIfNeeded()
            window.display()
            CATransaction.flush()
            print("QLHOST \(i) \((CACurrentMediaTime()-start)*1000)")
            XCTAssertTrue(text.string.contains("GLIDE-END"))
            XCTAssertFalse(text.isEditable)
            XCTAssertNotNil(text.textLayoutManager)
        }
    }
}

extension QuickLookTests {
    @MainActor func testPreviewOnlyShowsControlsWhenNeeded() throws {
        _ = NSApplication.shared
        let preview = LeafglidePreview()
        let bar = preview.previewFile
        for key in ["C01", "C03", "C13-invalid", "not-found", "C01"] {
            show(file(key), in: preview)
            preview.view.layoutSubtreeIfNeeded()
            XCTAssertEqual(preview.view.subviews.count, 1)
            XCTAssertEqual(preview.view.subviews.first?.frame, preview.view.bounds)
            XCTAssertEqual(bar.count > 1, key == "C03")
        }
        preview.viewWillDisappear()
        XCTAssertEqual(preview.view.subviews.count, 1)
        XCTAssertEqual(bar.count, 0)
    }

    @MainActor func testPreviewReplacementClearsStreamBeforeCompletion() throws {
        _ = NSApplication.shared
        let preview = LeafglidePreview()
        show(file("C01"), in: preview)
        let complete = expectation(description: "replacements")
        complete.expectedFulfillmentCount = 2
        complete.assertForOverFulfill = true
        for key in ["S03", "C03"] {
            preview.preparePreviewOfFile(at: file(key)) { _ in complete.fulfill() }
            XCTAssertEqual(preview.view.subviews.count, 1)
        }
        wait(for: [complete], timeout: 6)
        XCTAssertEqual(preview.previewFile.title, "C03.md")
        XCTAssertEqual(PreviewNotice(Failure.complexity, language: .chinese).action, .reader)
        XCTAssertEqual(PreviewNotice(Failure.permission, language: .chinese).action, .retry)
        XCTAssertEqual(PreviewNotice(Failure.unstable, language: .chinese).action, .retry)
        preview.viewWillDisappear()
        XCTAssertEqual(preview.view.subviews.count, 1)
    }

    @MainActor func testPreviewNavigationInNarrowWindows() throws {
        _ = NSApplication.shared
        let preview = LeafglidePreview()
        show(file("C03"), in: preview)
        let panel = preview.view
        let scroll = try XCTUnwrap(panel.subviews.first as? NSScrollView)
        for width in [760, 320, 480] {
            panel.frame.size = NSSize(width: width, height: 420)
            panel.layoutSubtreeIfNeeded()
            XCTAssertEqual(panel.subviews.count, 1)
            XCTAssertEqual(scroll.frame, panel.bounds)
            XCTAssertTrue(scroll.hasVerticalScroller)
            XCTAssertFalse(scroll.hasHorizontalScroller)
            XCTAssertTrue(scroll.documentView === preview.stream)
        }
    }
    @MainActor func testPreviewRespectsHostSize() throws {
        _ = NSApplication.shared
        for (name, width, height, dark, key, _) in [
            ("standard", 760, 600, false, "C01", false), ("narrow", 340, 400, true, "C03", false),
            ("guide", 340, 400, false, "C01", true), ("fail", 340, 400, false, "C13-invalid", false),
        ] {
            let preview = LeafglidePreview()
            let w = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: width, height: height), styleMask: [.borderless],
                backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            w.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            w.contentView!.addSubview(preview.view)
            preview.view.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                preview.view.leadingAnchor.constraint(equalTo: w.contentView!.leadingAnchor),
                preview.view.topAnchor.constraint(equalTo: w.contentView!.topAnchor),
                preview.view.widthAnchor.constraint(equalToConstant: CGFloat(width)),
                preview.view.heightAnchor.constraint(equalToConstant: CGFloat(height)),
            ])
            w.setContentSize(NSSize(width: width, height: height))
            defer { w.close() }
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: root) }
            let url = root.appendingPathComponent(key == "C03" ? "技术方案 · Markdown 与阅读器测试 2026-12.md" : "产品设计.md")
            try FileManager.default.copyItem(at: file(key), to: url)
            show(url, in: preview)
            let panel = preview.view
            w.contentView!.layoutSubtreeIfNeeded()
            w.display()
            CATransaction.flush()
            XCTAssertEqual(panel.bounds.size, NSSize(width: width, height: height))
            let text = try body(preview)
            XCTAssertLessThanOrEqual(text.frame.width, panel.bounds.width)
            let scroll = try XCTUnwrap(text.enclosingScrollView)
            if key == "C13-invalid" {
                XCTAssertEqual(preview.view.subviews.count, 1)
                let retry = try XCTUnwrap(preview.previewFile.retry)
                XCTAssertTrue(retry.isEnabled && !retry.isHidden)
                XCTAssertTrue(scroll.frame.contains(retry.convert(retry.bounds, to: panel)))
            } else {
                XCTAssertEqual(scroll.frame, panel.bounds)
            }
            XCTAssertGreaterThan(scroll.frame.height, CGFloat(height) - 100)
            if let output = ProcessInfo.processInfo.environment["LEAF_PREVIEW_IMAGES"] {
                let rep = try XCTUnwrap(panel.bitmapImageRepForCachingDisplay(in: panel.bounds))
                panel.cacheDisplay(in: panel.bounds, to: rep)
                let data = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
                try data.write(
                    to: URL(fileURLWithPath: output).appendingPathComponent("preview-" + name + ".png"))
            }
        }
    }
}

extension QuickLookTests {
    @MainActor func testQuickLookReadingHierarchyAndContent() throws {
        _ = NSApplication.shared
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("产品周报.md")
        let source = """
            # 产品周报 · 第 12 期

            我们完成了 **阅读体验** 的新一轮测试，以下是本周重点。

            ## 阅读清单

            - [x] 确认文档入口与文件类型
            - [x] 核对宽表格的滚动和复制
            - [ ] 在深色模式下检查代码可读性

            ## 数据概览

            | 文档 | 数量 | 负责人 |
            | --- | ---: | --- |
            | 设计笔记 | 28 | 产品组 |
            | 项目说明 | 42 | 研发组 |
            | 用户手册 | 16 | 内容组 |

            > 链接文字与段落应当便于快速扫描。

            ## 代码片段

            ~~~swift
            let title = "Leafglide"
            print(title)
            ~~~
            """
        try Data(source.utf8).write(to: url)
        for dark in [false, true] {
            let preview = LeafglidePreview()
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 700),
                styleMask: .borderless, backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            defer { w.close() }
            w.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            w.contentViewController = preview
            w.setContentSize(NSSize(width: 720, height: 700))
            show(url, in: preview)
            let text = try body(preview)
            let storage = try XCTUnwrap(text.textStorage)
            func attributes(_ label: String) throws -> [NSAttributedString.Key: Any] {
                let index = (storage.string as NSString).range(of: label).location
                guard index != NSNotFound else { throw CocoaError(.fileReadCorruptFile) }
                return storage.attributes(at: index, effectiveRange: nil)
            }
            let h = try XCTUnwrap(attributes("产品周报")[.font] as? NSFont)
            let sub = try XCTUnwrap(attributes("数据概览")[.font] as? NSFont)
            let plain = try XCTUnwrap(attributes("我们")[.font] as? NSFont)
            XCTAssertGreaterThan(h.pointSize, sub.pointSize)
            XCTAssertGreaterThan(sub.pointSize, plain.pointSize)
            let table = try XCTUnwrap(attributes("负责人")[.paragraphStyle] as? NSParagraphStyle)
            XCTAssertEqual(table.tabStops.map(\.alignment), [.right, .left])
            for sample in ["负责人", "print(title)"] {
                let color = try XCTUnwrap(attributes(sample)[.backgroundColor] as? NSColor)
                var green: CGFloat = -1
                w.effectiveAppearance.performAsCurrentDrawingAppearance {
                    green = color.usingColorSpace(.sRGB)?.greenComponent ?? -1
                }
                XCTAssertGreaterThanOrEqual(green, 0)
                XCTAssertTrue(dark ? green > 0.8 : green < 0.5, sample)
            }
            XCTAssertNil(try attributes("研发组")[.backgroundColor])
            XCTAssertFalse(storage.string.contains("~~~"))
            XCTAssertFalse(storage.string.contains("**"))
            XCTAssertTrue(storage.string.contains("设计笔记\t28\t产品组"))
            if let output = ProcessInfo.processInfo.environment["LEAF_PREVIEW_IMAGES"] {
                let v = preview.view
                v.layoutSubtreeIfNeeded()
                let rep = try XCTUnwrap(v.bitmapImageRepForCachingDisplay(in: v.bounds))
                v.cacheDisplay(in: v.bounds, to: rep)
                let data = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
                let name = dark ? "notes-dark.png" : "notes-light.png"
                try data.write(to: URL(fileURLWithPath: output).appendingPathComponent(name))
            }
        }
    }
}

extension QuickLookTests {
    @MainActor func testQuickLookReferenceSheet() throws {
        _ = NSApplication.shared
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("观测记录.md")
        let source = """
            # 城市河流 · 观测记录

            ## 现场清单

            - [x] 校准仪器，并在每天首次测量之前记录环境温度和设备编号。
              - 桥下采样
                - 记录水温、风向和溶解氧
                - 避开岸边回流
              - 在下游复测
            - [ ] 整理现场照片

            109. 复核记录，确保所有测点的编号与采样瓶上的标签对应。\\
                 有异常请保留样本。

            流量单位为 m<sup>3</sup>/s，溶解氧记作 O<sub>2</sub>。

            > [!WARNING]
            > 暴雨期间暂停采样。

            ## 采样结果

            | 站点 | 水温 | 流量 | 采样人 | 复核 |
            | --- | ---: | ---: | --- | --- |
            | 南桥 | 16.4 | 152 | 林晓 | 已完成 |
            | 旧码头 | 15.8 | 108 | 杨青 | 待复核 |

            数据仅供本次观测使用。
            """
        try Data(source.utf8).write(to: url)
        let preview = LeafglidePreview()
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 860),
                         styleMask: .borderless, backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        defer { w.close() }
        w.contentViewController = preview
        show(url, in: preview)
        let text = try XCTUnwrap(body(preview) as? PreviewTextView)
        let storage = try XCTUnwrap(text.textStorage)
        for (width, dark) in [(720, false), (356, true), (720, true)] {
            w.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            w.setContentSize(NSSize(width: width, height: 860))
            let v = preview.view
            v.layoutSubtreeIfNeeded()
            text.textLayoutManager?.ensureLayout(for: text.visibleRect)
            XCTAssertFalse(w.isVisible || w.isKeyWindow)
            let string = storage.string as NSString
            func attributes(_ word: String) throws -> [NSAttributedString.Key: Any] {
                let range = string.range(of: word)
                guard range.location != NSNotFound else { throw CocoaError(.fileReadCorruptFile) }
                return storage.attributes(at: range.location, effectiveRange: nil)
            }
            func indent(_ word: String) throws -> NSParagraphStyle {
                try XCTUnwrap(attributes(word)[.paragraphStyle] as? NSParagraphStyle)
            }
            let task = try indent("校准")
            let child = try indent("桥下")
            let third = try indent("记录水温")
            let numbered = try indent("109.")
            let next = try indent("有异常")
            XCTAssertGreaterThan(task.headIndent, task.firstLineHeadIndent)
            XCTAssertGreaterThan(child.firstLineHeadIndent, task.firstLineHeadIndent)
            XCTAssertGreaterThan(third.firstLineHeadIndent, child.firstLineHeadIndent)
            XCTAssertEqual(try indent("在下游").firstLineHeadIndent, child.firstLineHeadIndent)
            XCTAssertGreaterThan(numbered.headIndent, task.headIndent)
            XCTAssertEqual(next.firstLineHeadIndent, numbered.headIndent)
            XCTAssertGreaterThan(try XCTUnwrap(attributes("3/s")[.baselineOffset] as? CGFloat), 0)
            XCTAssertLessThan(try XCTUnwrap(attributes("2。")[.baselineOffset] as? CGFloat), 0)
            let stops = try indent("站点").tabStops
            XCTAssertEqual(stops.map(\.alignment), [.right, .right, .left, .left])
            XCTAssertEqual(stops[0].location > 120, width == 720)
            let manager = try XCTUnwrap(text.textLayoutManager)
            func rect(_ word: String) throws -> CGRect {
                let match = string.range(of: word)
                let start = try XCTUnwrap(manager.location(manager.documentRange.location, offsetBy: match.location))
                let end = try XCTUnwrap(manager.location(start, offsetBy: match.length))
                let segment = try XCTUnwrap(NSTextRange(location: start, end: end))
                var bounds = CGRect.null
                manager.enumerateTextSegments(in: segment, type: .standard, options: .rangeNotRequired) {
                    _, frame, _, _ in
                    bounds = bounds.union(frame)
                    return true
                }
                XCTAssertFalse(bounds.isNull)
                return bounds
            }
            XCTAssertEqual(try rect("复核记录").minX, try rect("有异常").minX, accuracy: 1)
            XCTAssertEqual(try rect("旧码头").minY, try rect("待复核").minY, accuracy: 1)
            XCTAssertEqual(try rect("已完成").minX, try rect("待复核").minX, accuracy: 1)
            XCTAssertLessThan(try rect("待复核").maxX, CGFloat(width) - 26)
            if let output = ProcessInfo.processInfo.environment["LEAF_PREVIEW_IMAGES"] {
                let rep = try XCTUnwrap(v.bitmapImageRepForCachingDisplay(in: v.bounds))
                v.cacheDisplay(in: v.bounds, to: rep)
                let data = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
                let name = "river-\(width)-\(dark ? "dark" : "light").png"
                try data.write(to: URL(fileURLWithPath: output).appendingPathComponent(name))
            }
        }
    }
}

extension QuickLookTests {
    @MainActor func testPreviewTableReflowKeepsContentsAndSelection() throws {
        _ = NSApplication.shared
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("预算.md")
        let header = "| 项目 | 进度 | 参与人员 | 备注 |\n| --- | ---: | :---: | --- |\n"
        let data = "| **预算报告** | 70% | 任青 | 这是没有删减的一条记录 │ A |"
        let tail = String(repeating: "测试原文 👩🏽‍💻 ", count: 680) + "末尾标记"
        let markdown = "## 排期\n\n" + header + data + "\n\n103. " + tail + "\n\n" + header + data
        try Data(markdown.utf8).write(to: url)
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 580),
                         styleMask: .borderless, backing: .buffered, defer: false)
        let preview = LeafglidePreview()
        w.isReleasedWhenClosed = false
        defer { w.close() }
        w.contentViewController = preview
        show(url, in: preview)
        let text = try XCTUnwrap(body(preview) as? PreviewTextView)
        let storage = try XCTUnwrap(text.textStorage)
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let all = NSRange(location: 0, length: storage.length)
        let full = text.original(all)
        let match = (storage.string as NSString).range(of: "预算报告\t70%\t任青")
        XCTAssertNotEqual(match.location, NSNotFound)
        XCTAssertFalse(text.breaks.isEmpty)
        XCTAssertTrue(full.contains(tail))
        for cut in text.breaks {
            let style = try XCTUnwrap(storage.attribute(.paragraphStyle, at: cut + 1, effectiveRange: nil)
                as? NSParagraphStyle)
            XCTAssertGreaterThan(style.headIndent, 15)
            XCTAssertEqual(style.firstLineHeadIndent, style.headIndent)
        }
        XCTAssertTrue(full.contains("记录 │ A"))
        text.setSelectedRange(match)
        for width in [320, 360, 800, 328, 800] {
            w.setContentSize(NSSize(width: width, height: 580))
            preview.view.layoutSubtreeIfNeeded()
            XCTAssertFalse(w.isVisible || w.isKeyWindow)
            XCTAssertEqual(storage.length, all.length)
            XCTAssertEqual(text.selectedRange(), match)
            XCTAssertEqual(text.original(match), "预算报告\t70%\t任青")
            XCTAssertEqual(text.original(all), full)
            let expected = width == 800 ? "预算报告\t70%\t任青" : "预算报告│70%│任青"
            XCTAssertEqual(storage.string.components(separatedBy: expected).count, 3)
            XCTAssertTrue(text.writeSelection(to: board, types: text.writablePasteboardTypes))
            XCTAssertEqual(board.string(forType: .string), "预算报告\t70%\t任青")
        }
        show(file("C01"), in: preview)
        XCTAssertFalse(text.string.contains("预算报告"))
        XCTAssertTrue(text.breaks.isEmpty)
        XCTAssertTrue(text.string.contains("GLIDE-END"))
    }
}

extension QuickLookTests {
    func testPreviewOmitsUnusedSourceCoordinates() throws {
        let table = "| 项目 | 进度 |\n| --- | ---: |\n" + String(repeating: "| 项目 | 98 |\n", count: 4000)
        let labels = """
            # 核查清单

            > [!CAUTION]
            > `index` 的值与 ![文件](chart.png) 对应。

            <details>
            <summary>更多</summary>
            <p>记录 H<sub>2</sub>O</p>
            </details>

            """ + "\n"
        let source = try Source(Data((labels + table).utf8), url: file("sample"))
        let preview = try MarkdownAdapter.preview(source) { false }
        let app = try MarkdownAdapter.parse(source)
        XCTAssertEqual(app.copy(), preview.copy())
        XCTAssertEqual(app.blocks.count, preview.blocks.count)
        XCTAssertGreaterThan(app.blocks.reduce(0) { $0 + $1.mappings.count }, 8000)
        XCTAssertTrue(preview.blocks.allSatisfy { $0.mappings.isEmpty })
        XCTAssertEqual(app.blocks.map { $0.spans.count }, preview.blocks.map { $0.spans.count })
        XCTAssertEqual(app.blocks.map(\.range), preview.blocks.map(\.range))
    }
}

extension QuickLookTests {
    @MainActor func testPreviewThumbnailFitsHostAndReusesDecode() throws {
        _ = NSApplication.shared
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("图册.md")
        try FileManager.default.copyItem(
            at: file("C01").deletingLastPathComponent().appendingPathComponent("stress0.png"),
            to: folder.appendingPathComponent("photo.png"))
        try Data("# 现场照片\n\n![现场](photo.png)\n\n图 1".utf8).write(to: url)
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 720),
                         styleMask: .borderless, backing: .buffered, defer: false)
        let preview = LeafglidePreview()
        w.isReleasedWhenClosed = false
        defer { w.close() }
        w.contentViewController = preview
        show(url, in: preview)
        let text = try XCTUnwrap(body(preview) as? PreviewTextView)
        let storage = try XCTUnwrap(text.textStorage)
        let i = (text.string as NSString).range(of: "\u{FFFC}").location
        guard i != NSNotFound else { return XCTFail("Missing attachment") }
        let attachment = try XCTUnwrap(storage.attribute(.attachment, at: i, effectiveRange: nil) as? NSTextAttachment)
        let image = try XCTUnwrap(attachment.image)
        let manager = try XCTUnwrap(text.textLayoutManager)
        for width in [760, 340, 480, 760] {
            w.setContentSize(NSSize(width: width, height: 720))
            preview.view.layoutSubtreeIfNeeded()
            manager.ensureLayout(for: manager.documentRange)
            let start = try XCTUnwrap(manager.location(manager.documentRange.location, offsetBy: i))
            let end = try XCTUnwrap(manager.location(start, offsetBy: 1))
            let match = try XCTUnwrap(NSTextRange(location: start, end: end))
            var rect = CGRect.null
            manager.enumerateTextSegments(in: match, type: .standard, options: .rangeNotRequired) { _, frame, _, _ in
                rect = rect.union(frame)
                return true
            }
            XCTAssertLessThanOrEqual(rect.width, text.contentWidth + 1)
            XCTAssertGreaterThan(rect.width, min(540, text.contentWidth) - 16)
            XCTAssertEqual(rect.width / rect.height, 4.0 / 3.0, accuracy: 0.04)
            XCTAssertTrue(image === attachment.image)
            XCTAssertFalse(w.isVisible || w.isKeyWindow)
        }
    }
}
