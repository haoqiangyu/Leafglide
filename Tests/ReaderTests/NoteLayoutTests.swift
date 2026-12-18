import AppKit
import CryptoKit
import XCTest

@testable import ReaderCore
@testable import ReaderRendering

extension RenderingTests {
    // Supply a directory of deterministic synthetic fixtures. Never activate
    // the test host, order the window on screen, or touch the pasteboard.
    @MainActor func testOffscreenNotesTrace() throws {
        let directory = ProcessInfo.processInfo.environment["LEAF_NOTE_TRACE"].map { URL(fileURLWithPath: $0) }
        let doc: Snapshot
        if let directory {
            doc = try MarkdownAdapter.parse(FileReader.read(directory.appendingPathComponent("input.md")))
        } else {
            doc = try parse(String(repeating: "项[^a] ", count: 4000) + "\n\n[^a]: 注释")
        }
        let view = reader()
        let window = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .aqua)
        window.contentView = view.scrollView
        defer {
            view.closeDocument()
            window.close()
        }
        func memory(_ peak: Bool = false) -> Int {
            var stats = task_vm_info_data_t()
            var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.stride / MemoryLayout<integer_t>.stride)
            let k = withUnsafeMutablePointer(to: &stats) { ptr in
                ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                    task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
                }
            }
            precondition(k == KERN_SUCCESS)
            return peak ? Int(stats.ledger_phys_footprint_peak) : Int(stats.phys_footprint)
        }
        func now() -> UInt64 { DispatchTime.now().uptimeNanoseconds }
        var digest = SHA256()
        var frames = [[Int]]()
        var initial = 0
        var last = 0
        var typeset = [UInt64]()
        let before = memory()
        for frame in 0...48 {
            try autoreleasepool {
                let prior = view.tiles.mapValues(ObjectIdentifier.init)
                let t = now()
                if frame == 0 {
                    view.show(doc, source: false, style: ReadingStyle(), anchor: nil)
                } else {
                    view.move(view.viewport.minY + (frame > 24 ? -92 : 92))
                }
                let moved = now()
                window.display()
                let displayed = now()
                let area = view.viewport
                let image = try XCTUnwrap(view.page.bitmapImageRepForCachingDisplay(in: area))
                view.page.cacheDisplay(in: area, to: image)
                let drawn = now()
                XCTAssertFalse(window.isVisible)
                XCTAssertTrue(view.usesTextKit2)
                let lower = view.model.at(area.minY + 1)
                let upper = view.model.at(area.maxY - 1)
                XCTAssertTrue((lower...upper).allSatisfy { view.tiles[$0] != nil })
                let fresh = view.tiles.filter { prior[$0.key] != ObjectIdentifier($0.value) }
                let reused = fresh.filter { prior.values.contains(ObjectIdentifier($0.value)) }
                let hints = view.tiles.values.reduce(0) { $0 + ($1.texts.first?.hints.count ?? 0) }
                let raw = UnsafeRawBufferPointer(start: image.bitmapData, count: image.bytesPerRow * image.pixelsHigh)
                digest.update(bufferPointer: raw)
                frames.append([Int(moved - t), Int(displayed - moved), Int(drawn - displayed), view.tiles.count,
                               fresh.count, reused.count, hints, lower, upper, Int(area.minY), memory()])
                if frame == 0 { initial = view.tiles.count }
                last = view.tiles.count
            }
        }
        let after = memory()
        // Separate the cost of binding fresh native text from the page draw.
        for i in 1...32 {
            autoreleasepool {
                let start = now()
                let tile = Tile(view, i)
                typeset.append(now() - start)
                tile.detach()
            }
        }
        let peak = memory(true)
        view.closeDocument()
        XCTAssertTrue(view.tiles.isEmpty)
        XCTAssertEqual(view.paragraphInk.cost, 0)
        guard let directory else { return }
        let output: [String: Any] = [
            "before": before, "after": after, "peak": peak, "closed": memory(), "initial": initial,
            "last": last, "frames": frames, "bind": typeset, "ink": Data(digest.finalize()).base64EncodedString(),
        ]
        try JSONSerialization.data(withJSONObject: output).write(to: directory.appendingPathComponent("result.json"))
    }
}

