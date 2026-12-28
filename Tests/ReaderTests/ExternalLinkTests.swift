import AppKit
import ReaderCore
import XCTest

@testable import ReaderRendering

extension DocumentTests {
    func testSystemLinksAndCustomSchemes() throws {
        for value in ["mailto:user@example.org?subject=A%20B", "tel:+1234567", "sms:123?body=Hi",
                      "https://example.net/a?x=1#top", "HTTP://example.net"] {
            XCTAssertEqual(Paths.linkDestination(value, relativeTo: path), .system(try XCTUnwrap(URL(string: value))))
        }
        for value in ["smb://files/share", "ftp://host/file", "sftp://host/file", "vscode://file/tmp/demo:4:2",
                      "obsidian://open?vault=Notes", "custom+demo:action", "shortcuts://run-shortcut?name=Test"] {
            XCTAssertEqual(Paths.linkDestination(value, relativeTo: path), .confirm(try XCTUnwrap(URL(string: value))))
            XCTAssertNil(Paths.resolve(value, relativeTo: path))
        }
        let mixed = Paths.linkDestination("vscode://file/文档%20A.swift", relativeTo: path)
        guard case .confirm(let file) = mixed else { return XCTFail() }
        XCTAssertEqual(file.path, "/文档 A.swift")
        let raw = "mailto:user@example.org tel:+1234567 sms:123 smb://files/share vscode://file/tmp/a.swift"
        let doc = try parse(raw)
        let links = doc.blocks.flatMap(\.spans).compactMap { span -> String? in
            if case .link(let link) = span.style { return link }
            return nil
        }
        XCTAssertEqual(links, raw.split(separator: " ").map(String.init))
    }

    func testUnsafeLinksNeverFallThroughToSystemOrFinder() {
        for value in ["JaVaScRiPt:alert(1)", "data:text/html,hello", "vbscript:foo", "command:run", "blob:abc"] {
            XCTAssertEqual(Paths.linkDestination(value, relativeTo: path), .blocked)
        }
        for value in ["", "https:///missing", "http:relative", "smb:///x", " https://host", "javascript:\nfoo",
                      "sms:", "mailto:a%0D%0ABcc:x", "app://host/%00", "https://a@b", "https://a:b@c",
                      "app://host/\u{202E}file", "https://host/%E2%80%AE", "app://x/%xx",
                      "demo://host/" + String(repeating: "A", count: 17000)] {
            XCTAssertEqual(Paths.linkDestination(value, relativeTo: path), .invalid, String(value.prefix(40)))
        }
        XCTAssertEqual(Paths.linkDestination("file://server/share", relativeTo: path), .remoteFile)
        XCTAssertEqual(Paths.linkPreview("ab\ncd\u{202E}ef"), "ab�cd�ef")
        XCTAssertEqual(Paths.linkPreview("🌿🌿🌿", limit: 2), "🌿🌿…")
    }

    func testLinkApprovalIsSpecificToAppSchemeAndRevision() throws {
        let id = UUID()
        func approval(_ scheme: String, _ app: String, _ revision: UUID) throws -> LinkApproval? {
            LinkApproval(revision: revision, url: try XCTUnwrap(URL(string: scheme + "://host/a")),
                         application: URL(fileURLWithPath: "/Applications/" + app))
        }
        let grant = try XCTUnwrap(approval("code", "One.app", id))
        XCTAssertEqual(grant, try approval("CODE", "One.app", id))
        XCTAssertNotEqual(grant, try approval("other", "One.app", id))
        XCTAssertNotEqual(grant, try approval("code", "Two.app", id))
        XCTAssertNotEqual(grant, try approval("code", "One.app", UUID()))
        for scheme in ["smb", "ftp", "sftp", "ssh", "shortcuts"] {
            XCTAssertNil(try approval(scheme, "One.app", id))
        }
    }
}

extension RenderingTests {
    @MainActor func testExternalLinkPrompt() throws {
        _ = NSApplication.shared
        let url = try XCTUnwrap(URL(string: "vscode://file/" + String(repeating: "a", count: 400) + ".swift"))
        let alert = LinkPrompt.make(url: url, appName: "Code", canRemember: true, language: .english)
        alert.layout()
        XCTAssertEqual(alert.messageText, "Open this link in Code?")
        XCTAssertEqual(alert.buttons.map(\.title), ["Open", "Copy Link Address", "Cancel"])
        XCTAssertNil(alert.window.defaultButtonCell)
        XCTAssertEqual(alert.buttons.first?.keyEquivalent, "")
        XCTAssertEqual(alert.buttons.last?.keyEquivalent, "\u{1b}")
        XCTAssertEqual(alert.suppressionButton?.state, .off)
        let address = try XCTUnwrap((alert.accessoryView as? NSScrollView)?.documentView as? NSTextView)
        XCTAssertEqual(address.string, url.absoluteString)
        XCTAssertFalse(address.isEditable)
        XCTAssertFalse(address.isAutomaticLinkDetectionEnabled)
        let server = LinkPrompt.make(url: url, appName: "Finder", canRemember: false, language: .chinese)
        XCTAssertFalse(server.showsSuppressionButton)
    }

    @MainActor func testLinkMenuSafetyAndHover() throws {
        let view = reader()
        defer { view.closeDocument() }
        let doc = try parse("[包](file:///tmp/a.ipa) [文](next.md) [危险](javascript:run) [网站](https://example.net)")
        view.show(doc, source: false, style: ReadingStyle(), anchor: nil)
        var revealed = [String]()
        view.onRevealLink = { url, _ in revealed.append(url.path) }
        view.onLink = { _ in XCTFail("Unexpected activation") }
        let run = try XCTUnwrap(view.tiles[0]?.texts.first)
        func menu(_ label: String) throws -> NSMenu {
            let rect = run.rect(at: doc.body.range(of: label).location)
            return try XCTUnwrap(run.contextMenu(at: NSPoint(x: rect.midX, y: rect.midY)))
        }
        for label in ["包", "文"] {
            let m = try menu(label)
            m.performActionForItem(at: try XCTUnwrap(m.items.firstIndex { $0.title == "在访达中显示" }))
        }
        XCTAssertEqual(revealed, ["/tmp/a.ipa", "/tmp/next.md"])
        let blocked = try menu("危险")
        XCTAssertNil(blocked.item(withTitle: "打开链接"))
        XCTAssertNotNil(blocked.item(withTitle: "复制链接地址"))
        let hint = try XCTUnwrap(run.hints.last)
        let tip = run.view(run, stringForToolTip: hint.tag, point: NSPoint(x: hint.rect.midX, y: hint.rect.midY),
                           userData: nil)
        XCTAssertEqual(tip, "网站\n→ https://example.net")
    }
}
