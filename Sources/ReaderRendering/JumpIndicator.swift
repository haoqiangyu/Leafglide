import AppKit

// NSTextView.showFindIndicator schedules a lookup on a later run-loop turn.
// A pooled view may have different storage by then. Resolve geometry now
// and retain no TextKit positions while fading.
private final class JumpIndicator: NSView {
    var boxes = [NSRect]()
    private var changes: NotificationCenter?

    deinit { changes?.removeObserver(self) }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    @objc func displayOptionsChanged(_ notification: Notification) {
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            layer?.removeAnimation(forKey: "jump")
        }
    }

    func present(reduceMotion: Bool) {
        if !reduceMotion {
            // Display changes may be rare. Remove each registration on deinit
            // instead of leaving expired entries until the next notification.
            changes = NSWorkspace.shared.notificationCenter
            changes?.addObserver(
                self, selector: #selector(displayOptionsChanged(_:)),
                name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 1
            fade.toValue = 0
            fade.duration = 0.58
            fade.timingFunction = CAMediaTimingFunction(name: .easeIn)
            fade.fillMode = .forwards
            fade.isRemovedOnCompletion = false
            layer?.add(fade, forKey: "jump")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + (reduceMotion ? 1 : 0.6)) { [weak self] in
            self?.removeFromSuperview()
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.systemYellow.withAlphaComponent(0.42).setFill()
        NSColor.systemOrange.withAlphaComponent(0.8).setStroke()
        for box in boxes {
            let path = NSBezierPath(roundedRect: box.insetBy(dx: 0.5, dy: 0.5), xRadius: 3, yRadius: 3)
            path.fill()
            path.stroke()
        }
    }
}

extension RunView {
    func indicate(_ position: Int, reduceMotion: Bool = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion) {
        guard let reader, window != nil else { return }
        let blank = reader.model.source && range.length == 0 && position == range.location
        guard blank || NSLocationInRange(position, range) else { return }
        reader.jumpInk?.removeFromSuperview()
        var target = NSRange(location: position, length: min(24, NSMaxRange(range) - position))
        if let note = spans.first(where: {
            if case .footnote = $0.style { return NSLocationInRange(position, $0.range) }
            return false
        }) {
            target = NSIntersectionRange(note.range, range)
        } else if !blank {
            target = NSIntersectionRange(reader.model.text.rangeOfComposedCharacterSequences(for: target), range)
        }
        let view = JumpIndicator()
        var frame = NSRect.null
        if blank {
            frame = NSRect(x: 0, y: 1, width: min(bounds.width, 3 * reader.style.size), height: bounds.height - 2)
            view.boxes.append(frame)
        } else {
            segments(target) { rect in
                guard !rect.isEmpty else { return }
                frame = frame.union(rect)
                view.boxes.append(rect)
            }
        }
        guard !frame.isEmpty else { return }
        view.boxes = view.boxes.map { $0.offsetBy(dx: -frame.minX, dy: -frame.minY) }
        view.frame = frame
        view.setAccessibilityElement(false)
        view.wantsLayer = true
        view.layer?.zPosition = 2
        addSubview(view, positioned: .above, relativeTo: nil)
        reader.jumpInk = view
        jumpInk = view
        view.present(reduceMotion: reduceMotion)
    }
}
