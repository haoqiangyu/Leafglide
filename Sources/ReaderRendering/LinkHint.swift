import AppKit

/// The reader owns one hover, from pointer entry until dismissal. A quick
/// pass over a link never builds the label or lays out an overlay.
@MainActor final class LinkHover: NSObject {
    weak var run: RunView?
    let target: NSRange
    var anchor: NSRect
    private(set) var hint: LinkHint?

    init(run: RunView, anchor: NSRect, target: NSRange, text: @escaping (RunView) -> String) {
        self.run = run
        self.anchor = anchor
        self.target = target
        super.init()
        if let window = run.window {
            NotificationCenter.default.addObserver(self, selector: #selector(dismiss),
                name: NSWindow.didResignKeyNotification, object: window)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(500)) { [weak self] in
            guard let self, let run = self.run, let reader = run.reader, reader.linkHover === self else { return }
            guard run.window != nil, !reader.interacting, !reader.model.source,
                run.visibleRect.intersects(self.anchor),
                let hint = LinkHint(text: text(run), run: run, anchor: self.anchor, reader: reader)
            else { self.dismiss(); return }
            self.hint = hint
            reader.scrollView.addSubview(hint, positioned: .above, relativeTo: nil)
        }
    }

    @objc func dismiss() {
        if let reader = run?.reader, reader.linkHover === self { reader.linkHover = nil }
        hint?.removeFromSuperview()
        hint = nil
    }
}

/// A single noninteractive overlay above the scroll view's clip view, so
/// the hint can extend beyond a line fragment or a narrow table cell.
final class LinkHint: Flipped {
    let anchor: NSRect
    let text: String

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    init?(text: String, run: RunView, anchor: NSRect, reader: ReadingView) {
        let scroll = reader.scrollView
        let area = scroll.convert(scroll.contentView.bounds, from: scroll.contentView).insetBy(dx: 8, dy: 6)
        guard area.width > 48, area.height > 36 else { return nil }
        self.anchor = anchor
        self.text = text
        let style = reader.style
        let label = NSMutableAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: 12), .foregroundColor: style.ink
        ])
        let first = (text as NSString).range(of: "\n")
        if first.location != NSNotFound {
            label.addAttributes([.font: NSFont.systemFont(ofSize: 12, weight: .semibold),
                                 .foregroundColor: style.green], range: NSRange(location: 0, length: first.location))
        }
        let field = NSTextField(labelWithAttributedString: label)
        field.usesSingleLineMode = false
        field.maximumNumberOfLines = 5
        field.lineBreakMode = .byCharWrapping
        field.cell?.truncatesLastVisibleLine = true
        let width = min(460, area.width - 22)
        guard let size = field.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: width, height: 96))
        else { return nil }
        field.frame = NSRect(x: 11, y: 7, width: min(width, ceil(size.width) + 2), height: min(96, ceil(size.height)))
        let line = scroll.convert(anchor, from: run)
        var frame = NSRect(x: line.minX, y: 0, width: field.frame.width + 22, height: field.frame.height + 14)
        // Keep stacked lists readable when there is space to the right.
        let leading = line.maxX + 8 + frame.width <= area.maxX ? line.maxX + 8 : line.minX
        frame.origin.x = min(max(area.minX, leading), area.maxX - frame.width)
        let above = line.minY - frame.height - 5
        let below = line.maxY + 5
        if scroll.isFlipped {
            frame.origin.y = below + frame.height <= area.maxY ? below : above
        } else {
            frame.origin.y = above >= area.minY ? above : below
        }
        guard area.contains(frame) else { return nil }
        super.init(frame: frame)
        setAccessibilityElement(false)
        field.setAccessibilityElement(false)
        wantsLayer = true
        layer?.backgroundColor = (style.dark ? NSColor(white: 0.17, alpha: 1) : style.paper).cgColor
        layer?.cornerRadius = 8
        layer?.borderWidth = 1
        layer?.borderColor = style.ink.withAlphaComponent(0.18).cgColor
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.16)
        shadow.shadowBlurRadius = 6
        shadow.shadowOffset = NSSize(width: 0, height: -2)
        self.shadow = shadow
        addSubview(field)
    }

    required init?(coder: NSCoder) { fatalError() }
}
