import AppKit
import XCTest

@testable import ReaderPreview

extension QuickLookTests {
    @MainActor func testPreviewRetainedController() throws {
        _ = NSApplication.shared
        let fm = FileManager.default
        let samples = file("C01").deletingLastPathComponent()
        let temp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: temp, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: temp) }
        let gallery = temp.appendingPathComponent("images.md")
        for i in 0..<5 {
            let name = "stress\(i).png"
            try fm.copyItem(
                at: samples.appendingPathComponent(i < 2 ? name : "good.png"),
                to: temp.appendingPathComponent(name))
        }
        let figures = (0..<5).map { "![Figure \($0)](stress\($0).png)" }.joined(separator: "\n\n")
        try Data((figures + "\n\n## GLIDE-END").utf8).write(to: gallery)
        let preview = LeafglidePreview()
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 760, height: 660),
            styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentViewController = preview
        let view = try XCTUnwrap(body(preview) as? PreviewTextView)
        final class Thumbnail {
            weak var image: NSImage?
            init(_ image: NSImage?) { self.image = image }
        }
        let mode = ProcessInfo.processInfo.environment["LEAF_PREVIEW_LIFETIME"]
        let verbose = mode != nil
        func settle() {
            autoreleasepool {
                window.contentView?.layoutSubtreeIfNeeded()
                window.display()
                CATransaction.flush()
                RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.014))
            }
        }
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
            return [Int(heap.size_in_use), Int(stats.phys_footprint)]
        }
        let rounds = mode == "gallery100" ? 100 : (verbose ? 11 : 1)
        for round in 0..<rounds {
            for (kind, url) in [file("C02"), file("S03"), gallery].enumerated() {
                if mode == "gallery100", kind != 2 { continue }
                if let mode, let single = Int(mode), single != kind { continue }
                var images = [Thumbnail]()
                let start = DispatchTime.now().uptimeNanoseconds
                autoreleasepool {
                    show(url, in: preview)
                    XCTAssertTrue(view.string.contains("GLIDE-END"))
                    let count = view.textStorage!.length
                    if kind == 2 {
                        view.textStorage!.enumerateAttribute(.attachment, in: NSRange(location: 0, length: count))
                        {
                            value, _, _ in
                            if let item = value as? NSTextAttachment { images.append(Thumbnail(item.image)) }
                        }
                    }
                    XCTAssertEqual(images.count, kind == 2 ? 5 : 0)
                    view.setSelectedRange(NSRange(location: 0, length: min(6, count)))
                }
                let ready = DispatchTime.now().uptimeNanoseconds - start
                settle()
                let shown = sample()
                let closeStart = DispatchTime.now().uptimeNanoseconds
                autoreleasepool {
                    preview.viewWillDisappear()
                    preview.viewDidDisappear()
                }
                let closed = DispatchTime.now().uptimeNanoseconds - closeStart
                settle()
                let after = sample()
                let retained = images.filter { $0.image != nil }.count
                let length = view.textStorage!.length
                if verbose {
                    print(
                        "LIFETIME", round, kind, ready, closed, shown[0], shown[1], after[0], after[1],
                        length, retained, view.breaks.count, view.selectedRange().length)
                }
                XCTAssertEqual(length, 0)
                XCTAssertTrue(view.breaks.isEmpty)
                XCTAssertEqual(view.selectedRange(), NSRange(location: 0, length: 0))
                XCTAssertEqual(retained, 0)
                XCTAssertFalse(window.isVisible || window.isKeyWindow)
                XCTAssertEqual(preview.previewFile.count, 0)
            }
        }
    }

    @MainActor func testLateDisappearanceDoesNotClearReplacement() throws {
        _ = NSApplication.shared
        let preview = LeafglidePreview()
        show(file("C01"), in: preview)
        let text = try body(preview)
        preview.viewWillDisappear()
        XCTAssertTrue(text.string.contains("GLIDE-END"), "Keep the page visible through the outgoing transition")
        show(file("C12-N"), in: preview)
        preview.viewDidDisappear()
        XCTAssertTrue(text.string.contains("flowchart"))
        XCTAssertEqual(preview.previewFile.title, "C12-N.md")
        preview.viewWillDisappear()
        preview.viewDidDisappear()
        XCTAssertEqual(text.string, "")
        XCTAssertNil(preview.stream)
        show(file("C01"), in: preview)
        XCTAssertTrue(text.string.contains("GLIDE-END"))
    }

    @MainActor func testDismissDuringPendingPreviewNeverRepresentsCancelledFile() throws {
        _ = NSApplication.shared
        let preview = LeafglidePreview()
        let ready = expectation(description: "pending request completes once")
        ready.assertForOverFulfill = true
        preview.preparePreviewOfFile(at: file("S03")) { error in
            XCTAssertNil(error)
            ready.fulfill()
        }
        preview.viewWillDisappear()
        preview.viewDidDisappear()
        wait(for: [ready], timeout: 5)
        XCTAssertTrue(try body(preview).string.isEmpty)
        XCTAssertEqual(preview.view.subviews.count, 1)
        show(file("C13-invalid"), in: preview)
        XCTAssertFalse(try body(preview).string.contains("GLIDE-END"))
        preview.viewWillDisappear()
        preview.viewDidDisappear()
        XCTAssertTrue(try body(preview).string.isEmpty)
    }

    func testPreviewBitmapPreservesColorAndAlpha() throws {
        func pixels(_ image: CGImage, _ space: CGColorSpace) throws -> Data {
            let w = image.width
            let h = image.height
            let ctx = try XCTUnwrap(
                CGContext(
                    data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 4 * w, space: space,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            ctx.setBlendMode(.copy)
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return Data(bytes: try XCTUnwrap(ctx.data), count: 4 * w * h)
        }
        for name in [CGColorSpace.sRGB, CGColorSpace.displayP3] {
            let space = try XCTUnwrap(CGColorSpace(name: name))
            let ctx = try XCTUnwrap(
                CGContext(
                    data: nil, width: 251, height: 117, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            for i in 0..<251 {
                let v = CGFloat(i) / 250
                ctx.setFillColor(red: 1 - v, green: v, blue: 0.65, alpha: v)
                ctx.fill(CGRect(x: i, y: 0, width: 1, height: 117 - i % 23))
            }
            let original = try XCTUnwrap(ctx.makeImage())
            let output = PreviewImages.displayImage(original)
            XCTAssertFalse(output === original)
            XCTAssertEqual(output.width, original.width)
            XCTAssertEqual(output.height, original.height)
            XCTAssertEqual(output.colorSpace, original.colorSpace)
            XCTAssertEqual(try pixels(output, space), try pixels(original, space))
        }
        let gray = try XCTUnwrap(
            CGContext(
                data: nil, width: 8, height: 16, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.none.rawValue)?.makeImage())
        XCTAssertTrue(PreviewImages.displayImage(gray) === gray)
    }
}
