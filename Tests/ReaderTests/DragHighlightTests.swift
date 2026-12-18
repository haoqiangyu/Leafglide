import AppKit
import ReaderCore
import XCTest

@testable import ReaderRendering

extension RenderingTests {
    @MainActor func testMixedDragKeepsSearchStorageAndRestoresPixelsAfterReversal() throws {
        let source = String(repeating: "正文 **加粗** [链接](guide.md) ~~删除~~ `value` 0 ", count: 65)
        let doc = try parse(source)
        let view = reader()
        let window = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = view.scrollView
        defer {
            view.closeDocument()
            window.contentView = nil
        }
        for dark in [false, true] {
            var style = ReadingStyle()
            style.dark = dark
            view.show(doc, source: false, style: style, anchor: nil, restore: true)
            let hits = Search.matches(in: doc.body, query: "0")
            let code = doc.body.range(of: "value")
            view.search(hits, index: 0, jump: false)
            window.display()
            let run = try XCTUnwrap(view.tiles[0]?.texts.first)
            let storage = try XCTUnwrap(run.textStorage)
            XCTAssertEqual(storage, run.original)
            let target = run.rect(at: code.location)
            func snapshot() throws -> Data {
                let bitmap = try XCTUnwrap(run.bitmapImageRepForCachingDisplay(in: target))
                run.cacheDisplay(in: target, to: bitmap)
                return try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            }
            let idle = try snapshot()
            view.interacting = true
            view.base = 0
            for end in [NSMaxRange(code), NSMaxRange(run.range), NSMaxRange(hits[0]), 1, NSMaxRange(code)] {
                view.focus = end
                view.changedSelection()
                XCTAssertEqual(run.rect(at: code.location), target)
                XCTAssertEqual(storage, run.original, "Moving the endpoint must preserve attributed text")
                XCTAssertEqual(view.selectedText, doc.copy(view.selection))
                XCTAssertEqual(try snapshot() != idle, end > code.location)
            }
            view.interacting = false
            view.changedSelection()
            XCTAssertNotEqual(try snapshot(), idle)
            view.focus = 0
            view.changedSelection()
            XCTAssertEqual(try snapshot(), idle)
            XCTAssertEqual(storage, run.original)
        }
    }
}

extension RenderingTests {
    @MainActor func testLayerBackedSearchGeometryAndReuse() throws {
        let view = reader()
        let window = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = view.scrollView
        defer {
            view.closeDocument()
            window.contentView = nil
        }
        let doc = try parse(String(repeating: "012 אבג 456 👩🏽‍💻 890 abcdefg ", count: 500))
        let hits = Search.matches(in: doc.body, query: "אבג")
        view.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        func present() {
            window.display()
            CATransaction.flush()
        }
        func paths(_ run: RunView) -> [CAShapeLayer] {
            run.subviews.flatMap { $0.layer?.sublayers?.compactMap { $0 as? CAShapeLayer } ?? [] }
        }
        view.search(hits, index: 0, jump: false)
        present()
        let run = try XCTUnwrap(view.tiles[0]?.texts.first)
        let list = paths(run)
        XCTAssertEqual(list.count, 2)
        let all = try XCTUnwrap(list.first)
        let current = try XCTUnwrap(list.last)
        let first = run.rect(at: hits[0].location)
        let host = try XCTUnwrap(run.layer)
        func contains(_ shape: CAShapeLayer, _ rect: NSRect) -> Bool {
            let point = shape.convert(NSPoint(x: rect.midX, y: rect.midY), from: host)
            return shape.path?.contains(point) ?? false
        }
        // Capture the actual composited layers separately from AppKit's
        // cacheDisplay path. The active mark has two translucent fills,
        // while every other hit has only the yellow fill.
        func assertActive(_ rect: NSRect) throws {
            let layer = try XCTUnwrap(current.superlayer)
            let width = Int(ceil(host.bounds.width))
            let height = Int(ceil(host.bounds.height))
            let canvas = try XCTUnwrap(
                CGContext(
                    data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            )
            canvas.translateBy(x: 0, y: CGFloat(height))
            canvas.scaleBy(x: 1, y: -1)
            layer.render(in: canvas)
            let bytes = try XCTUnwrap(canvas.data).assumingMemoryBound(to: UInt8.self)
            let pixel = Int(rect.midY) * width + Int(rect.midX)
            XCTAssertGreaterThan(bytes[pixel * 4 + 3], 150)
            XCTAssertLessThan(bytes[3], 100)
        }
        try assertActive(first)
        XCTAssertTrue(contains(current, first))
        XCTAssertFalse(contains(all, run.rect(at: 0)))
        for hit in hits where NSLocationInRange(hit.location, run.range) {
            XCTAssertTrue(contains(all, run.rect(at: hit.location)))
        }
        view.search(hits, index: 2, jump: false)
        present()
        XCTAssertFalse(contains(current, first))
        XCTAssertTrue(contains(current, run.rect(at: hits[2].location)))
        try assertActive(run.rect(at: hits[2].location))
        view.interacting = true
        view.base = hits[1].location
        view.focus = NSMaxRange(hits[3])
        view.changedSelection()
        present()
        let selection = try XCTUnwrap(paths(run).last)
        XCTAssertEqual(paths(run).count, 3)
        XCTAssertTrue(contains(selection, run.rect(at: hits[2].location)))
        XCTAssertFalse(contains(selection, first))
        view.interacting = false
        view.focus = view.base
        view.changedSelection()
        present()
        XCTAssertNil(selection.superlayer?.superlayer)
        view.search([], index: -1, jump: false)
        present()
        XCTAssertTrue(paths(run).isEmpty)
        XCTAssertTrue(run.subviews.isEmpty)
    }
}

extension RenderingTests {
    @MainActor func testDenseWrappedMatchesPreserveEveryTextKitBox() throws {
        let view = reader()
        let window = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = view.scrollView
        defer {
            view.closeDocument()
            window.contentView = nil
        }
        for (key, query) in [("Q02", "aa"), ("Q03", "文中")] {
            let doc = try fixture(key)
            let matches = Search.matches(in: doc.body, query: query)
            view.show(doc, source: false, style: ReadingStyle(), anchor: nil)
            view.search(matches, index: 0, jump: true)
            window.display()
            CATransaction.flush()
            var checked = 0
            for tile in view.tiles.values where tile.frame.intersects(view.viewport) {
                for run in tile.texts {
                    let layers = run.subviews.flatMap {
                        $0.layer?.sublayers?.compactMap { $0 as? CAShapeLayer } ?? []
                    }
                    guard let shape = layers.first, let path = shape.path else { continue }
                    let host = try XCTUnwrap(run.layer)
                    for match in matches {
                        if match.location >= NSMaxRange(run.range) { break }
                        let part = NSIntersectionRange(run.range, match)
                        run.segments(part) { rect in
                            guard rect.width > 1 && rect.height > 1 else { return }
                            let p = NSPoint(x: rect.midX, y: rect.midY)
                            XCTAssertTrue(path.contains(shape.convert(p, from: host)), "\(key) \(match) \(rect)")
                            checked += 1
                        }
                    }
                }
            }
            XCTAssertGreaterThan(checked, 500, key)
        }
    }
}
