import AppKit
import ReaderCore
import XCTest

@testable import ReaderRendering

extension RenderingTests {
    @MainActor private func trackLayout(_ text: RunView, in tracked: NSHashTable<NSTextLayoutFragment>) throws {
        let manager = try XCTUnwrap(text.textLayoutManager)
        manager.enumerateTextLayoutFragments(from: manager.documentRange.location, options: [.ensuresLayout]) {
            tracked.add($0)
            return true
        }
        XCTAssertFalse(tracked.allObjects.isEmpty)
    }

    @MainActor func testLayoutRetirementKeepsEmptyViewsWithoutPastParagraphs() throws {
        let restore = normalRenderingCaches()
        RunView.purge()
        defer { RunView.purge(); restore() }
        let doc = try parse((0..<72).map { "Text **sample** \($0) 🧭 " + String(repeating: "中英 mix ", count: $0 % 17) }
            .joined(separator: "\n\n"))
        let view = reader()
        let tracked = NSHashTable<NSTextLayoutFragment>.weakObjects()
        var held = [RunView]()
        try autoreleasepool {
            view.show(doc, source: false, style: ReadingStyle(), anchor: nil)
            held = view.tiles.values.flatMap(\.texts)
            XCTAssertGreaterThan(held.count, 5)
            for text in held { try trackLayout(text, in: tracked) }
            view.closeDocument()
        }
        XCTAssertTrue(held.allSatisfy { $0.reader == nil && $0.string.isEmpty && $0.original.length == 0 })
        XCTAssertEqual(RunView.pooledCount, held.count)
        XCTAssertEqual(tracked.allObjects.count, 0)
        try autoreleasepool {
            let next = try parse("A new paragraph with **compass** and 🧭")
            view.show(next, source: false, style: ReadingStyle(), anchor: nil)
            defer { view.closeDocument() }
            let run = try XCTUnwrap(view.tiles[0]?.texts.first)
            XCTAssertTrue(held.contains { $0 === run })
            let word = next.body.range(of: "compass")
            XCTAssertEqual(run.word(at: word.location + 1), word)
            XCTAssertGreaterThan(run.rect(at: word.location).height, 0)
        }
    }

    @MainActor func testLayoutRetirementRebindsRowsWithoutHoldingOldColumns() throws {
        let doc = try parse("| A | B |\n| --- | --- |\n" + (0..<54).map {
            "| \($0) | chapter \(String(repeating: "x", count: $0 % 8 + 1)) |"
        }.joined(separator: "\n"))
        let view = reader()
        view.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        defer { view.closeDocument() }
        let row = autoreleasepool { Tile(view, 1) }
        defer { row.detach() }
        let run = try XCTUnwrap(row.texts.first)
        let tracked = NSHashTable<NSTextLayoutFragment>.weakObjects()
        for index in 2...50 {
            try autoreleasepool {
                try trackLayout(run, in: tracked)
                XCTAssertTrue(row.reuseRow(at: index))
                XCTAssertIdentical(row.texts.first, run)
                XCTAssertEqual(run.string, doc.body.substring(with: run.range))
                let second = try XCTUnwrap(run.columns.last)
                XCTAssertEqual(run.cellRange(at: second.location), second)
                XCTAssertGreaterThan(run.rect(at: second.location).minX, run.rect(at: run.range.location).minX)
            }
        }
        XCTAssertEqual(tracked.allObjects.count, 0)
    }

    @MainActor func testLayoutRetirementClearsReplacedSelectionWhileKeepingWordPositions() throws {
        let doc = try parse("🪶 café **travel** 旅行 👨‍👩‍👧‍👦")
        let view = reader()
        view.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        defer { view.closeDocument() }
        let run = try XCTUnwrap(view.tiles[0]?.texts.first)
        let tracked = NSHashTable<NSTextLayoutFragment>.weakObjects()
        let word = doc.body.range(of: "travel")
        let rect = run.rect(at: word.location)
        for i in 0..<24 {
            try autoreleasepool {
                try trackLayout(run, in: tracked)
                view.base = word.location
                view.focus = i.isMultiple(of: 2) ? NSMaxRange(word) : word.location
                run.decorate(view, onlySelection: true)
                XCTAssertEqual(run.word(at: word.location + 2), word)
                XCTAssertEqual(run.rect(at: word.location), rect)
                XCTAssertEqual(run.string, doc.body.substring(with: run.range))
            }
        }
        XCTAssertEqual(tracked.allObjects.count, 0)
    }
}

