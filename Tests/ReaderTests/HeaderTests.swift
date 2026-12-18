import AppKit
import ReaderCore
import XCTest

@testable import ReaderRendering

extension RenderingTests {
    private func nearbyGrid(_ name: String, rich: Bool = false) throws -> Snapshot {
        let heading = (0..<11).map { " \(name)\($0) " }.joined(separator: "|")
        let text = String(repeating: "short\n\n", count: 32)
        return try parse(
            text + "|" + (rich ? "**Name**|" : "") + heading + "|\n"
                + String(repeating: "|----", count: rich ? 12 : 11) + "|\n"
                + String(repeating: String(repeating: "| row ", count: rich ? 12 : 11) + "|\n", count: 150))
    }

    @MainActor func testPreparedHeaderFollowsLateWindowAttachment() async throws {
        let restore = normalRenderingCaches()
        defer { restore() }
        let view = reader()
        let doc = try nearbyGrid("Fresh", rich: true)
        view.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        XCTAssertNil(view.window)
        XCTAssertNil(view.preparedHeader)
        let window = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer {
            view.closeDocument()
            window.close()
        }
        window.contentView = view.scrollView
        for _ in 0..<80 {
            if view.preparedHeader != nil { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        let prepared = try XCTUnwrap(view.preparedHeader)
        XCTAssertNil(prepared.window)
        window.contentView = nil
        XCTAssertNil(view.preparedHeader)
    }

    @MainActor func testPreparedHeaderSkipsLargeTablesAndSource() throws {
        let restore = normalRenderingCaches()
        defer { restore() }
        let view = reader()
        defer { view.closeDocument() }
        let header = String(repeating: "| Name ", count: 100) + "|\n"
        let divider = String(repeating: "| --- ", count: 100) + "|\n"
        let doc = try parse(String(repeating: "short\n\n", count: 32) + header + divider + header)
        view.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        view.prepareHeader()
        XCTAssertNil(view.preparedHeader)
        view.show(try nearbyGrid("Source"), source: true, style: ReadingStyle(), anchor: nil)
        view.prepareHeader()
        XCTAssertNil(view.preparedHeader)
    }

    @MainActor func testPreparedHeaderAttachesOnceWithCurrentSearchAndScroll() throws {
        let restore = normalRenderingCaches()
        defer { restore() }
        let doc = try nearbyGrid("Header")
        let view = reader()
        defer { view.closeDocument() }
        view.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        let before = view.model.full
        view.prepareHeader()
        XCTAssertNotNil(view.preparedHeader)
        view.base = 0
        view.focus = 5
        let selected = view.selectedText
        try fillLayoutBudget()
        XCTAssertNil(view.preparedHeader)
        XCTAssertEqual(view.selectedText, selected)
        XCTAssertEqual(view.model.full, before)
        view.prepareHeader()
        let header = try XCTUnwrap(view.preparedHeader)
        let run = try XCTUnwrap(header.texts.first)
        XCTAssertNil(header.superview)
        XCTAssertNil(view.tiles[header.index])
        XCTAssertEqual(before, view.model.full)
        view.prepareHeader()
        XCTAssertTrue(view.preparedHeader === header)
        let hits = Search.matches(in: doc.body, query: "Header0")
        view.search(hits, index: 0, jump: false)
        view.horizontal[header.piece.block] = 173
        view.move(view.model.top(header.index) - 50)
        XCTAssertTrue(view.tiles[header.index] === header)
        XCTAssertNil(view.preparedHeader)
        XCTAssertEqual(try XCTUnwrap(header.slide).bounds.minX, 173, accuracy: 1)
        let i = try XCTUnwrap(hits.first).location - run.range.location
        XCTAssertNotNil(run.textStorage?.attribute(.backgroundColor, at: i, effectiveRange: nil))
        view.selectAll(true)
        XCTAssertEqual(view.selectedText, doc.copy())
        view.move(0)
        view.bottom()
        XCTAssertNotNil(view.tiles[view.model.pieces.count - 1])
    }

    @MainActor func testPreparedHeaderIsDroppedOnReflowPressureAndClose() throws {
        let restore = normalRenderingCaches()
        defer { restore() }
        let view = reader()
        let first = try nearbyGrid("First")
        view.show(first, source: false, style: ReadingStyle(), anchor: nil)
        let retained = NSHashTable<Tile>.weakObjects()
        autoreleasepool {
            view.prepareHeader()
            retained.add(view.preparedHeader)
            XCTAssertNotNil(view.preparedHeader)
        }
        var style = ReadingStyle()
        style.size = 15
        autoreleasepool { view.show(first, source: false, style: style, anchor: nil) }
        XCTAssertNil(view.preparedHeader)
        XCTAssertNil(retained.anyObject)
        view.prepareHeader()
        XCTAssertNotNil(view.preparedHeader)
        Resources.shared.applyPressure(.warning)
        defer { Resources.shared.applyPressure(.normal) }
        XCTAssertNil(view.preparedHeader)
        view.prepareHeader()
        XCTAssertNil(view.preparedHeader)
        Resources.shared.applyPressure(.normal)
        view.prepareHeader()
        XCTAssertNotNil(view.preparedHeader)
        view.show(try nearbyGrid("Other"), source: false, style: style, anchor: nil)
        XCTAssertNil(view.preparedHeader)
        autoreleasepool {
            view.prepareHeader()
            retained.add(view.preparedHeader)
            XCTAssertNotNil(view.preparedHeader)
            view.closeDocument()
        }
        XCTAssertNil(view.preparedHeader)
        XCTAssertNil(retained.anyObject)
        XCTAssertTrue(view.page.subviews.isEmpty)
    }

    @MainActor func testScrollPreparesDistinctToolbarsInBothDirections() throws {
        let restore = normalRenderingCaches()
        defer { restore() }
        let view = reader()
        let window = NSPanel(contentRect: view.frame, styleMask: [.nonactivatingPanel, .borderless],
                             backing: .buffered, defer: false)
        window.contentView = view.scrollView
        defer {
            view.closeDocument()
            window.contentView = nil
        }
        var text = ""
        for i in 0..<32 {
            let count = i.isMultiple(of: 2) ? 3 : 12
            func line(_ value: String) -> String {
                String(repeating: "|" + value, count: count) + "|\n"
            }
            text += "Section \(i)\n\n" + line("H\(i)") + line("---") + line("A\(i)") + line("B\(i)") + "\n"
        }
        let doc = try parse(text)
        var output = ""
        view.onCopy = { output = $0 }
        view.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        var pending: Tile?
        var directions = Set<Int>()
        var columnCounts = Set<Int>()
        var mounted = 0
        for direction in [1, -1] {
            for _ in 0..<360 {
                view.move(view.viewport.minY + CGFloat(direction * 8))
                if let prepared = view.preparedHeader {
                    XCTAssertNil(prepared.superview)
                    XCTAssertNil(view.tiles[prepared.index])
                    pending = prepared
                }
                guard let tile = pending, view.tiles[tile.index] === tile else { continue }
                pending = nil
                let block = doc.blocks[tile.piece.block]
                guard case .table(let grid) = block.kind else { return XCTFail() }
                XCTAssertTrue(tile.window === window)
                XCTAssertEqual(tile.slide != nil, grid.widths.count == 12)
                let controls = tile.subviews.compactMap { $0 as? TableFormatPicker }
                XCTAssertEqual(controls.count, 1)
                let menu = try XCTUnwrap(controls.first?.menu)
                for i in [1, 2] {
                    output = ""
                    let item = try XCTUnwrap(menu.item(at: i - 1))
                    XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(item.action), to: item.target, from: item))
                    XCTAssertEqual(output, i == 1 ? doc.copy(block.range) : grid.markdown)
                }
                directions.insert(direction)
                columnCounts.insert(grid.widths.count)
                mounted += 1
            }
        }
        XCTAssertEqual(directions, [-1, 1])
        XCTAssertEqual(columnCounts, [3, 12])
        XCTAssertGreaterThan(mounted, 8)
        XCTAssertFalse(window.isVisible)
    }

