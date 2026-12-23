import AppKit
import CryptoKit
import ReaderCore
import XCTest

@testable import ReaderPreview

extension QuickLookTests {
    @MainActor func testPreviewTableStages() throws {
        _ = NSApplication.shared
        let env = ProcessInfo.processInfo.environment
        let mode = env["LEAF_TABLE_STAGE"] ?? "display"
        let kind = env["LEAF_TABLE_KIND"] ?? "C06"
        let rounds = min(100, max(1, Int(env["LEAF_TABLE_COUNT"] ?? "") ?? 1))
        let source: Source
        if kind == "C06" {
            source = try FileReader.read(file(kind), limit: 1 << 20)
        } else {
            let sample: (String, Int, Int)
            switch kind {
            case "tight": sample = ("x", 24, 16000)
            case "wide": sample = ("叶│🍃", 10, 9000)
            case "rich": sample = ("**e\u{301}**", 12, 350)
            default: return XCTFail("Unknown table")
            }
            let (cell, columns, count) = sample
            func row(_ value: String) -> String { String(repeating: "|" + value, count: columns) + "|\n" }
            let input = row("column") + row("---") + String(repeating: row(cell), count: count) + "\nGLIDE-END\n"
            XCTAssertLessThan(input.utf8.count, 1 << 20)
            source = try Source(Data(input.utf8), url: file("table"))
        }
        let preview = LeafglidePreview()
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 380, height: 420),
            styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentViewController = preview
        window.setContentSize(NSSize(width: 380, height: 420))
        let text = try XCTUnwrap(body(preview) as? PreviewTextView)
        preview.view.layoutSubtreeIfNeeded()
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
            return [Int(stats.phys_footprint), Int(stats.ledger_phys_footprint_peak), Int(heap.size_in_use)]
        }
        var records = [[String: Any]]()
        var reference = ""
        for index in 0..<rounds {
            try autoreleasepool {
                text.reset()
                let start = CACurrentMediaTime()
                let doc = try MarkdownAdapter.preview(source, cancelled: { false })
                let parsed = CACurrentMediaTime()
                guard case .table(let grid) = doc.blocks.first?.kind else { return XCTFail("No table") }
                let format = mode != "parse"
                let show = mode == "display"
                let width: CGFloat = mode == "columns" ? 10000 : text.contentWidth
                let layout = format ? try LeafglidePreview.format(doc, .chinese, BlockOperation(), width: width) : nil
                let styled = CACurrentMediaTime()
                if show, let layout {
                    text.present(layout)
                    text.textLayoutManager?.ensureLayout(for: text.visibleRect)
                    window.display()
                    CATransaction.flush()
                }
                let end = CACurrentMediaTime()
                let stats = sample()
                if let layout {
                    XCTAssertEqual(layout.tables.count, 1)
                    XCTAssertEqual(layout.tables.first?.mode == .wrapped, mode != "columns")
                }
                if index == rounds - 1 {
                    let original = doc.body.substring(with: doc.blocks[0].range) + "\n"
                    XCTAssertGreaterThan(grid.rows.count, 100)
                    if show {
                        let table = try XCTUnwrap(layout?.tables.first)
                        XCTAssertTrue(text.string.contains("GLIDE-END"))
                        XCTAssertEqual(text.original(table.range), original)
                        XCTAssertEqual(
                            (text.string as NSString).substring(with: table.range),
                            original.replacingOccurrences(of: "\t", with: "│"))
                    }
                    reference = SHA256.hash(data: Data(original.utf8)).map { String(format: "%02x", $0) }.joined()
                }
                records.append([
                    "parse": (parsed - start) * 1000, "format": (styled - parsed) * 1000,
                    "present": (end - styled) * 1000, "stats": stats,
                ])
            }
        }
        XCTAssertFalse(window.isVisible || window.isKeyWindow)
        if env["LEAF_TABLE_STAGE"] != nil {
            let summary: [String: Any] = [
                "digest": reference, "samples": records, "dirty": Self.dirtyBytesByTag(),
            ]
            print(
                "STAGES " + String(decoding: try JSONSerialization.data(withJSONObject: summary), as: UTF8.self))
        }
    }
}

extension QuickLookTests {
    @MainActor func testPreviewStyledTableRoundTrip() throws {
        _ = NSApplication.shared
        let head = "| 项目 | 数据 | 备注 |\n| --- | ---: | :---: |\n"
        let first = "| **e\u{301}🍃** | \u{2502} | `literal │` |\n"
        let long = String(repeating: "A👩🏽‍💻│", count: 860)
        let second = "| \(long) | **乙** | Z |\n"
        let third = "| $x^2$ | ![alt](missing.png) | ~~done~~ |\n"
        let markdown = [head + first, head + second, head + third, head + first].joined(separator: "\n")
        let source = try Source(Data(markdown.utf8), url: file("sample"))
        let doc = try MarkdownAdapter.preview(source, cancelled: { false })
        let job = BlockOperation()
        let narrow = try LeafglidePreview.format(doc, .chinese, job, width: 95)
        let wide = try LeafglidePreview.format(doc, .chinese, job, width: 250000)
        XCTAssertEqual(narrow.tables.count, 4)
        XCTAssertFalse(narrow.breaks.isEmpty)
        XCTAssertEqual(narrow.breaks, wide.breaks)
        XCTAssertEqual(narrow.tables.map(\.range), wide.tables.map(\.range))
        XCTAssertTrue(narrow.tables.allSatisfy { $0.mode == .wrapped })
        XCTAssertTrue(wide.tables.allSatisfy { $0.mode == .regular })
        let a = try XCTUnwrap(narrow.display.mutableCopy() as? NSMutableAttributedString)
        let b = try XCTUnwrap(wide.display.mutableCopy() as? NSMutableAttributedString)
        var compact = narrow.tables
        var expanded = wide.tables
        for _ in 0..<3 {
            for i in compact.indices {
                compact[i].apply(.regular, to: a)
                expanded[i].apply(.wrapped, to: b)
            }
            XCTAssertTrue(a.isEqual(to: wide.display))
            XCTAssertTrue(b.isEqual(to: narrow.display))
            for i in compact.indices {
                compact[i].apply(.wrapped, to: a)
                expanded[i].apply(.regular, to: b)
            }
            XCTAssertTrue(a.isEqual(to: narrow.display))
            XCTAssertTrue(b.isEqual(to: wide.display))
        }
        let preview = LeafglidePreview()
        let text = try XCTUnwrap(body(preview) as? PreviewTextView)
        text.setFrameSize(NSSize(width: 160, height: 400))
        text.present(narrow)
        let original = text.original(NSRange(location: 0, length: a.length))
        XCTAssertTrue(original.contains("e\u{301}🍃\t│\tliteral │"))
        XCTAssertTrue(original.contains(long + "\t乙\tZ"))
        XCTAssertTrue(original.contains("$x^2$"))
        XCTAssertTrue(original.contains("alt"))
        XCTAssertFalse(original.contains("**"))
        let selection = (text.string as NSString).range(of: "e\u{301}🍃│││literal │")
        XCTAssertNotEqual(selection.location, NSNotFound)
        if selection.location != NSNotFound {
            XCTAssertEqual(Array(text.original(selection).utf8), Array("e\u{301}🍃\t│\tliteral │".utf8))
        }
        job.cancel()
        XCTAssertThrowsError(try LeafglidePreview.format(doc, .chinese, job, width: 95)) {
            XCTAssertTrue($0 is CancellationError)
        }
    }
}
