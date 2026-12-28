import AppKit
import ReaderCore

/// The app name comes from Launch Services. Document text is never used
/// as a button, title or instruction in the confirmation sheet.
public enum LinkPrompt {
    @preconcurrency @MainActor public static func make(
        url: URL, appName: String, canRemember: Bool, language: ReaderLanguage
    ) -> NSAlert {
        let alert = NSAlert()
        let name = Paths.linkPreview(appName, limit: 72)
        alert.messageText = language.text("要用「\(name)」打开此链接吗？", "Open this link in \(name)?")
        let address = url.absoluteString
        // Keep the entire destination inspectable without growing the sheet
        // to the size of a long query. The field does not activate links.
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 320, height: 76))
        scroll.borderType = .bezelBorder
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        let field = NSTextView(frame: NSRect(origin: .zero, size: scroll.contentSize))
        field.isEditable = false
        field.isRichText = false
        field.isAutomaticLinkDetectionEnabled = false
        field.isVerticallyResizable = true
        field.autoresizingMask = .width
        field.textContainer?.widthTracksTextView = true
        field.textContainerInset = NSSize(width: 4, height: 6)
        field.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        field.string = address
        field.setAccessibilityLabel(language.text("链接", "Link"))
        scroll.documentView = field
        alert.accessoryView = scroll
        let open = alert.addButton(withTitle: language.text("打开", "Open"))
        open.keyEquivalent = ""
        alert.addButton(withTitle: language.text("复制链接地址", "Copy Link Address"))
        let cancel = alert.addButton(withTitle: language.text("取消", "Cancel"))
        cancel.keyEquivalent = "\u{1b}"
        alert.window.defaultButtonCell = nil
        if canRemember, let scheme = url.scheme {
            alert.showsSuppressionButton = true
            alert.suppressionButton?.title = language.text(
                "文档更改前，在此标签页允许 \(scheme): 链接", "Allow \(scheme): links in this tab until the document changes")
        }
        return alert
    }
}
