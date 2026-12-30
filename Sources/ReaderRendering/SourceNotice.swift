import AppKit

// Keep status, path and source independently selectable so copying one
// never includes the warning icon, action titles or the other fields.
enum NoticeText {
    static func make(_ text: String, font: NSFont, color: NSColor, width: CGFloat,
                     minimum: CGFloat = 18, inset: CGFloat = 0) -> NSTextView {
        let label = NSTextView(usingTextLayoutManager: true)
        label.isRichText = false
        label.isEditable = false
        label.isSelectable = true
        label.enabledTextCheckingTypes = 0
        label.drawsBackground = false
        label.textContainerInset = NSSize(width: 0, height: inset)
        label.textContainer?.lineFragmentPadding = 0
        label.isVerticallyResizable = false
        label.setFrameSize(NSSize(width: width, height: minimum))
        label.textContainer?.size = NSSize(width: width, height: .greatestFiniteMagnitude)
        label.font = font
        label.textColor = color
        label.string = text
        if let manager = label.textLayoutManager {
            manager.ensureLayout(for: manager.documentRange)
            let height = ceil(manager.usageBoundsForTextContainer.height) + 2 * inset
            label.setFrameSize(NSSize(width: width, height: max(minimum, height)))
        }
        return label
    }
}

/// A selectable source preview stays available while the user retries a diagram.
/// It shares the reader's colors and actions, including when the text is clipped.
final class SourceNotice: Flipped {
    private let rail = MarkerRail()
    let status: NSTextView
    let preview: NSTextView
    var title: String { status.string }

    init(_ title: String, preview: NSTextView, style: ReadingStyle, actions: [ReadingAction],
         starts: [Int] = []) {
        self.preview = preview
        let font = NSFont.systemFont(ofSize: 13, weight: .medium)
        let gutter: CGFloat = starts.isEmpty ? 0 : 22
        let width = preview.frame.width + gutter
        let controls = actions.reduce(CGFloat.zero) { $0 + $1.frame.width } + CGFloat(max(0, actions.count - 1)) * 12
        let inline = !actions.isEmpty && 22 + title.size(withAttributes: [.font: font]).width + 16 + controls <= width
        let available = max(1, width - 22 - (inline ? controls + 16 : 0))
        status = NoticeText.make(title, font: font, color: style.ink, width: available)
        super.init(frame: .zero)
        setAccessibilityElement(false)
        // Avoid allocating an additional full-size drawing surface for every
        // excerpt. Only the narrow column of glyphs needs custom painting.
        wantsLayer = true
        layer?.backgroundColor = style.tint.cgColor
        layer?.cornerRadius = 8
        rail.notice = self
        rail.warning = style.warningInk
        rail.setAccessibilityElement(false)
        addSubview(rail)
        status.setFrameOrigin(NSPoint(x: 34, y: 11))
        addSubview(status)
        var y = status.frame.maxY + 4
        if !actions.isEmpty {
            var left = inline ? width + 12 - controls : 12
            var top: CGFloat = inline ? 7 : y
            for button in actions {
                let w = min(width, button.frame.width)
                if left > 12 && left + w > width + 12 {
                    left = 12
                    top += 28
                }
                button.color = style.green
                button.frame = NSRect(x: left, y: top, width: w, height: 24)
                addSubview(button)
                left += w + 12
            }
            y = max(y, top + 26)
        }
        preview.setFrameOrigin(NSPoint(x: 12 + gutter, y: y))
        number(starts)
        addSubview(preview)
        setFrameSize(NSSize(width: width + 24, height: preview.frame.maxY + 9))
        rail.frame = NSRect(x: 12, y: 0, width: 18, height: markers.isEmpty ? 32 : frame.height)
    }

    required init?(coder: NSCoder) { fatalError() }

    private var toggle: ReadingAction?
    private(set) var expanded = false

    func configureExpansion(limit: CGFloat, expanded: Bool, style: ReadingStyle,
                            resized: @escaping (Bool) -> Void) {
        guard preview.frame.height > limit else { return }
        // Preserve native text selection. Scrolling anywhere in the excerpt
        // still moves the page, with no nested scroll wheel or scroller.
        let clip = NSClipView(frame: preview.frame)
        clip.drawsBackground = false
        clip.clipsToBounds = true
        preview.removeFromSuperview()
        preview.setFrameOrigin(.zero)
        clip.documentView = preview
        addSubview(clip)
        let more = style.label("展开预览", "Expand preview")
        let less = style.label("收起预览", "Collapse preview")
        func update(_ box: SourceNotice, _ open: Bool) {
            box.expanded = open

            clip.setFrameSize(NSSize(width: clip.frame.width, height: open ? box.preview.frame.height : limit))
            clip.scroll(to: .zero)
            box.toggle?.updateTitle(open ? less : more)
            box.toggle?.setAccessibilityExpanded(open)
            box.toggle?.setFrameOrigin(NSPoint(x: 12, y: clip.frame.maxY + 3))
            box.setFrameSize(NSSize(width: box.frame.width, height: clip.frame.maxY + 34))
            if !box.markers.isEmpty {
                box.rail.setFrameSize(NSSize(width: 18, height: clip.frame.maxY))
                box.rail.needsDisplay = true
            }
        }
        let button = ReadingAction(more) { [weak self] in
            guard let self else { return }
            update(self, !self.expanded)
            resized(self.expanded)
        }
        button.color = style.green
        toggle = button
        addSubview(button)
        update(self, expanded)
    }

    func retrying(_ style: ReadingStyle) {
        for case let action as ReadingAction in subviews where action !== toggle { action.isEnabled = false }
        status.string = style.label("正在重试…", "Retrying…")
        NSAccessibility.post(element: status, notification: .valueChanged)
    }

    private final class MarkerRail: Flipped {
        weak var notice: SourceNotice?
        var warning: NSColor = .secondaryLabelColor
        override func draw(_ dirtyRect: NSRect) {
            "⚠".draw(at: NSPoint(x: 0, y: 10), withAttributes: [
                .font: NSFont.systemFont(ofSize: 16), .foregroundColor: warning,
            ])
            guard let notice, !notice.markers.isEmpty else { return }
            let top = notice.preview.convert(notice.preview.textContainerOrigin, to: self).y
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 14), .foregroundColor: warning,
            ]
            for (symbol, y) in notice.markers where top + y < bounds.maxY {
                let origin = floor(top + y - symbol.size(withAttributes: attributes).height / 2)
                symbol.draw(at: NSPoint(x: 0, y: origin), withAttributes: attributes)
            }
        }
    }
    // Keep gutter numbers outside selectable TeX, including on wrapped lines.
    private(set) var markers: [(String, CGFloat)] = []

    static func marker(_ index: Int) -> String {
        (0..<20).contains(index) ? String(UnicodeScalar(0x2460 + index)!) : "⚠"
    }

    private func number(_ starts: [Int]) {
        guard !starts.isEmpty, let layout = preview.textLayoutManager else { return }
        for (index, offset) in starts.enumerated() {
            guard let location = layout.location(layout.documentRange.location, offsetBy: offset) else { continue }
            layout.enumerateTextSegments(in: NSTextRange(location: location), type: .standard, options: []) {
                _, frame, _, _ in
                self.markers.append((Self.marker(index), frame.midY))
                return false
            }
        }
    }
}

extension ReadingStyle {
    var warningInk: NSColor {
        dark ? .systemOrange : NSColor(srgbRed: 0.66, green: 0.32, blue: 0.04, alpha: 1)
    }
}
