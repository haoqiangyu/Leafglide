import AppKit
import ReaderCore

/// Mounted only for a completed selection gesture. All coordinates are in
/// the fixed, flipped rail, so the toolbar never participates in text layout.
final class SelectionToolbar: NSView {
    enum Action: Int { case note, copy, bookmark }
    private var monitor: Any?
    var invoke: ((Action, NSRect) -> Void)?
    private static let size = NSSize(width: 108, height: 38)

    // Drag selection is final at mouse-up. Double clicks may still turn
    // into a paragraph selection or a keyboard shortcut.
    func deferForMultiClick() {
        isHidden = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.075) { [weak self] in
            guard let self, self.window != nil else { return }
            self.isHidden = false
        }
    }

    static func placement(in bounds: NSRect, first: NSRect?, last: NSRect?, release: NSPoint,
                          isClear: (NSRect) -> Bool = { _ in false }) -> NSRect? {
        let area = bounds.insetBy(dx: 6, dy: 6)
        guard area.width >= size.width, area.height >= size.height else { return nil }
        let first = first.flatMap { $0.intersects(bounds) ? $0 : nil }
        let last = last.flatMap { $0.intersects(bounds) ? $0 : nil }
        guard let edge = first ?? last else { return nil }
        let span = (first ?? edge).union(last ?? edge)
        let sameLine = first != nil && last != nil && span.height <= max(first?.height ?? 0, last?.height ?? 0) * 1.25
        let preferAbove = last == nil || (!sameLine && first != nil &&
            abs(release.y - edge.midY) < abs(release.y - (last?.midY ?? edge.midY)))
        let near = preferAbove ? edge : (last ?? edge)
        let center: CGFloat
        if sameLine {
            center = span.width <= 1.5 * size.width ? span.midX : min(span.maxX, max(span.minX, release.x))
        } else { center = near.midX }

        func candidate(x: CGFloat, y: CGFloat) -> NSRect? {
            let rect = NSRect(x: x.rounded(), y: y.rounded(), width: size.width, height: size.height)
            guard area.contains(rect), !rect.insetBy(dx: -5, dy: -5).contains(release) else { return nil }
            return rect
        }
        // Preserve the horizontal anchor when flipping at a window edge.
        // Use both glyph heights for mixed fonts on the same line.
        let x = min(area.maxX - size.width, max(area.minX, center - size.width / 2))
        let above = first == nil ? nil : candidate(x: x, y: span.minY - size.height - 8)
        let below = last == nil ? nil : candidate(x: x, y: span.maxY + 8)
        if let preferred = preferAbove ? above : below { return preferred }
        let opposite = preferAbove ? below : above
        if let opposite, abs(opposite.midY - near.midY) < 120 { return opposite }

        // A long drag may end against the viewport edge. Only try beside
        // that endpoint if the visible selection leaves a clear space.
        // Keep the inner edge clear of the adjacent selected line. Centering
        // a 38 pt bar on a short glyph often covers the next line of text.
        let middle = near.midY - size.height / 2
        let side = preferAbove ? min(middle, near.maxY - size.height - 4) : max(middle, near.minY + 4)
        let y = min(area.maxY - size.height, max(area.minY, side))
        for left in [near.maxX + 12, near.minX - size.width - 12] {
            if let rect = candidate(x: left, y: y), isClear(rect.insetBy(dx: -4, dy: -4)) { return rect }
        }
        return opposite
    }

    func configure(language: ReaderLanguage, tint: NSColor, canAnnotate: Bool, canBookmark: Bool, bookmarked: Bool) {
        wantsLayer = true
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.18)
        shadow.shadowBlurRadius = 8
        shadow.shadowOffset = NSSize(width: 0, height: -2)
        self.shadow = shadow
        func add(_ action: Action, _ symbol: String, _ label: String, _ shortcut: String,
                 enabled: Bool = true, accent: Bool = false) {
            let slot = language.rightToLeft ? 2 - action.rawValue : action.rawValue
            let button = ToolButton(frame: NSRect(x: 4 + CGFloat(slot) * 34, y: 4, width: 32, height: 30))
            button.tag = action.rawValue
            button.isBordered = false
            button.imagePosition = .imageOnly
            button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 15, weight: .medium))
            button.contentTintColor = accent ? tint : .labelColor
            button.refusesFirstResponder = true
            button.target = self
            button.action = #selector(press(_:))
            button.isEnabled = enabled
            button.setAccessibilityLabel(label)
            button.toolTip = enabled ? "\(label)  \(shortcut)" :
                language.text("请选择不含图片的文字（最多 4096 字符）", "Select text without images (up to 4096 characters)")
            addSubview(button)
        }
        add(.note, "plus.bubble", language.text("添加批注", "Add note"), "⇧⌘N", enabled: canAnnotate, accent: true)
        add(.copy, "doc.on.doc", language.text("复制", "Copy"), "⌘C")
        add(.bookmark, bookmarked ? "bookmark.fill" : "bookmark",
            bookmarked ? language.text("移除书签", "Remove bookmark") : language.text("添加书签", "Add bookmark"),
            "⌘D", enabled: canBookmark, accent: bookmarked)
    }

    private final class ToolButton: NSButton {
        private var hovered = false { didSet { needsDisplay = true } }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if trackingAreas.contains(where: { $0.owner === self }) { return }
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeInKeyWindow, .mouseEnteredAndExited, .inVisibleRect],
                                          owner: self, userInfo: nil))
        }

        override func mouseEntered(with event: NSEvent) { hovered = true }
        override func mouseExited(with event: NSEvent) { hovered = false }
        override func draw(_ dirtyRect: NSRect) {
            if isEnabled && (hovered || isHighlighted) {
                NSColor.labelColor.withAlphaComponent(isHighlighted ? 0.14 : 0.07).setFill()
                NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill()
            }
            super.draw(dirtyRect)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 9, yRadius: 9)
        NSColor.windowBackgroundColor.setFill()
        path.fill()
        NSColor.separatorColor.setStroke()
        path.stroke()
    }

    @objc private func press(_ sender: NSButton) {
        guard let action = Action(rawValue: sender.tag) else { return }
        invoke?(action, sender.frame.offsetBy(dx: frame.minX, dy: frame.minY))
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
        let center = NotificationCenter.default
        for name in [NSWindow.didResignKeyNotification, NSWindow.didResizeNotification, NSWindow.willCloseNotification] {
            center.removeObserver(self, name: name, object: window)
            if let newWindow { center.addObserver(self, selector: #selector(dismiss(_:)), name: name, object: newWindow) }
        }
        super.viewWillMove(toWindow: newWindow)
        guard newWindow != nil else { return }
        // Preserve the original responder and let an outside click, scroll
        // or shortcut continue to the reader with its selection unchanged.
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel, .keyDown]) { [weak self] event in
            guard let self else { return event }
            if self.isHidden || event.window !== self.window || event.type != .leftMouseDown ||
                !self.bounds.contains(self.convert(event.locationInWindow, from: nil)) {
                self.dismiss(nil)
            }
            return event
        }
    }

    @objc private func dismiss(_ notification: Notification?) {
        (superview as? MarkRail)?.dismissSelectionToolbar()
    }
}

