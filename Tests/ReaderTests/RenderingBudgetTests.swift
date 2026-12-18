import AppKit
import CryptoKit
import XCTest

@testable import ReaderRendering

extension RenderingTests {
    // Native 2x, exactly the largest cacheable surface. No window or
    // pasteboard is required to exercise the original bitmap allocation.
    @MainActor private func warmInk(_ view: ReadingView, seed: Int) throws -> Data {
        let text = NSAttributedString(string: "sample \(seed)")
        let bounds = NSRect(x: 0, y: 0, width: 512, height: 256)
        let target = try XCTUnwrap(CGContext(
            data: nil, width: 1024, height: 512, bitsPerComponent: 8,
            bytesPerRow: 4096, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        target.translateBy(x: 0, y: 512)
        target.scaleBy(x: 2, y: -2)
        func paint() -> Bool {
            view.paragraphInk.draw(text, bounds: bounds, paper: CGColor.white, in: target) { ctx in
                ctx.setFillColor(red: CGFloat(seed % 16) / 16, green: 0, blue: 1, alpha: 1)
                ctx.fill(bounds.insetBy(dx: 2, dy: 2))
                let line = CTLineCreateWithAttributedString(NSAttributedString(
                    string: String(repeating: "链接[\(seed)] • Footnote ", count: 5),
                    attributes: [.font: NSFont.systemFont(ofSize: 14)]))
                ctx.scaleBy(x: 1, y: -1)
                for row in 1...14 {
                    ctx.textPosition = CGPoint(x: 4, y: -17 * row)
                    CTLineDraw(line, ctx)
                }
            }
        }
        if !paint() { XCTAssertTrue(paint()) }
        XCTAssertEqual(view.paragraphInk.cost, 2 << 20)
        let pixels = Data(bytesNoCopy: try XCTUnwrap(target.data), count: target.bytesPerRow * target.height, deallocator: .none)
        return withExtendedLifetime(target) { Data(SHA256.hash(data: pixels)) }
    }

    @MainActor func testOffscreenReadersBitmapTrace() throws {
        let restore = normalRenderingCaches()
        defer { restore() }
        Resources.shared.clear()
        func footprint() -> (Int, Int) {
            var stats = task_vm_info_data_t()
            var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.stride / MemoryLayout<integer_t>.stride)
            let status = withUnsafeMutablePointer(to: &stats) { ptr in
                ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                    task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
                }
            }
            precondition(status == KERN_SUCCESS)
            return (Int(stats.phys_footprint), Int(stats.resident_size))
        }
        let views = (0..<16).map { _ in reader() }
        defer { views.forEach { $0.closeDocument() } }
        let start = footprint()
        var pixels = [Data]()
        for i in views.indices {
            pixels.append(try autoreleasepool { try warmInk(views[i], seed: i) })
            if [0, 3, 7, 15].contains(i) {
                let bytes = views.reduce(0) { $0 + $1.paragraphInk.cost }
                let memory = footprint()
                print("RENDER_BUDGET", i + 1, bytes, memory.0 - start.0, memory.1 - start.1)
            }
        }
        XCTAssertEqual(Set(pixels).count, views.count)
        for i in views.indices.reversed() {
            let result = try autoreleasepool { try warmInk(views[i], seed: i) }
            XCTAssertEqual(result, pixels[i])
        }
        Resources.shared.applyPressure(.warning)
        XCTAssertTrue(views.allSatisfy { $0.paragraphInk.cost == 0 })
    }
}

extension RenderingTests {
    @MainActor func fillLayoutBudget() throws {
        let others = (0..<4).map { _ in reader() }
        defer { others.forEach { $0.closeDocument() } }
        for (seed, view) in others.enumerated() {
            _ = try autoreleasepool { try warmInk(view, seed: seed) }
        }
        XCTAssertEqual(LayoutBudget.shared.cost, RenderLimits.layout)
    }

    @MainActor func testLayoutBudgetProtectsRecentUseAndReleasesSlots() throws {
        let restore = normalRenderingCaches()
        defer { restore() }
        Resources.shared.clear()
        let views = (0..<5).map { _ in reader() }
        defer { views.forEach { $0.closeDocument() } }
        let budget = LayoutBudget.shared
        for i in 0..<4 { _ = try warmInk(views[i], seed: i) }
        XCTAssertEqual(budget.cost, RenderLimits.layout)
        _ = try warmInk(views[0], seed: 0)
        _ = try warmInk(views[4], seed: 4)
        XCTAssertEqual(views[1].paragraphInk.cost, 0)
        XCTAssertEqual(views[0].paragraphInk.cost, 2 << 20)
        XCTAssertEqual(budget.cost, RenderLimits.layout)
        for v in views { v.closeDocument() }
        XCTAssertEqual(budget.cost, 0)
        weak var gone: ReadingView?
        autoreleasepool {
            let v = reader()
            gone = v
            XCTAssertTrue(budget.reserve(v, .rows))
            XCTAssertTrue(budget.reserve(v, .rows))
            XCTAssertEqual(budget.cost, LayoutBudget.Part.rows.base)
        }
        XCTAssertNil(gone)
        XCTAssertEqual(budget.cost, 0)
    }

    @MainActor func testLayoutBudgetRejectsOversizeAndSuspendsEveryGroup() throws {
        let restore = normalRenderingCaches()
        defer { restore() }
        Resources.shared.clear()
        let v = reader()
        defer { v.closeDocument() }
        let budget = LayoutBudget.shared
        XCTAssertEqual(RenderLimits.total, 128 << 20)
        XCTAssertFalse(budget.reserve(v, .columns, extra: Int.max))
        XCTAssertEqual(budget.cost, 0)
        for event: DispatchSource.MemoryPressureEvent in [.warning, .critical] {
            for part in LayoutBudget.Part.allCases { XCTAssertTrue(budget.reserve(v, part)) }
            XCTAssertGreaterThan(budget.cost, 0)
            Resources.shared.applyPressure(event)
            XCTAssertEqual(budget.cost, 0)
            for part in LayoutBudget.Part.allCases { XCTAssertFalse(budget.reserve(v, part)) }
            Resources.shared.applyPressure(.normal)
        }
    }

    func testRenderResourceKeysBoundedAndByteExact() {
        let long = String(repeating: "x", count: 16380)
        let key = Resources.keyPart
        for s in [long, "测试", "café", "cafe\u{301}", String(repeating: "a", count: 192)] {
            XCTAssertLessThanOrEqual(key(s).utf8.count, 193)
            XCTAssertEqual(key(s), key(String(decoding: s.utf8, as: UTF8.self)))
        }
        XCTAssertNotEqual(key("café"), key("cafe\u{301}"))
        XCTAssertNotEqual(key(long + "?A"), key(long + "?a"))
        XCTAssertNotEqual(key(long), key(key(long)))
        XCTAssertNotEqual(key("x"), key("X"))
    }

    func testHighlightCapacityRejectsOversizedBackingBuffer() {
        var cache = HighlightCache()
        var rects = [NSRect]()
        rects.reserveCapacity(65536)
        rects.append(.zero)
        let key = HighlightCache.Key(range: NSRange(), width: 20, height: 30, matches: [NSRange()])
        cache.insert(rects, for: key)
        XCTAssertEqual(cache.cost, 0)
        XCTAssertNil(cache[key])
    }
}
