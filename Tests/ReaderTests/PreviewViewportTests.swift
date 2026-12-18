import AppKit
import XCTest

@testable import ReaderPreview

extension QuickLookTests {
    @MainActor private final class ViewportObserver: NSObject {
        var heights = [Int]()
        @objc func changed(_ note: Notification) {
            guard let scroll = note.object as? NSScrollView else { return }
            heights.append(Int(scroll.frame.height.rounded()))
        }
    }

    @MainActor func testPreviewViewportChanges() throws {
        _ = NSApplication.shared
        let env = ProcessInfo.processInfo.environment
        let sizes = [
            NSSize(width: 380, height: 330), NSSize(width: 760, height: 660), NSSize(width: 1140, height: 990),
        ]
        let size = sizes[min(2, max(0, Int(env["LEAF_VIEWPORT"] ?? "") ?? 1))]
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let preview = LeafglidePreview()
        window.contentViewController = preview
        window.setContentSize(size)
        let text = try body(preview)
        let scroll = try XCTUnwrap(text.enclosingScrollView)
        let proxy = preview.previewFile
        let observer = ViewportObserver()
        scroll.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(
            observer, selector: #selector(ViewportObserver.changed(_:)), name: NSView.frameDidChangeNotification,
            object: scroll)
        defer { NotificationCenter.default.removeObserver(observer) }
        let key = env["LEAF_VIEWPORT_CASE"] ?? "mixed"
        let cases = key == "mixed" ? ["C15-A", "C03", "C01", "C06", "C13-invalid", "C03", "C15-A", "C01"] : [key]
        let count = min(100, max(1, Int(env["LEAF_VIEWPORT_ROUNDS"] ?? "") ?? cases.count))
        let verbose = env["LEAF_VIEWPORT"] != nil
        func sample() -> [Int] {
            var heap = malloc_statistics_t()
            malloc_zone_statistics(nil, &heap)
            var stats = task_vm_info_data_t()
            var n = mach_msg_type_number_t(
                MemoryLayout<task_vm_info_data_t>.stride / MemoryLayout<integer_t>.stride)
            let status = withUnsafeMutablePointer(to: &stats) { ptr in
                ptr.withMemoryRebound(to: integer_t.self, capacity: Int(n)) {
                    task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &n)
                }
            }
            XCTAssertEqual(status, KERN_SUCCESS)
            return [
                Int(stats.phys_footprint), Int(stats.ledger_phys_footprint_peak),
                Int(stats.ledger_tag_graphics_footprint), Int(stats.internal), Int(heap.size_in_use),
            ]
        }
        for index in 0..<count {
            try autoreleasepool {
                let id = cases[index % cases.count]
                let url = file(id)
                let prior = Int(scroll.frame.height.rounded())
                observer.heights.removeAll(keepingCapacity: true)
                let start = CACurrentMediaTime()
                show(url, in: preview)
                let ready = verbose ? sample() : []
                preview.view.layoutSubtreeIfNeeded()
                window.display()
                CATransaction.flush()
                let elapsed = (CACurrentMediaTime() - start) * 1000
                let shown = verbose ? sample() : []
                XCTAssertFalse(window.isVisible || window.isKeyWindow)
                XCTAssertEqual(preview.view.bounds.size, size)
                XCTAssertEqual(text.string.contains("GLIDE-END"), id == "C01" || id == "C06")
                XCTAssertEqual(proxy.title, id == "C13-invalid" ? "" : url.lastPathComponent)
                XCTAssertFalse(text.string.isEmpty)
                if index > 0 {
                    let final = Int(scroll.frame.height.rounded())
                    XCTAssertTrue(
                        observer.heights.allSatisfy { $0 == prior || $0 == final },
                        "Viewport bounced during \(id): \(prior) → \(observer.heights) → \(final)")
                }
                if verbose {
                    let row: [String: Any] = [
                        "i": index, "case": id, "height": Int(scroll.frame.height), "changes": observer.heights,
                        "ready": ready, "shown": shown, "ms": elapsed, "scale": window.backingScaleFactor,
                    ]
                    print(
                        "VP " + String(decoding: try JSONSerialization.data(withJSONObject: row), as: UTF8.self))
                }
            }
        }
        if env["LEAF_VIEWPORT_TAGS"] == "1" {
            var heap = malloc_statistics_t()
            malloc_zone_statistics(nil, &heap)
            let record: [String: Any] = [
                "dirty": Self.dirtyBytesByTag(),
                "heap": Int(heap.size_in_use), "allocated": Int(heap.size_allocated),
            ]
            print(
                "VP_TAGS " + String(decoding: try JSONSerialization.data(withJSONObject: record), as: UTF8.self))
        }
    }

    /// Only sample our own test process after the last timed request. Keep
    /// aggregate page counts, never addresses or contents.
    static func dirtyBytesByTag() -> [String: Int] {
        var result = [String: Int]()
        var address: mach_vm_address_t = 0
        var depth: natural_t = 0
        while true {
            var info = vm_region_submap_info_data_64_t()
            var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.stride)
            var size: mach_vm_size_t = 0
            let status = withUnsafeMutablePointer(to: &info) { ptr in
                ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                    mach_vm_region_recurse(mach_task_self_, &address, &size, &depth, $0, &count)
                }
            }
            guard status == KERN_SUCCESS && size > 0 else { break }
            if info.is_submap != 0 {
                depth += 1
                continue
            }
            if info.pages_dirtied > 0 {
                result[String(info.user_tag), default: 0] += Int(info.pages_dirtied) * Int(vm_page_size)
            }
            guard size <= UInt64.max - address else { break }
            address += size
        }
        return result
    }
}