extension RenderingTests {
    @MainActor func testRepeatedNotePixels() throws {
        let view = reader()
        let window = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: false)
        let previous = RunView.poolSuspended
        window.isReleasedWhenClosed = false
        window.contentView = view.scrollView
        defer {
            RunView.poolSuspended = previous
            view.closeDocument()
            window.close()
        }
        func capture(_ active: Bool, _ name: String) throws -> Data {
            RunView.poolSuspended = !active
            defer { RunView.poolSuspended = false }
            let region = view.viewport
            let image = try XCTUnwrap(view.page.bitmapImageRepForCachingDisplay(in: region))
            view.page.cacheDisplay(in: region, to: image)
            let bytes = Data(bytes: image.bitmapData!, count: image.bytesPerRow * image.pixelsHigh)
            if let folder = ProcessInfo.processInfo.environment["LEAF_NOTE_PIXELS"] {
                let path = URL(fileURLWithPath: folder).appendingPathComponent(name + (active ? "-new" : "-old"))
                try bytes.write(to: path)
                print("LAYOUT", name, image.pixelsWide, image.pixelsHigh, image.bytesPerRow, image.bitmapFormat.rawValue,
                      view.paragraphInk.cost, image.colorSpace)
            }
            return bytes
        }
        let cases = [
            "项[^a] ", "文本 \\[^a] 和 `[^a]` 参考[^a] ", "ab[^a] cd[^b] ",
            "部分 **正文** 和 `value` 、[地址](item.md) 参照[^a]。 ",
            "e\u{301} 👩🏽‍💻 العربية עברית *italic* 中文[^a] · ",
            "这段普通正文里有 `log(text)`，还有**加粗文字**和[链接](guide.md)。 ",
        ]
        for (i, item) in cases.enumerated() {
            let doc = try parse(String(repeating: item, count: 1600) + "\n\n[^a]: A\n\n[^b]: B")
            for size: CGFloat in [12, 16, 28] {
                var style = ReadingStyle()
                style.size = size
                style.dark = size == 28
                style.width = size == 16 ? 800 : 520
                let key = "\(i)-\(Int(size))"
                view.show(doc, source: false, style: style, anchor: nil, restore: true)
                view.move(325)
                window.display()
                let reference = try capture(false, key)
                let actual = try capture(true, key)
                // A different bitmap origin can round antialiased edges
                // by one channel level. Never allow opacity or shape changes.
                XCTAssertEqual(reference.count, actual.count)
                var changes = 0
                var difference = 0
                reference.withUnsafeBytes { (a: UnsafeRawBufferPointer) in
                    actual.withUnsafeBytes { (b: UnsafeRawBufferPointer) in
                        for i in 0..<min(a.count, b.count) where a[i] != b[i] {
                            difference = max(difference, abs(Int(a[i]) - Int(b[i])))
                            changes += 1
                            if i % 4 == 3 { XCTFail("Opacity changed at \(i)"); break }
                        }
                    }
                }
                XCTAssertLessThanOrEqual(difference, 1, key)
                XCTAssertLessThan(changes, reference.count / 10000, key)
                if size == 16 { XCTAssertEqual(changes, 0, key) }
                print("NOTE_PIXELS", key, changes, difference, view.paragraphInk.cost)
                XCTAssertLessThanOrEqual(view.paragraphInk.cost, 2 << 20)
                if i == 0 && size == 16 { XCTAssertGreaterThan(view.paragraphInk.cost, 0) }
            }
        }
    }
}