extension RenderingTests {
    @MainActor func testLayoutRetirementReleasesFragmentsAfterMixedViewportScrolls() throws {
        let restore = normalRenderingCaches()
        RunView.purge()
        defer { RunView.purge(); restore() }
        let copy = (0..<60).map { i in
            "Paragraph \(i) 中英混排 **strong** 🧭 [more](#section)\n\n" +
            "| n | details |\n| --- | --- |\n| \(i) | sample value |\n| 🪶 | résumé |\n\n"
        }.joined()
        let view = reader()
        let panel = NSPanel(contentRect: view.frame, styleMask: [.nonactivatingPanel, .borderless],
                            backing: .buffered, defer: false)
        panel.contentView = view.scrollView
        defer { panel.contentView = nil }
        let doc = try parse(copy)
        for source in [false, true] {
            let tracked = NSHashTable<NSTextLayoutFragment>.weakObjects()
            try autoreleasepool {
                view.show(doc, source: source, style: ReadingStyle(), anchor: nil)
                for step in 0..<50 {
                    try autoreleasepool {
                        view.move(CGFloat(step * 84))
                        panel.displayIfNeeded()
                        for text in view.tiles.values.flatMap(\.texts) where !text.string.isEmpty {
                            try trackLayout(text, in: tracked)
                        }
                    }
                }
                XCTAssertGreaterThan(view.viewport.minY, 4000)
                XCTAssertGreaterThan(tracked.allObjects.count, 4)
                view.closeDocument()
            }
            XCTAssertFalse(panel.isVisible || panel.isKeyWindow)
            XCTAssertGreaterThan(RunView.pooledCount, 0)
            XCTAssertEqual(tracked.allObjects.count, 0, "source = \(source)")
        }
    }
}

extension RenderingTests {
    @MainActor func testLayoutRetirementClearsTheUncoloredPassAfterSyntaxDelivery() async throws {
        let restore = normalRenderingCaches()
        RunView.purge()
        defer { RunView.purge(); restore() }
        let view = reader()
        let code = "func read(_ file: URL) throws -> Data {\n    try Data(contentsOf: file)\n}"
        let doc = try parse("~~~swift\n" + code + "\n~~~")
        let style = ReadingStyle()
        let point = doc.body.range(of: "func").location
        for _ in 0..<2 {
            let tracked = NSHashTable<NSTextLayoutFragment>.weakObjects()
            let run = try autoreleasepool { () throws -> RunView in
                view.show(doc, source: false, style: style, anchor: nil)
                let text = try XCTUnwrap(view.tiles[view.model.index(point)]?.texts.first)
                try trackLayout(text, in: tracked)
                return text
            }
            let offset = point - run.range.location
            let color = CodeRole.keyword.color(dark: style.dark)
            let deadline = Date().addingTimeInterval(3)
            while run.original.attribute(.foregroundColor, at: offset, effectiveRange: nil) as? NSColor != color,
                  Date() < deadline {
                try await Task.sleep(nanoseconds: 1_000_000)
            }
            XCTAssertEqual(run.original.attribute(.foregroundColor, at: offset, effectiveRange: nil) as? NSColor, color)
            try autoreleasepool {
                try trackLayout(run, in: tracked)
                XCTAssertEqual(run.word(at: point + 1), NSRange(location: point, length: 4))
                view.closeDocument()
            }
            XCTAssertTrue(run.string.isEmpty)
            XCTAssertEqual(tracked.allObjects.count, 0)
        }
    }
}
