import AppKit
import ReaderCore
import XCTest

@testable import ReaderRendering

extension RenderingTests {
    private func wideTable(_ rows: Int = 3) -> String {
        let header = "|" + String(repeating: "title|", count: 20) + "\n|" + String(repeating: "---|", count: 20)
        let row = (1...20).map { "cell \($0)" }.joined(separator: "|")
        return header + String(repeating: "\n|" + row + "|", count: rows) + "\n\n"
    }

    @MainActor private func wheel(x: Int32, y: Int32) throws -> NSEvent {
        let event = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel,
                                         wheelCount: 2, wheel1: y, wheel2: x, wheel3: 0))
        return try XCTUnwrap(NSEvent(cgEvent: event))
    }

    @MainActor func testHorizontalControlPassesClicksAndRoutesWheelFromTextAndHeader() throws {
        let view = reader()
        let window = NSPanel(contentRect: view.frame, styleMask: [.borderless, .nonactivatingPanel],
                             backing: .buffered, defer: false)
        let surface = view.scrollView
        window.contentView = surface
        defer { view.closeDocument(); window.contentView = nil }
        let doc = try parse(wideTable(120))
        view.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        window.display()
        let header = try XCTUnwrap(view.tiles[0]?.slide)
        let band = try XCTUnwrap(view.tiles[1]?.slide)
        let control = try XCTUnwrap(band.control)
        XCTAssertNil(header.control)
        XCTAssertTrue(control.hasHorizontalScroller)
        XCTAssertEqual(control.scrollerStyle, NSScroller.preferredScrollerStyle)
        XCTAssertTrue(control.superview === surface)
        XCTAssertEqual(control.frame.height, HorizontalControl.trackHeight)
        XCTAssertFalse(control.frame.intersects(band.convert(band.bounds, to: surface)))
        guard case .table(let grid) = doc.blocks[0].kind else { return XCTFail() }
        func target(_ column: Int) throws -> RunView {
            let cell = grid.rows[1][column]
            let run = try XCTUnwrap(view.tiles[1]?.texts.first(where: { NSLocationInRange(cell.location, $0.range) }))
            let rect = run.rect(at: cell.location)
            let point = run.convert(NSPoint(x: rect.midX, y: rect.midY), to: surface)
            XCTAssertFalse(control.frame.contains(point))
            XCTAssertNil(control.hitTest(point))
            let hit = try XCTUnwrap(surface.hitTest(surface.convert(point, to: surface.superview)))
            XCTAssertTrue(hit === run || hit.isDescendant(of: run))
            let result = view.hit(surface.convert(point, to: view.page))
            XCTAssertEqual(result.1?.cellRange(at: result.0), cell)
            return run
        }
        let initialY = view.viewport.minY
        try target(1).scrollWheel(with: wheel(x: -96, y: 0))
        let x = band.bounds.minX
        XCTAssertEqual(x, 96, accuracy: 1)
        header.scrollWheel(with: try wheel(x: -96, y: 0))
        XCTAssertEqual(band.bounds.minX, x + 96, accuracy: 1)
        XCTAssertEqual(band.bounds.minX, header.bounds.minX)
        XCTAssertEqual(control.contentView.bounds.minX, header.bounds.minX)
        XCTAssertEqual(initialY, view.viewport.minY)
        _ = try target(4)
        control.contentView.scroll(to: NSPoint(x: 360, y: 0))
        XCTAssertEqual(band.bounds.minX, 360, accuracy: 1)
        XCTAssertEqual(header.bounds.minX, 360, accuracy: 1)
        try target(6).scrollWheel(with: wheel(x: 0, y: -75))
        XCTAssertEqual(view.viewport.minY, initialY + 75, accuracy: 1)
        control.scrollWheel(with: try wheel(x: 0, y: -40))
        XCTAssertEqual(view.viewport.minY, initialY + 115, accuracy: 1)
        XCTAssertEqual(band.bounds.minX, 360, accuracy: 1)
        XCTAssertFalse(window.isVisible || window.isKeyWindow)
    }

    @MainActor func testHorizontalControlKeepsIndependentOffsetsAndFollowsVisibleBlocks() throws {
        let code = "~~~text\n" + String(repeating: "long ", count: 110) + "\n~~~\n\n"
        let doc = try parse(wideTable() + code + wideTable() + String(repeating: "body\n\n", count: 120))
        let view = reader()
        defer { view.closeDocument() }
        view.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        let slides = view.tiles.values.compactMap(\.slide).filter(\.hasHorizontalScroller)
        let byBlock = Dictionary(grouping: slides, by: \.block)
        XCTAssertEqual(byBlock.count, 3)
        let controls = Set(slides.compactMap(\.control).map(ObjectIdentifier.init))
        XCTAssertEqual(controls.count, 3)
        for block in 0..<3 {
            let slide = try XCTUnwrap(byBlock[block]?.first)
            let control = try XCTUnwrap(slide.control)
            control.contentView.scroll(to: NSPoint(x: 110 + CGFloat(block) * 53, y: 0))
        }
        for slide in view.tiles.values.compactMap(\.slide) {
            XCTAssertEqual(slide.bounds.minX, 110 + CGFloat(slide.block) * 53, accuracy: 1)
        }
        view.move(2000)
        XCTAssertTrue(slides.allSatisfy { $0.control == nil })
        XCTAssertTrue(view.scrollView.subviews.compactMap { $0 as? HorizontalControl }.allSatisfy(\.isHidden))
        view.move(0)
        for slide in view.tiles.values.compactMap(\.slide) {
            XCTAssertEqual(slide.bounds.minX, 110 + CGFloat(slide.block) * 53, accuracy: 1)
            if let control = slide.control { XCTAssertEqual(control.contentView.bounds.minX, slide.bounds.minX) }
        }
    }

    @MainActor func testHorizontalControlReuseDetachesOldBodyAndResetsOffset() throws {
        let restore = normalRenderingCaches()
        defer { restore() }
        let first = reader()
        weak var retired: Slide?
        weak var body: NSString?
        let control = try autoreleasepool { () throws -> HorizontalControl in
            let doc = try parse(wideTable())
            body = doc.body
            first.show(doc, source: false, style: ReadingStyle(), anchor: nil)
            let slide = try XCTUnwrap(first.tiles[1]?.slide)
            retired = slide
            let control = try XCTUnwrap(slide.control)
            slide.pageAcross(forward: true)
            XCTAssertGreaterThan(control.contentView.bounds.minX, 0)
            first.closeDocument()
            XCTAssertTrue(control.isHidden)
            XCTAssertNil(slide.control)
            return control
        }
        XCTAssertNil(retired)
        XCTAssertNil(body)
        let second = ReadingView(frame: first.frame, reusing: first)
        defer { second.closeDocument() }
        let code = try parse("~~~swift\n" + String(repeating: "x", count: 400) + "\n~~~")
        second.show(code, source: false, style: ReadingStyle(), anchor: nil)
        let slide = try XCTUnwrap(second.tiles[0]?.slide)
        XCTAssertTrue(slide.control === control)
        XCTAssertEqual(slide.bounds.minX, 0)
        XCTAssertEqual(control.contentView.bounds.minX, 0)
        XCTAssertEqual(control.documentView?.frame.width, slide.canvas.frame.width)
        control.contentView.scroll(to: NSPoint(x: 90, y: 0))
        XCTAssertEqual(slide.bounds.minX, 90, accuracy: 1)
        XCTAssertTrue(first.horizontal.isEmpty)
    }

    @MainActor func testHorizontalControlDoesNotTransferInFlightEvents() throws {
        for live in [false, true] {
            let view = reader()
            let doc = try parse(wideTable())
            view.show(doc, source: false, style: ReadingStyle(), anchor: nil)
            let control = try XCTUnwrap(view.tiles[1]?.slide?.control)
            if live {
                NotificationCenter.default.post(name: NSScrollView.willStartLiveScrollNotification, object: control)
            } else {
                try XCTUnwrap(view.tiles[1]?.slide).scrollWheel(with: wheel(x: -48, y: 0))
            }
            view.closeDocument()
            let next = ReadingView(frame: view.frame, reusing: view)
            next.show(doc, source: false, style: ReadingStyle(), anchor: nil)
            let slide = try XCTUnwrap(next.tiles[1]?.slide)
            XCTAssertNotNil(slide.control)
            XCTAssertFalse(slide.control === control)
            control.contentView.scroll(to: NSPoint(x: 250, y: 0))
            control.scrollWheel(with: try wheel(x: -48, y: 0))
            NotificationCenter.default.post(name: NSScrollView.didEndLiveScrollNotification, object: control)
            XCTAssertEqual(slide.bounds.minX, 0)
            next.closeDocument()
        }
    }

    @MainActor func testHorizontalControlsRemainBoundedAndEmptyUnderPressure() throws {
        let restore = normalRenderingCaches()
        defer { restore() }
        let view = reader()
        defer { view.closeDocument() }
        view.setFrameSize(NSSize(width: 920, height: 3200))
        let code = "~~~\n" + String(repeating: "x", count: 300) + "\n~~~\n\n"
        let doc = try parse(String(repeating: code, count: 80))
        func controls() -> [HorizontalControl] { view.scrollView.subviews.compactMap { $0 as? HorizontalControl } }
        view.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        XCTAssertGreaterThan(controls().count, ReaderScroller.horizontalControlLimit)
        view.closeDocument()
        let parked = Set(controls().map(ObjectIdentifier.init))
        XCTAssertEqual(parked.count, ReaderScroller.horizontalControlLimit)
        view.setFrameSize(NSSize(width: 920, height: 1600))
        for level: DispatchSource.MemoryPressureEvent in [.warning, .critical, .normal] {
            Resources.shared.applyPressure(level)
            weak var retired: Slide?
            autoreleasepool {
                view.show(doc, source: false, style: ReadingStyle(), anchor: nil)
                retired = view.tiles[0]?.slide
                XCTAssertNotNil(retired?.control)
                XCTAssertGreaterThan(controls().filter { !$0.isHidden }.count, 8)
                view.closeDocument()
            }
            XCTAssertNil(retired)
            XCTAssertEqual(Set(controls().map(ObjectIdentifier.init)), parked)
            for control in controls() {
                XCTAssertTrue(control.isHidden)
                XCTAssertTrue(control.frame.isEmpty)
                XCTAssertTrue(control.documentView?.frame.isEmpty == true)
                XCTAssertTrue(control.documentView?.subviews.isEmpty == true)
                XCTAssertNil(control.hitTest(.zero))
            }
        }
    }

    @MainActor func testHorizontalControlRoutesOrdinaryTextWheelAcrossMountBoundaries() throws {
        let view = reader()
        let panel = NSPanel(contentRect: view.frame, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.contentView = view.scrollView
        defer { view.closeDocument(); panel.contentView = nil }
        let doc = try parse(String(repeating: "A paragraph with **emphasis**.\n\n", count: 900))
        view.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        panel.display()
        var expected: CGFloat = 0
        for delta: Int32 in [-92, -630, -868, -127, 355, -1023, 162, 840, 900, 483] {
            let index = view.model.at(view.viewport.midY)
            let text = try XCTUnwrap(view.tiles[index]?.texts.first)
            text.scrollWheel(with: try wheel(x: 0, y: delta))
            expected = max(0, expected - CGFloat(delta))
            XCTAssertEqual(view.viewport.minY, expected, accuracy: 1)
            for y in [view.viewport.minY + 1, view.viewport.midY, view.viewport.maxY - 1] {
                XCTAssertTrue(view.tiles[view.model.at(y)]?.window === panel)
            }
        }
        XCTAssertGreaterThan(view.navigationVersion, 0)
        XCTAssertFalse(panel.isVisible || panel.isKeyWindow)
    }

    @MainActor func testUnwrappedSourceUsesOneTrackOutsideTextAndFixedNumbers() throws {
        let view = reader()
        let surface = view.scrollView
        let panel = NSPanel(contentRect: view.frame, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.contentView = surface
        defer { view.closeDocument(); panel.contentView = nil }
        let line = String(repeating: "测试 abc ", count: 26)
        let group = String(repeating: line + "\nshort\n", count: 150)
        let input = group + line + line + "needle\n" + group
        let doc = try parse(input)
        var style = ReadingStyle()
        view.show(doc, source: true, style: style, anchor: nil)
        panel.display()
        func active() -> [HorizontalControl] {
            surface.subviews.compactMap { $0 as? HorizontalControl }.filter { !$0.isHidden }
        }
        let slide = try XCTUnwrap(view.tiles[0]?.slide)
        let track = try XCTUnwrap(slide.control)
        let number = try XCTUnwrap(view.tiles[0]?.subviews.compactMap { $0 as? ReadingLabel }.first)
        let gutter = number.convert(number.bounds, to: view.page)
        let width = slide.canvas.frame.width
        for mode in [NSScroller.Style.legacy, .overlay] {
            track.scrollerStyle = mode
            panel.display()
            let knob = try XCTUnwrap(track.horizontalScroller)
            XCTAssertLessThanOrEqual(knob.frame.height, track.bounds.height)
            XCTAssertGreaterThan(knob.knobProportion, 0)
            XCTAssertLessThan(knob.knobProportion, 1)
        }
        XCTAssertGreaterThanOrEqual(slide.frame.minX - gutter.maxX, 8)
        XCTAssertEqual(track.convert(track.bounds, to: view.page).maxY, view.viewport.maxY, accuracy: 1)
        XCTAssertFalse(track.frame.intersects(slide.convert(slide.bounds, to: surface)))
        let short = try XCTUnwrap(view.tiles[1]?.texts.first)
        let x = short.convert(short.bounds, to: view.page).minX
        short.scrollWheel(with: try wheel(x: -120, y: 0))
        XCTAssertEqual(short.convert(short.bounds, to: view.page).minX, x - 120, accuracy: 1)
        XCTAssertEqual(number.convert(number.bounds, to: view.page), gutter)
        let run = try XCTUnwrap(view.tiles[0]?.texts.first)
        let rect = run.convert(run.rect(at: 40), to: view.page)
        let hit = view.hit(NSPoint(x: rect.minX + 0.5, y: rect.midY))
        XCTAssertEqual(hit.0, 40)
        XCTAssertTrue(hit.1 === run)
        for y: CGFloat in [105, 950, 1800, 9000, 0] {
            view.move(y)
            XCTAssertEqual(active().count, 1)
            XCTAssertTrue(slide.control === track)
            XCTAssertTrue(view.tiles.values.allSatisfy { $0.slide === slide })
            XCTAssertEqual(slide.bounds.minX, 120, accuracy: 1)
        }
        let hits = Search.matches(in: view.model.text, query: "needle")
        view.search(hits, index: 0, jump: true)
        XCTAssertGreaterThan(slide.canvas.frame.width, width)
        XCTAssertGreaterThan(slide.bounds.minX, 120)
        let p = hits[0].location
        let found = try XCTUnwrap(view.tiles[view.model.index(p)]?.texts.first)
        XCTAssertTrue(found.visibleRect.intersects(found.rect(at: p)))
        view.base = p
        view.focus = p + 6
        view.changedSelection()
        XCTAssertEqual(view.selectedText, "needle")
        view.jump(to: view.model.pieces[1].range.location, flash: false)
        XCTAssertEqual(slide.bounds.minX, 0)
        style.wrap = true
        view.show(doc, source: true, style: style, anchor: nil)
        XCTAssertTrue(active().isEmpty)
        XCTAssertTrue(view.tiles.values.allSatisfy { $0.slide == nil })
        XCTAssertFalse(panel.isVisible || panel.isKeyWindow)
    }

    @MainActor func testLongFencedCodeSharesTrackAcrossSlicesAndKeepsActionsFixed() throws {
        let line = String(repeating: "abcdef ", count: 27)
        let doc = try parse("~~~text\n" + String(repeating: line + "\nshort\n", count: 130) + "~~~\n")
        let view = reader()
        defer { view.closeDocument() }
        view.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        let header = try XCTUnwrap(view.tiles[0])
        let button = try XCTUnwrap(header.subviews.compactMap { $0 as? ReadingAction }.first)
        let before = button.convert(button.bounds, to: view.page)
        let slide = try XCTUnwrap(header.slide)
        let control = try XCTUnwrap(slide.control)
        slide.pageAcross(forward: true)
        XCTAssertEqual(before, button.convert(button.bounds, to: view.page))
        for y: CGFloat in [0, 480, 1520, 10000, 0] {
            view.move(y)
            XCTAssertTrue(view.tiles.values.allSatisfy { $0.slide === slide })
            XCTAssertTrue(slide.control === control)
            XCTAssertGreaterThan(slide.bounds.minX, 0)
            let track = control.convert(control.bounds, to: view.page)
            XCTAssertGreaterThanOrEqual(track.minY, slide.frame.maxY)
            XCTAssertLessThanOrEqual(track.maxY, view.viewport.maxY)
            XCTAssertLessThanOrEqual(track.maxY, view.model.top(view.model.pieces.count))
        }
        view.selectAll(false)
        XCTAssertEqual(view.selectedText, doc.body as String)
    }

    @MainActor func testPrefetchAndTableHeaderHandoffNeverOverlayText() throws {
        let view = reader()
        defer { view.closeDocument() }
        let doc = try parse(String(repeating: "line\n\n", count: 18) + wideTable(10))
        view.setFrameSize(NSSize(width: 640, height: 310))
        view.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        view.jump(to: doc.blocks.last!.range.location, flash: false)
        let header = try XCTUnwrap(view.tiles[18])
        let top = header.frame.minY
        for visible: CGFloat in [-12, 20, 64, 84, 180, 62, -5] {
            view.move(top + visible - view.viewport.height)
            let controls = view.scrollView.subviews.compactMap { $0 as? HorizontalControl }.filter { !$0.isHidden }
            XCTAssertEqual(controls.count, visible < 50 ? 0 : 1)
            for control in controls {
                for slide in view.tiles.values.compactMap(\.slide) where !slide.isHidden {
                    XCTAssertFalse(control.frame.intersects(slide.convert(slide.bounds, to: view.scrollView)))
                }
            }
        }
    }
}