extension MarkRail {
    package func dismissSelectionToolbar() {
        guard let selectionToolbar else { return }
        selectionToolbar.removeFromSuperview()
        self.selectionToolbar = nil
        selectionButton?.isHidden = false
    }

    package func showSelectionToolbar(first: NSRect?, last: NSRect?, release: NSPoint, note: MarkHit?,
                                      book: MarkHit?, marks: MarkInkIndex?, multiClick: Bool,
                                      isClear: (NSRect) -> Bool, copy: @escaping () -> Void) {
        dismissSelectionToolbar()
        guard selectionToolbarEnabled, handle != nil, window != nil,
              let frame = SelectionToolbar.placement(in: bounds, first: first, last: last, release: release, isClear: isClear)
        else { return }
        let bar = SelectionToolbar(frame: frame)
        let bookmarked = book.map { marks?.containsBookmark($0) == true } ?? false
        bar.configure(language: language, tint: tint, canAnnotate: note != nil,
                      canBookmark: book?.bookmarkExcerpt != nil, bookmarked: bookmarked)
        bar.invoke = { [weak self, weak bar] action, rect in
            guard let self, let bar, self.selectionToolbar === bar else { return }
            self.dismissSelectionToolbar()
            switch action {
            case .note: if let note { self.handle?(.annotate(note), self, rect) }
            case .copy: copy()
            case .bookmark: if let book { self.handle?(.bookmark(book), self, rect) }
            }
        }
        if multiClick { bar.deferForMultiClick() }
        addSubview(bar, positioned: .above, relativeTo: nil)
        selectionToolbar = bar
        selectionButton?.isHidden = true
    }
}

extension ReadingView {
    package func setSelectionToolbarEnabled(_ enabled: Bool) {
        markRail?.selectionToolbarEnabled = enabled
    }

    func showSelectionToolbar(at point: NSPoint, multiClick: Bool) {
        guard selection.length > 0, let rail = markRail, rail.selectionToolbarEnabled,
              window?.firstResponder === page, !model.pieces.isEmpty else { return }
        let note = noteHit
        let range = note?.range ?? selection
        func box(_ i: Int) -> NSRect? {
            guard let run = tiles[model.index(i)]?.texts.first(where: { !$0.isHidden && NSLocationInRange(i, $0.range) })
            else { return nil }
            let rect = run.rect(at: i).intersection(run.visibleRect)
            return rect.isEmpty ? nil : run.convert(rect, to: rail)
        }
        func isClear(_ candidate: NSRect) -> Bool {
            for tile in tiles.values {
                for run in tile.texts where !run.isHidden {
                    let part = NSIntersectionRange(run.range, selection)
                    guard part.length > 0 else { continue }
                    let local = run.convert(candidate, from: rail).intersection(run.visibleRect)
                    guard !local.isEmpty else { continue }
                    var occupied = false
                    run.segments(part) { if local.intersects($0) { occupied = true } }
                    if occupied { return false }
                }
            }
            return true
        }
        rail.showSelectionToolbar(first: box(range.location), last: box(NSMaxRange(range) - 1),
                                  release: rail.convert(point, from: nil), note: note,
                                  book: bookmarkHit(at: range.location), marks: rail.index,
                                  multiClick: multiClick, isClear: isClear) { [weak self] in
            self?.copySelection()
        }
    }
}