    @MainActor func testNarrowHeaderMenuLoadsSymbolsOnPresentationCallback() throws {
        let restore = normalRenderingCaches()
        defer { restore() }
        let view = reader()
        defer { view.closeDocument() }
        let doc = try parse(String(repeating: "short\n\n", count: 32) + "| a | b |\n|---|---|\n| 1 | 2 |")
        var style = ReadingStyle()
        style.chinese = false
        view.show(doc, source: false, style: style, anchor: nil)
        view.prepareHeader()
        let prepared = try XCTUnwrap(view.preparedHeader)
        XCTAssertNil(prepared.slide)
        let picker = try XCTUnwrap(prepared.subviews.compactMap { $0 as? TableFormatPicker }.first)
        XCTAssertEqual(picker.accessibilityLabel(), "Copy table")
        let menu = try XCTUnwrap(picker.menu)
        let items = menu.items
        XCTAssertEqual(items.count, 2)
        XCTAssertTrue(items.allSatisfy { $0.image == nil && $0.target === prepared && $0.action != nil })
        view.move(view.model.top(prepared.index) - 50)
        XCTAssertTrue(view.tiles[prepared.index] === prepared)
        // A detached menu's update() validates items without opening it.
        // Drive the delegate callback without presenting a system popup.
        XCTAssertTrue(menu.delegate === picker)
        menu.delegate?.menuNeedsUpdate?(menu)
        menu.update()
        XCTAssertTrue(items.allSatisfy { $0.image != nil && $0.isEnabled })
        let images = items.map { $0.image }
        menu.delegate?.menuNeedsUpdate?(menu)
        menu.update()
        XCTAssertTrue(zip(items, images).allSatisfy { $0.image === $1 })
        view.closeDocument()
        XCTAssertNil(prepared.reader)
        XCTAssertNil(view.preparedHeader)
    }
}
