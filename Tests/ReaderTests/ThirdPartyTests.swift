import AppKit
import CryptoKit
import XCTest

@testable import ReaderRendering

final class ThirdPartyTests: XCTestCase {
    private var inventory: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Resources/ThirdParty.json")
    }

    func testNoticeBodiesRetainEachOriginal() throws {
        let catalog = try JSONDecoder().decode(NoticeCatalog.self, from: Data(contentsOf: inventory))
        XCTAssertEqual(catalog.entries.count, 80)
        XCTAssertEqual(catalog.entries.filter { $0.group == "javascript" }.count, 74)
        for entry in catalog.entries {
            let text = try XCTUnwrap(catalog.body(entry))
            for digest in entry.files.values {
                let raw = try XCTUnwrap(catalog.texts[digest])
                XCTAssertTrue(text.contains(raw))
                XCTAssertEqual(SHA256.hash(data: Data(raw.utf8)).map { String(format: "%02x", $0) }.joined(), digest)
            }
        }
        XCTAssertEqual(catalog.entries.filter { $0.name == "js-yaml" }.first?.version, "4.1.1")
        XCTAssertEqual(catalog.entries.filter { $0.name == "d3-shape" }.map(\.version).sorted(), ["1.3.7", "3.2.0"])
    }

    @MainActor func testNoticeFilteringAndEmptyStates() throws {
        _ = NSApplication.shared
        let panel = ThirdPartyView(chinese: false, url: inventory)
        XCTAssertEqual(panel.list.numberOfRows, 80)
        XCTAssertFalse(panel.text.isEditable)
        XCTAssertTrue(panel.text.isSelectable)
        panel.filter.stringValue = "D3-SHAPE"
        panel.update()
        XCTAssertEqual(panel.list.numberOfRows, 2)
        XCTAssertEqual(panel.list.selectedRow, 0)
        panel.matchCase.performClick(nil)
        XCTAssertEqual(panel.list.numberOfRows, 0)
        panel.matchCase.performClick(nil)
        XCTAssertEqual(panel.list.numberOfRows, 2)
        panel.step(-1)
        XCTAssertEqual(panel.list.selectedRow, 1)
        panel.step(1)
        XCTAssertEqual(panel.list.selectedRow, 0)
        panel.filter.stringValue = "  shape   1.3.7 "
        panel.update()
        XCTAssertFalse(panel.canStep)
        XCTAssertEqual(panel.list.numberOfRows, 1)
        XCTAssertTrue(panel.text.string.contains("Copyright"))
        panel.filter.stringValue = "absent-component"
        panel.update()
        XCTAssertEqual(panel.list.numberOfRows, 0)
        XCTAssertEqual(panel.list.selectedRow, -1)
        XCTAssertTrue(panel.text.string.contains("Try another"))
        panel.filter.stringValue = ""
        panel.update()
        XCTAssertEqual(panel.list.numberOfRows, 80)
        let missing = ThirdPartyView(chinese: true, url: nil)
        XCTAssertFalse(missing.filter.isEnabled)
        XCTAssertTrue(missing.text.string.contains("安装完整"))
    }

    @MainActor func testNoticeWindowOffscreen() throws {
        _ = NSApplication.shared
        for dark in [false, true] {
            let panel = ThirdPartyView(chinese: !dark, url: inventory)
            let size = dark ? NSSize(width: 640, height: 360) : NSSize(width: 824, height: 536)
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless,
                                  backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            window.contentView = panel
            defer { window.close() }
            if dark {
                panel.filter.stringValue = "vscode"
                panel.update()
            }
            panel.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            XCTAssertFalse(window.isVisible)
            XCTAssertTrue(panel.list.rows(in: panel.list.visibleRect).length > 2)
            XCTAssertTrue(panel.bounds.contains(panel.filter.frame))
            XCTAssertGreaterThan(panel.text.visibleRect.width, 310)
            XCTAssertFalse(try XCTUnwrap(panel.text.enclosingScrollView).hasHorizontalScroller)
            XCTAssertTrue(panel.text.textContainer?.widthTracksTextView == true)
            XCTAssertGreaterThanOrEqual(panel.text.textContainerInset.width, 16)
            XCTAssertFalse(panel.text.string.isEmpty)
            for i in 0..<min(panel.list.numberOfRows, 5) {
                let cell = try XCTUnwrap(panel.list.view(atColumn: 0, row: i, makeIfNecessary: true))
                cell.layoutSubtreeIfNeeded()
                let labels = cell.subviews.compactMap { $0 as? NSTextField }
                XCTAssertEqual(labels.count, 2)
                XCTAssertTrue(labels.allSatisfy { cell.bounds.contains($0.frame) && $0.maximumNumberOfLines == 1 })
                XCTAssertFalse(labels[0].frame.intersects(labels[1].frame))
            }
            if let folder = ProcessInfo.processInfo.environment["LEAF_NOTICE_SHOTS"] {
                let r = panel.bounds
                let bitmap = try XCTUnwrap(panel.bitmapImageRepForCachingDisplay(in: r))
                panel.cacheDisplay(in: r, to: bitmap)
                let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                try png.write(to: URL(fileURLWithPath: folder).appendingPathComponent(dark ? "dark.png" : "light.png"))
            }
        }
    }
}
