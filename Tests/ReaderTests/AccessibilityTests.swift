import AppKit
import ReaderCore
import XCTest

@testable import ReaderRendering

extension RenderingTests {
    @MainActor func testAXLogicalLinesAndGraphemesStayIndexedOffscreen() throws {
        let v = reader()
        defer { v.closeDocument() }
        let text = String(repeating: "中文👩🏽‍💻\r\n\r\n", count: 3000) + "## e\u{301}nd\r\n"
        let doc = try parse(text)
        let proxy = v.page.documentElement
        for source in [false, true] {
            v.show(doc, source: source, style: ReadingStyle(), anchor: nil)
            let body = v.model.text
            let last = body.range(of: "e\u{301}nd")
            let line = source ? 6000 : 3000
            XCTAssertEqual(proxy.accessibilityLine(for: last.location), line)
            let r = proxy.accessibilityRange(forLine: line)
            XCTAssertEqual(proxy.accessibilityString(for: r), source ? "## e\u{301}nd\r\n" : "e\u{301}nd")
            XCTAssertEqual(
                proxy.accessibilityRange(for: last.location + 1), NSRange(location: last.location, length: 2))
            let emoji = body.range(of: "👩🏽‍💻")
            XCTAssertEqual(proxy.accessibilityRange(for: emoji.location + 3), emoji)
            XCTAssertEqual(proxy.accessibilityRange(forLine: line + 2).location, NSNotFound)
            XCTAssertEqual(proxy.accessibilityLine(for: body.length + 1), NSNotFound)
            XCTAssertEqual(proxy.accessibilityLine(for: body.length), line + (source ? 1 : 0))
            XCTAssertFalse(v.tiles.keys.contains(v.model.index(last.location)))
        }
    }
    @MainActor func testAXTableSelectionHonorsCellRowAndWholeTableBoundaries() throws {
        let v = reader()
        defer { v.closeDocument() }
        let doc = try parse("Before\n\nA | B\n---|---\nfoo | text\nbar | end\n\nAfter")
        v.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        let proxy = v.page.documentElement
        let table = doc.blocks[1]
        guard case .table(let grid) = table.kind else { return XCTFail() }
        let row = try XCTUnwrap(grid.rows.bounds(of: 1))
        proxy.setAccessibilitySelectedTextRange(row)
        XCTAssertEqual(v.selection, row)
        let cell = grid.rows[1][1]
        proxy.setAccessibilitySelectedTextRange(cell)
        XCTAssertEqual(v.selection, cell)
        v.selectAll(false)
        XCTAssertEqual(v.selection, cell)
        proxy.setAccessibilitySelectedTextRange(
            NSRange(location: cell.location, length: doc.body.length - cell.location))
        XCTAssertEqual(v.selection.location, table.range.location)
        proxy.setAccessibilitySelectedTextRange(NSRange(location: 0, length: table.range.location))
        XCTAssertEqual(v.selectedText, "Before\n")
    }
    @MainActor func testAXRotorAvailableForOffscreenContent() throws {
        let v = reader()
        defer { v.closeDocument() }
        let doc = try parse(
            "# Start\n\n" + String(repeating: "hello\n\n", count: 3000) + "## End\n\n[Link](end.md)")
        v.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        let ax = v.page.documentElement
        XCTAssertTrue(ax.isAccessibilityElement())
        XCTAssertTrue(ax.accessibilityCustomRotors().contains { $0.type == .heading })
        XCTAssertTrue(ax.accessibilityCustomRotors().contains { $0.type == .link })
    }

    @MainActor func testFocusedPageSharesDocumentRotorsAndResetsWithSourceAndRevision() throws {
        let v = reader()
        let page = v.page
        let doc = try parse("# Start\n\n[Link](end.md)")
        v.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        let original = page.accessibilityCustomRotors()
        XCTAssertEqual(original.map(\.type), [.heading, .link])
        let child = page.documentElement.accessibilityCustomRotors()
        XCTAssertEqual(original.map(ObjectIdentifier.init), child.map(ObjectIdentifier.init))
        v.show(doc, source: true, style: ReadingStyle(), anchor: nil)
        XCTAssertTrue(page.accessibilityCustomRotors().isEmpty)
        v.show(try parse("# Replacement"), source: false, style: ReadingStyle(), anchor: nil)
        let current = page.accessibilityCustomRotors()
        XCTAssertEqual(current.map(\.type), [.heading])
        XCTAssertFalse(current.first === original.first)
        v.closeDocument()
        XCTAssertTrue(page.accessibilityCustomRotors().isEmpty)
    }

