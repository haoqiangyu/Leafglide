import AppKit
import XCTest

@testable import ReaderCore
@testable import ReaderRendering

private func notes(_ doc: Snapshot) -> [Span] {
    doc.blocks.flatMap { block in
        block.spans.filter {
            if case .footnote = $0.style { return true }
            return false
        }
    }
}

extension DocumentTests {
    func testNoteNumbersFollowReferencesAndPreserveText() throws {
        let doc = try parse("""
            [^z]: Last

            [^unused]: No link

            先[^a]: 说明 📖 后[^z][^a]，未定义[^missing]: 原文

            [^a]: First

            [^a]: Duplicate
            """)
        XCTAssertEqual(doc.copy(), """
            [2] Last
            [^unused]: No link
            先[1]: 说明 📖 后[2][1]，未定义[^missing]: 原文
            [1] First
            [^a]: Duplicate
            """)
        let items = notes(doc)
        XCTAssertEqual(items.count, 5)
        var trail = FootnoteTrail()
        for item in items {
            XCTAssertNotNil(trail.follow(item, in: doc))
            let p = item.range.location
            XCTAssertEqual(doc.position(sourceOffset: doc.sourcePosition(p)), p)
        }
    }

    func testNoteLabelsLeaveLinksMathAndCodeIntact() throws {
        let doc = try parse(#"""
            \[^n] `[^n]` $x[^n]$ [^n](guide.md) ![^n](graph.png) [label [^n]](dest.md) **注[^n]**

            > [^n]: 引用
            """#)
        XCTAssertEqual(notes(doc).count, 2)
        XCTAssertEqual(doc.objects.map { $0.1 }, ["x[^n]"])
        let links = doc.blocks[0].spans.compactMap { span -> String? in
            switch span.style {
            case .image(let path), .link(let path): return path
            default: return nil
            }
        }
        XCTAssertEqual(links, ["guide.md", "graph.png", "dest.md"])
        XCTAssertTrue(doc.copy().contains("[^n] [^n]"))
        XCTAssertTrue(doc.copy().contains("label [^n] 注[1]"))
    }

    func testNoteOriginsAcrossReparseAndTabs() throws {
        let raw = "甲[^a]\n中文\n乙[^a]\n\n[^a]: end"
        let first = try parse(raw)
        let second = try MarkdownAdapter.parse(first.source, preserveBreaks: true)
        let a = notes(first), b = notes(second)
        guard a.count == 3, b.count == 3 else { return XCTFail() }
        var tab = FootnoteTrail(), other = FootnoteTrail()
        XCTAssertEqual(tab.follow(a[1], in: first), a[2].range.location)
        XCTAssertNotEqual(a[1].range.location, b[1].range.location)
        XCTAssertEqual(tab.follow(b[2], in: second), b[1].range.location)
        XCTAssertEqual(other.follow(b[2], in: second), b[0].range.location)
        let changed = try parse(raw + "!")
        let updated = notes(changed)
        XCTAssertEqual(tab.follow(updated[2], in: changed), updated[0].range.location)
    }

    func testNoteIdentitySurvivesWorkerPacketAndHeadingCollisions() throws {
        for headingsFirst in [false, true] {
            let heading = "# fn-1\n\n# ref-1\n\n# fn-1\n\n"
            let text = "甲[^n]\n\n乙[^n]\n\n[^n]: 释义\n\n"
            let doc = try parse(headingsFirst ? heading + text : text + heading)
            let packet = try SnapshotPacket()
            try packet.encode(doc)
            let copy = try packet.decode(doc.source)
            XCTAssertEqual(copy.headings.map(\.id), ["fn-1", "ref-1", "fn-1-1"])
            for h in copy.headings { XCTAssertEqual(copy.targets[h.id], copy.blocks[h.block].range.location) }
            let items = notes(copy)
            guard items.count == 3 else { return XCTFail() }
            var trail = FootnoteTrail()
            for i in [1, 0, 1] {
                XCTAssertEqual(trail.follow(items[i], in: copy), items[2].range.location)
                XCTAssertEqual(trail.follow(items[2], in: copy), items[i].range.location)
            }
        }
    }
}

extension RenderingTests {
    @MainActor func testDenseNoteBoundaryAndActivation() throws {
        let doc = try parse(String(repeating: "甲乙丙丁[^n]", count: 8000) + "\n\n[^n]: note")
        let v = reader()
        defer { v.closeDocument() }
        let items = notes(doc)
        guard items.count == 8001 else { return XCTFail() }
        var trail = FootnoteTrail(), positions = [Int]()
        v.onFootnote = { span in
            guard let p = trail.follow(span, in: doc) else { return false }
            positions.append(p)
            return true
        }
        v.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        for item in items {
            XCTAssertEqual(v.model.index(item.range.location), v.model.index(NSMaxRange(item.range) - 1))
        }
        for i in [0, 45, 46, 7900, 8000] {
            let p = items[i].range.location + 1
            v.jump(to: p)
            let tile = try XCTUnwrap(v.tiles[v.model.index(p)])
            let run = try XCTUnwrap(tile.texts.first { NSLocationInRange(p, $0.range) })
            let r = run.rect(at: p)
            run.activate(at: NSPoint(x: r.midX, y: r.midY))
            XCTAssertEqual(positions.last, items[i == 8000 ? 7900 : 8000].range.location)
        }
        XCTAssertEqual(positions.count, 5)
    }

    @MainActor func testNotePressThroughAccessibilityAndTable() throws {
        let doc = try parse("First[^n]\n\n| key | value |\n|---|---|\n| entry | 本文[^n] |\n\n[^n]: End")
        let v = reader()
        defer { v.closeDocument() }
        let items = notes(doc)
        guard items.count == 3 else { return XCTFail() }
        var trail = FootnoteTrail(), positions = [Int]()
        v.onFootnote = { span in
            guard let p = trail.follow(span, in: doc) else { return false }
            positions.append(p)
            return true
        }
        v.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        let ax = v.page.documentElement
        XCTAssertTrue(ax.accessibilityCustomRotors().contains { $0.type == .link })
        for i in [1, 2] {
            ax.setAccessibilitySelectedTextRange(items[i].range)
            XCTAssertTrue(ax.accessibilityPerformPress())
            XCTAssertEqual(positions.last, items[3 - i].range.location)
        }
        v.show(doc, source: true, style: ReadingStyle(), anchor: nil)
        XCTAssertFalse(ax.accessibilityPerformPress())
        XCTAssertEqual(positions.count, 2)
    }
}

extension DocumentTests {
    func testHiddenNoteMarkersCannotConsumeNumbersOrCreateDeadLinks() throws {
        let raw = """
            [A [^hidden]](a.md) [B [^later]](b.md)

            [^used] followed by [^later]

            [^later]: Last

            [^hidden]: Unused

            [^used]: First
            """
        let doc = try parse(raw)
        XCTAssertEqual(doc.copy(), """
            A [^hidden] B [^later]
            [1] followed by [2]
            [2] Last
            [^hidden]: Unused
            [1] First
            """)
        XCTAssertEqual(notes(doc).count, 4)
        XCTAssertEqual(doc.targets.count, 4)
        XCTAssertEqual(try MarkdownAdapter.preview(doc.source, cancelled: { false }).copy(), doc.copy())
    }

    func testNoteTrailEvictionAndComplexityBoundary() throws {
        let raw = (1...101).map { "first[^\($0)] second[^\($0)]\n\n" }.joined()
            + (1...101).map { "[^\($0)]: note\n\n" }.joined()
        let doc = try parse(raw)
        let items = notes(doc)
        guard items.count == 303 else { return XCTFail() }
        var trail = FootnoteTrail()
        for i in 0..<101 {
            XCTAssertEqual(trail.follow(items[i * 2 + 1], in: doc), items[202 + i].range.location)
        }
        XCTAssertEqual(trail.follow(items[202], in: doc), items[0].range.location)
        XCTAssertEqual(trail.follow(items[203], in: doc), items[3].range.location)
        XCTAssertEqual(trail.follow(items[302], in: doc), items[201].range.location)
        let large = String(repeating: "荐[^x] ", count: 49999) + "\n\n[^x]: 终"
        let full = try parse(large)
        XCTAssertEqual(notes(full).count, 50000)
        XCTAssertTrue(full.copy().hasSuffix("[1] 终"))
        XCTAssertThrowsError(try parse("再[^x] " + large)) { XCTAssertEqual($0 as? Failure, .complexity) }
    }
}

extension RenderingTests {
    @MainActor func testNoteActionTracksReusedViewPosition() throws {
        let v = reader()
        defer { v.closeDocument() }
        let doc = try parse(String(repeating: "项[^n] ", count: 1000) + "\n\n[^n]: note")
        v.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        var pressed = -1
        v.onFootnote = {
            pressed = $0.range.location
            return true }
        let run = try XCTUnwrap(v.tiles[0]?.texts.first)
        let next = v.model.pieces[1].range
        let spans = doc.blocks[0].visibleSpans(in: next)
        let action = try XCTUnwrap(run.accessibilityCustomActions()?.first)
        XCTAssertEqual(action.handler?(), true)
        XCTAssertEqual(pressed, 1)
        XCTAssertTrue(run.moveIdenticalText(to: next, spans: spans))
        XCTAssertEqual(action.handler?(), true)
        XCTAssertEqual(pressed, next.location + 1)
    }
}

extension RenderingTests {
    @MainActor func testRapidJumpReuseBeforeNextRunLoop() async throws {
        let v = reader()
        let window = NSWindow(contentRect: v.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = v.scrollView
        defer { window.contentView = nil }
        let doc = try parse(String(repeating: "正文🧭[^n] ", count: 1500) + "\n\n[^n]: 注释")
        let items = notes(doc)
        v.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        window.display()
        for i in [41, 1080, 720, 1493, 145, 33] {
            let previous = v.jumpInk
            v.jump(to: items[i].range.location)
            XCTAssertNil(previous?.superview)
            let mark = try XCTUnwrap(v.jumpInk)
            XCTAssertTrue(mark.superview is RunView)
            XCTAssertNil(mark.hitTest(.zero))
            XCTAssertGreaterThan(mark.frame.width, 0)
            XCTAssertLessThan(mark.frame.width, 60)
        }
        let last = v.jumpInk
        v.closeDocument()
        XCTAssertNil(last?.superview)
        v.show(try parse("a"), source: false, style: ReadingStyle(), anchor: nil)
        try await Task.sleep(nanoseconds: 30_000_000)
        XCTAssertNil(v.jumpInk?.superview)
        v.closeDocument()
    }
}

extension DocumentTests {
    func testNoteOriginFollowsAppendAndRenumbering() throws {
        let raw = "甲[^a]\r\n\r\n📖 乙[^a]\r\n\r\n[^a]: end\r\n"
        var tab = FootnoteTrail()
        var previous = try parse(raw)
        let first = notes(previous)
        XCTAssertEqual(tab.follow(first[1], in: previous), first[2].range.location)
        let prefix = "前言[^b]\r\n\r\n[^b]: 初\r\n\r\n"
        for text in [raw + "追加", prefix + raw + "追加", "\u{feff}" + raw] {
            let next = try parse(text)
            let changes = try XCTUnwrap(RevisionChanges.compare(previous.source, next.source))
            tab.rebase(from: previous.source, to: next, using: changes)
            let items = notes(next)
            XCTAssertEqual(tab.follow(try XCTUnwrap(items.last), in: next), items[items.count - 2].range.location)
            previous = next
        }
    }

    func testNoteOriginDropsEditedOrDeletedReferences() throws {
        let old = try parse("甲[^a]\n\n乙[^a]\n\n丙[^a]\n\n[^a]: end")
        for edit in ["丁[^a]\n\n", "", "```\n乙[^a]\n```\n\n"] {
            var tab = FootnoteTrail()
            XCTAssertNotNil(tab.follow(notes(old)[1], in: old))
            let next = try parse("甲[^a]\n\n" + edit + "丙[^a]\n\n[^a]: end")
            let changes = try XCTUnwrap(RevisionChanges.compare(old.source, next.source))
            tab.rebase(from: old.source, to: next, using: changes)
            let items = notes(next)
            XCTAssertEqual(tab.follow(try XCTUnwrap(items.last), in: next), items[0].range.location)
        }
    }

    func testNoteOriginRejectsMismatchedChanges() throws {
        let raw = "甲[^a]\n\n乙[^a]\n\n[^a]: end"
        let old = try parse(raw), next = try parse(raw + "!")
        let other = try parse(raw + "?")
        for pair in [(old, other), (other, next)] {
            var tab = FootnoteTrail()
            XCTAssertNotNil(tab.follow(notes(old)[1], in: old))
            let changes = try XCTUnwrap(RevisionChanges.compare(pair.0.source, pair.1.source))
            tab.rebase(from: old.source, to: next, using: changes)
            let items = notes(next)
            XCTAssertEqual(tab.follow(items[2], in: next), items[0].range.location)
        }
    }
}
