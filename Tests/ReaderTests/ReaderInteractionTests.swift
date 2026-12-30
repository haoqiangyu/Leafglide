import AppKit
import XCTest
@testable import ReaderCore
@testable import ReaderRendering
@testable import ReaderPreview

extension RenderingTests {
    @MainActor func testSelectionFollowsOnlyUnchangedLines() throws {
        let old = try parse("first\n\nhello world\n\nlast")
        let view = reader()
        defer { view.closeDocument() }
        for raw in [false, true] {
            view.show(old, source: raw, style: ReadingStyle(), anchor: nil)
            let range = try XCTUnwrap(view.coordinates).text.range(of: "world")
            view.base = NSMaxRange(range)
            view.focus = range.location
            let saved = try XCTUnwrap(view.savedSelection(preserve: false))
            let next = try parse("inserted\n\nfirst\n\nhello world\n\nlast")
            let changes = try XCTUnwrap(RevisionChanges.compare(old.source, next.source))
            let moved = try XCTUnwrap(saved.moved(from: old, to: next, changes: changes))
            view.show(next, source: raw, style: ReadingStyle(), anchor: nil)
            XCTAssertTrue(view.restoreSelection(moved, preserve: false))
            XCTAssertEqual(view.coordinates?.text.substring(with: view.selection), "world")
            XCTAssertGreaterThan(view.base, view.focus)
            let conflict = try parse("first\n\nhello Earth\n\nworld")
            let edits = try XCTUnwrap(RevisionChanges.compare(old.source, conflict.source))
            XCTAssertNil(saved.moved(from: old, to: conflict, changes: edits))
        }
    }

    @MainActor func testPreviewPixelScale() throws {
        let cg = try XCTUnwrap(CGContext(data: nil, width: 600, height: 300, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage())
        let original = ImagePreview(Bitmap(cg, width: 300))
        XCTAssertEqual(original.nativeScale(backing: 2), 1)
        XCTAssertEqual(original.nativeScale(backing: 1), 2)
        XCTAssertFalse(original.reduced)
        let large = ImagePreview(Bitmap(cg, width: 300, original: NSSize(width: 1200, height: 600)))
        XCTAssertTrue(large.reduced)
        XCTAssertEqual(large.nativeScale(backing: 2), 2)
    }

    @MainActor func testFinderMathAttachmentsAndSourceFallback() async throws {
        _ = NSApplication.shared
        let doc = try parse("inline $x$ end\n\n$$x^2$$\n\n$$\\unsupported{x}$$")
        let rendered = try await Task.detached {
            try LeafglidePreview.format(doc, .english, BlockOperation(), width: 500, media: PreviewMedia(dark: false))
        }.value
        XCTAssertEqual(rendered.thumbnails.count, 2)
        XCTAssertTrue(rendered.display.string.contains("\\unsupported"))
        XCTAssertFalse(rendered.display.string.contains("x^2"))
    }
}