    @MainActor func testAXRotorOrderFilterLoadAndExpiry() throws {
        let v = reader()
        let window = NSWindow(contentRect: v.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = v.scrollView
        defer {
            v.closeDocument()
            window.contentView = nil
        }
        let doc = try parse(
            "# Intro\n\n[Read](a.md)\n\n" + String(repeating: "Para\n\n", count: 1500)
                + "## Café 👩🏽‍💻\n\n[Read](b.md) · [End](c.md)\n\n### Last\n")
        v.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        window.display()
        let ax = v.page.documentElement
        let rotors = ax.accessibilityCustomRotors()
        let heading = try XCTUnwrap(rotors.first { $0.type == .heading })
        let delegate = try XCTUnwrap(heading.itemSearchDelegate)
        let loader = try XCTUnwrap(heading.itemLoadingDelegate)
        let p = NSAccessibilityCustomRotor.SearchParameters()
        p.filterString = "cafe"
        p.searchDirection = .next
        let hit = try XCTUnwrap(delegate.rotor(heading, resultFor: p))
        XCTAssertTrue(hit.customLabel?.contains("Café 👩🏽‍💻") == true)
        XCTAssertEqual(hit.targetRange, doc.blocks[doc.headings[1].block].range)
        let token = try XCTUnwrap(hit.itemLoadingToken)
        XCTAssertTrue(ax.accessibilityFrame(for: hit.targetRange).isEmpty)
        XCTAssertLessThan(v.viewport.minY, 30)
        XCTAssertTrue(loader.accessibilityElement(withToken: token) === ax)
        XCTAssertEqual(loader.accessibilityRangeInTargetElement?(withToken: token), hit.targetRange)
        XCTAssertFalse(ax.accessibilityFrame(for: hit.targetRange).isEmpty)
        XCTAssertTrue(v.tiles.keys.contains(v.model.index(hit.targetRange.location)))
        p.filterString = ""
        p.currentItem = hit
        let last = try XCTUnwrap(delegate.rotor(heading, resultFor: p))
        p.currentItem = last
        XCTAssertNil(delegate.rotor(heading, resultFor: p))
        p.searchDirection = .previous
        XCTAssertEqual(delegate.rotor(heading, resultFor: p)?.targetRange, hit.targetRange)
        let links = try XCTUnwrap(rotors.first { $0.type == .link })
        p.searchDirection = .next
        p.currentItem = nil
        for dest in ["a.md", "b.md", "c.md"] {
            let link = try XCTUnwrap(delegate.rotor(links, resultFor: p))
            p.currentItem = link
            ax.setAccessibilitySelectedTextRange(link.targetRange)
            var activated: String?
            v.onLink = { activated = $0 }
            XCTAssertTrue(ax.accessibilityPerformPress())
            XCTAssertEqual(activated, dest)
        }
        let oldAction = try XCTUnwrap(ax.accessibilityCustomActions()?.first)
        let previous = v.doc.revision
        v.show(try parse("# Replacement"), source: false, style: ReadingStyle(), anchor: nil)
        XCTAssertNotEqual(v.doc.revision, previous)
        XCTAssertNil(loader.accessibilityElement(withToken: token))
        XCTAssertNil(delegate.rotor(heading, resultFor: p))
        XCTAssertEqual(oldAction.handler?(), false)
        XCTAssertEqual(v.viewport.minY, 0)
        let current = try XCTUnwrap(ax.accessibilityCustomRotors().first?.itemLoadingDelegate)
        XCTAssertNil(current.accessibilityElement(withToken: token))
        XCTAssertNil(current.accessibilityElement(withToken: "broken" as NSString))
    }

    @MainActor func testAXRowsLookUpAcrossTablesAndCopyWithoutLosingFocus() throws {
        let v = reader()
        defer { v.closeDocument() }
        let doc = try parse(
            """
            Head | Item
            ---|---
            A | Café
            B | row

            Note

            X | Y
            ---|---
            C | Cafe
            D | cafe
            """)
        var style = ReadingStyle()
        style.chinese = false
        v.show(doc, source: false, style: style, anchor: nil)
        let ax = v.page.documentElement
        let rows = try XCTUnwrap(ax.accessibilityCustomRotors().first { $0.label == "Table rows" })
        let delegate = try XCTUnwrap(rows.itemSearchDelegate)
        let p = NSAccessibilityCustomRotor.SearchParameters()
        var copied: String?
        v.onCopy = { copied = $0 }
        for forward in [true, false] {
            p.searchDirection = forward ? .next : .previous
            p.currentItem = nil
            p.filterString = "CAFE"
            let expected = ["A\tCafé", "C\tCafe", "D\tcafe"]
            for text in forward ? expected : Array(expected.reversed()) {
                let item = try XCTUnwrap(delegate.rotor(rows, resultFor: p))
                p.currentItem = item
                ax.setAccessibilitySelectedTextRange(item.targetRange)
                XCTAssertEqual(v.selectedText, text)
                let action = try XCTUnwrap(ax.accessibilityCustomActions()?.first { $0.name == "Copy row" })
                XCTAssertEqual(action.handler?(), true)
                XCTAssertEqual(copied, text)
            }
            XCTAssertNil(delegate.rotor(rows, resultFor: p))
        }
        p.currentItem = nil
        p.filterString = "Row 2"
        XCTAssertTrue(delegate.rotor(rows, resultFor: p)?.customLabel?.hasPrefix("Row 2 of 3") == true)
    }

    @MainActor func testAXSemanticAnnotationsAndMediaActionsAcrossModes() throws {
        let v = reader()
        defer { v.closeDocument() }
        let doc = try parse(
            """
            # Notes

            [guide](note.md) ![mountain](missing.png) $a^2$

            ```swift
            let answer = 42
            ```

            ```mermaid
            flowchart LR
            A-->B
            ```
            """)
        var style = ReadingStyle()
        style.chinese = false
        v.show(doc, source: false, style: style, anchor: nil)
        var copied: String?
        var shown: Int?
        v.onCopy = { copied = $0 }
        v.onShowSource = { shown = $0 }
        let ax = v.page.documentElement
        let full = try XCTUnwrap(
            ax.accessibilityAttributedString(for: NSRange(location: 0, length: doc.body.length)))
        XCTAssertEqual(full.string, doc.body as String)
        let rotors = ax.accessibilityCustomRotors()
        let p = NSAccessibilityCustomRotor.SearchParameters()
        p.searchDirection = .next
        p.filterString = ""
        for (prefix, word) in [
            ("Heading 1", "Notes"), ("Link", "guide"), ("Image", "mountain"), ("Equation a^2", "ƒ"),
            ("Code block", "let answer"), ("Mermaid diagram", "Mermaid"),
        ] {
            let point = doc.body.range(of: word).location
            let descriptions =
                full.attribute(.accessibilityCustomText, at: point, effectiveRange: nil) as? [String]
            XCTAssertTrue(descriptions?.first?.hasPrefix(prefix) == true)
        }
        for (name, action, expected) in [
            ("Equations", "Copy TeX", "a^2"), ("Code blocks", "Copy code", "let answer = 42\n"),
            ("Diagrams", "Copy diagram source", "flowchart LR\nA-->B\n"),
        ] {
            let r = try XCTUnwrap(rotors.first { $0.label == name })
            let item = try XCTUnwrap(r.itemSearchDelegate?.rotor(r, resultFor: p))
            ax.setAccessibilitySelectedTextRange(item.targetRange)
            let actions = try XCTUnwrap(ax.accessibilityCustomActions())
            XCTAssertEqual(actions.first { $0.name == action }?.handler?(), true)
            XCTAssertEqual(copied, expected)
            if name == "Diagrams" {
                XCTAssertEqual(actions.first { $0.name == "View source" }?.handler?(), true)
                XCTAssertEqual(shown, doc.block(at: item.targetRange.location))
            }
        }
        v.show(doc, source: true, style: style, anchor: nil)
        XCTAssertTrue(ax.accessibilityCustomRotors().isEmpty)
        XCTAssertNil(ax.accessibilityCustomActions())
        XCTAssertEqual(
            ax.accessibilityString(for: NSRange(location: 0, length: v.model.text.length)), doc.source.text)
    }

}
