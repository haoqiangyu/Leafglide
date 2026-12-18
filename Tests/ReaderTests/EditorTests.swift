import AppKit
import ReaderCore
import XCTest

@testable import ReaderRendering

final class EditorTests: XCTestCase {
    private func fixture(_ body: (URL, (String) throws -> Void) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let app = root.appendingPathComponent("编辑 100%.app", isDirectory: true)
        let binaries = app.appendingPathComponent("Contents/MacOS")
        try FileManager.default.createDirectory(at: binaries, withIntermediateDirectories: true)
        let file = binaries.appendingPathComponent("Binary")
        // A non-runnable test stub. These tests inspect metadata only.
        try Data().write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
        try body(app) { id in
            let info = ["CFBundlePackageType": "APPL", "CFBundleIdentifier": id, "CFBundleExecutable": "Binary"]
            let data = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            try data.write(to: app.appendingPathComponent("Contents/Info.plist"), options: .atomic)
        }
    }

    func testEditorRejectsBothLeafglideBundlesAndAliases() throws {
        try fixture { app, update in
            let alias = app.deletingLastPathComponent().appendingPathComponent("Link.app")
            try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: app)
            for id in ["app.leafglide.reader", "APP.LEAFGLIDE.BENCH"] {
                try update(id)
                for url in [app, alias] {
                    XCTAssertThrowsError(try ExternalEditor(choosing: url)) { error in
                        XCTAssertEqual(error as? ExternalEditor.Issue, .reader)
                    }
                }
            }
        }
    }

    func testEditorIdentityPersistsAndReplacementIsNotLaunched() throws {
        try fixture { app, update in
            try update("com.example.Original")
            let original = try ExternalEditor(choosing: app)
            XCTAssertEqual(original.name, "编辑 100%")
            let bytes = try JSONEncoder().encode(original)
            var restored = try JSONDecoder().decode(ExternalEditor.self, from: bytes)
            XCTAssertEqual(try restored.resolve().url.standardizedFileURL.path, app.standardizedFileURL.path)
            try update("com.example.Replacement")
            XCTAssertThrowsError(try restored.resolve())
            try update("com.example.Original")
            try FileManager.default.removeItem(at: app.appendingPathComponent("Contents/MacOS/Binary"))
            XCTAssertThrowsError(try restored.resolve())
            XCTAssertThrowsError(try ExternalEditor(choosing: URL(string: "https://example.com/foo.app")!))
        }
    }
}
extension RenderingTests {
    @MainActor func testReaderMenuFollowsSelectionAndClose() throws {
        let view = reader()
        let copy = NSMenuItem(title: "Copy", action: NSSelectorFromString("copy:"), keyEquivalent: "c")
        let all = NSMenuItem(title: "Select", action: NSSelectorFromString("selectAll:"), keyEquivalent: "a")
        let doc = try parse("一 👩🏽‍💻 **二**")
        for raw in [false, true] {
            view.show(doc, source: raw, style: ReadingStyle(), anchor: nil)
            XCTAssertFalse(view.page.validateMenuItem(copy))
            XCTAssertTrue(view.page.validateMenuItem(all))
            view.selectAll(true)
            XCTAssertTrue(view.page.validateMenuItem(copy))
            view.focus = view.base
            view.changedSelection()
            XCTAssertFalse(view.page.validateMenuItem(copy))
            view.closeDocument()
            XCTAssertFalse(view.page.validateMenuItem(all))
            XCTAssertFalse(view.page.validateMenuItem(copy))
        }
    }
}
