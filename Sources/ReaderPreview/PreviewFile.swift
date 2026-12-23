import AppKit
import ReaderCore

/// Preserve NSButton tracking, keyboard focus and accessibility. Use the
/// reader's tint and a generous hit target even in a compact preview.
private final class PreviewRetryButton: NSButton {
    private var labelAttributes: [NSAttributedString.Key: Any] {
        [.font: font ?? NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.labelColor]
    }

    override var intrinsicContentSize: NSSize {
        let width = (title as NSString).size(withAttributes: labelAttributes).width
        return NSSize(width: max(84, ceil(width) + 32), height: 30)
    }

    override func draw(_ dirtyRect: NSRect) {
        let box = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 7, yRadius: 7)
        let tint = PreviewInk.accent
        tint.withAlphaComponent(isHighlighted ? 0.25 : 0.1).setFill()
        box.fill()
        tint.withAlphaComponent(0.45).setStroke()
        box.stroke()
        let attributes = labelAttributes
        let label = title as NSString
        let size = label.size(withAttributes: attributes)
        label.draw(
            at: NSPoint(x: floor(bounds.midX - size.width / 2), y: floor(bounds.midY - size.height / 2)),
            withAttributes: attributes)
    }
}

/// Only read failures add an action, inside the notice itself.
@MainActor final class PreviewFile: NSObject {
    private let language: ReaderLanguage
    private(set) var retry: NSButton?
    private(set) var title = ""
    var onRetry: (() -> Void)?
    private(set) var count = 0
    private(set) var source = false

    init(language: ReaderLanguage) { self.language = language }

    func present(_ url: URL?, action: PreviewNotice.Action = .reader, count: Int = 0, source: Bool = false) {
        let needsRetry = action == .retry
        if needsRetry && retry == nil {
            let button = PreviewRetryButton(frame: .zero)
            button.isBordered = false
            button.title = language.text("重新读取", "Retry")
            button.target = self
            button.action = #selector(retryFile)
            button.focusRingType = .exterior
            button.font = .systemFont(ofSize: 13, weight: .medium)
            button.setAccessibilityHelp(language.text("重新读取当前文件", "Try reading the current file again"))
            retry = button
        }
        retry?.isHidden = !needsRetry
        retry?.isEnabled = needsRetry
        if !needsRetry { retry?.removeFromSuperview() }
        self.count = count
        self.source = source
        title = needsRetry ? "" : url?.lastPathComponent ?? ""
    }
    @objc private func retryFile() {
        if retry?.isEnabled == true { onRetry?() }
    }
}