extension RenderingTests {
    @MainActor func testRepeatedHintsUseLocalCoordinatesAndLiveActions() throws {
        let view = reader()
        let doc = try parse(String(repeating: "项[^a] ", count: 4000) + "\n\n[^a]: 注释")
        let previous = RunView.poolSuspended
        defer {
            view.closeDocument()
            RunView.poolSuspended = previous
        }
        RunView.poolSuspended = false
        view.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        var activated: NSRange?
        view.onFootnote = { activated = $0.range; return true }
        let tile = Tile(view, 4)
        defer { tile.detach() }
        for index in [10, 20, 5, 2, 76] {
            XCTAssertTrue(tile.reuseText(at: index))
            let run = try XCTUnwrap(tile.texts.first)
            let original = run.original
            let positions = try XCTUnwrap(view.paragraphInk.hints(for: original, size: run.bounds.size))
            XCTAssertEqual(positions.count, 40)
            XCTAssertNil(view.paragraphInk.hints(for: original, size: .zero))
            let changed = NSMutableAttributedString(attributedString: original)
            changed.addAttribute(.toolTip, value: "changed", range: NSRange(location: 1, length: 3))
            XCTAssertNil(view.paragraphInk.hints(for: changed, size: run.bounds.size))
            let actions = try XCTUnwrap(run.accessibilityCustomActions())
            XCTAssertEqual(actions.count, 40)
            for n in [0, 5, 19, 39] {
                let hint = run.hints[n]
                let expected = run.spans[n].range
                XCTAssertEqual(hint.offset, expected.location - run.range.location)
                var rectangles = [NSRect]()
                run.segments(expected) { rectangles.append($0.intersection(run.bounds)) }
                XCTAssertTrue(rectangles.contains(hint.rect))
                XCTAssertEqual(run.view(run, stringForToolTip: hint.tag, point: .zero, userData: nil), "跳到脚注 1")
                activated = nil
                run.activate(at: NSPoint(x: hint.rect.midX, y: hint.rect.midY))
                XCTAssertEqual(activated, expected)
            }
        }
        NotificationCenter.default.post(name: Resources.purgeNotification, object: nil)
        let run = try XCTUnwrap(tile.texts.first)
        XCTAssertNil(view.paragraphInk.hints(for: run.original, size: run.bounds.size))
    }

    @MainActor func testParagraphInkBypassesHighlightsAndReleasesOnPressure() throws {
        let restore = normalRenderingCaches()
        defer { restore() }
        let view = reader()
        let doc = try parse(String(repeating: "项[^a] ", count: 2000) + "\n\n[^a]: 注释")
        let window = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view.scrollView
        defer {
            view.closeDocument()
            window.close()
        }
        func capture() throws -> Data {
            let r = view.viewport
            let image = try XCTUnwrap(view.page.bitmapImageRepForCachingDisplay(in: r))
            view.page.cacheDisplay(in: r, to: image)
            return Data(bytes: image.bitmapData!, count: image.bytesPerRow * image.pixelsHigh)
        }
        view.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        let before = try capture()
        let scale = window.backingScaleFactor
        if scale == 1 || scale == 2 { XCTAssertGreaterThan(view.paragraphInk.cost, 0) }
        NotificationCenter.default.post(name: Resources.purgeNotification, object: nil)
        XCTAssertEqual(view.paragraphInk.cost, 0)
        view.search(Search.matches(in: doc.body, query: "[1]"), index: 1, jump: false)
        let matches = try capture()
        XCTAssertFalse(before == matches)
        XCTAssertEqual(view.paragraphInk.cost, 0)
        view.base = 2
        view.focus = 100
        view.changedSelection()
        XCTAssertEqual(view.selectedText, doc.copy(view.selection))
        let selection = try capture()
        XCTAssertFalse(matches == selection)
        XCTAssertEqual(view.paragraphInk.cost, 0)
        XCTAssertFalse(window.isVisible)
    }
}