extension QuickLookTests {
    @MainActor func testPreviewViewportDuringReplacementAndCompactRetry() throws {
        _ = NSApplication.shared
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 760, height: 660),
            styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let preview = LeafglidePreview()
        window.contentViewController = preview
        let text = try body(preview)
        let panel = preview.view
        let scroll = try XCTUnwrap(text.enclosingScrollView)
        let fileButton = preview.previewFile
        show(file("C01"), in: preview)
        panel.layoutSubtreeIfNeeded()
        let original = scroll.frame
        let done = expectation(description: "Replaced while preparing")
        done.expectedFulfillmentCount = 2
        done.assertForOverFulfill = true
        for name in ["C06", "C13-invalid"] {
            preview.preparePreviewOfFile(at: file(name)) { _ in done.fulfill() }
            panel.layoutSubtreeIfNeeded()
            XCTAssertEqual(original, scroll.frame)
            XCTAssertEqual(preview.view.subviews.count, 1)
            XCTAssertTrue(fileButton.title.isEmpty)
            XCTAssertNil(preview.stream)
            XCTAssertEqual(fileButton.count, 0)
        }
        wait(for: [done], timeout: 5)
        panel.layoutSubtreeIfNeeded()
        XCTAssertEqual(original, scroll.frame)
        let retry = try XCTUnwrap(fileButton.retry)
        for height in [240, 221, 180, 110, 230, 320] {
            window.setContentSize(NSSize(width: 320, height: height))
            panel.layoutSubtreeIfNeeded()
            window.display()
            let rect = retry.convert(retry.bounds, to: text)
            if height <= 180 {
                XCTAssertGreaterThanOrEqual(scroll.frame.height, CGFloat(height) - 19)
            }
            if !text.visibleRect.contains(rect) {
                XCTAssertLessThan(height, 180)
                text.scrollToVisible(rect)
            }
            XCTAssertTrue(text.visibleRect.contains(rect), "Retry unreachable at \(height)")
            XCTAssertTrue(retry.isEnabled)
            XCTAssertFalse(retry.isHidden)
        }
        for height in [320, 220, 180] {
            window.setContentSize(NSSize(width: 320, height: height))
            show(file("C03"), in: preview)
            XCTAssertGreaterThan(fileButton.count, 1)
            panel.layoutSubtreeIfNeeded()
            let compact = scroll.frame
            fileButton.present(nil)
            panel.layoutSubtreeIfNeeded()
            XCTAssertEqual(scroll.frame, compact)
        }
        show(file("C01"), in: preview)
        XCTAssertEqual(preview.view.subviews.count, 1)
        XCTAssertTrue(retry.isHidden)
        XCTAssertTrue(text.string.contains("GLIDE-END"))
        XCTAssertFalse(window.isVisible || window.isKeyWindow)
    }
}
