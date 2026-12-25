import AppKit
import ReaderCore

/// The native knob operates in document coordinates. Wheel, momentum and
/// page gestures operate in actual typeset points, even for very large files.
final class PreviewScrollView: NSScrollView {
    override func scrollWheel(with event: NSEvent) {
        guard let stream = documentView as? PreviewStream, event.scrollingDeltaY != 0 else {
            super.scrollWheel(with: event)
            return
        }
        let scale = event.hasPreciseScrollingDeltas ? 1 : verticalLineScroll
        stream.advance(by: -event.scrollingDeltaY * scale)
    }
}

/// Keep a fixed native scroll range for the lifetime of the document.
/// Only the current slice and its immediate neighbours have text views.
final class PreviewStream: NSView {
    override var isFlipped: Bool { true }
    private let count: Int
    private let units: CGFloat
    private weak var scroll: NSScrollView?
    private var extent: CGFloat = 0
    private var step: CGFloat { extent / units }
    private var updating = false
    private(set) var views = [Int: PreviewTextView]()
    private(set) var pending: Int?
    var request: ((Int?) -> Void)?
    private var clip: NSClipView? { scroll?.contentView }
    private var viewport: NSRect { clip?.bounds ?? .zero }

    // NSClipView rounds to backing pixels. Preserve finer progress so a small
    // wheel delta survives when many GiB are mapped into the bounded range.
    var onProgress: ((Double) -> Void)?
    var progress: Double { extent > 0 ? position / extent : 0 }
    private var position: CGFloat = 0
    private var clipY: CGFloat = 0
    private var deferred: CGFloat = 0

    init(scroll: NSScrollView, count: Int, totalBytes: Int) {
        self.count = count
        units = CGFloat(totalBytes) / CGFloat(PreviewSlice.strideBytes)
        self.scroll = scroll
        super.init(frame: NSRect(origin: .zero, size: scroll.contentSize))
        scroll.documentView = self
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(
            self, selector: #selector(changed), name: NSView.boundsDidChangeNotification,
            object: scroll.contentView)
    }
    required init?(coder: NSCoder) { fatalError() }
    deinit { NotificationCenter.default.removeObserver(self) }

    func stop() {
        onProgress = nil
        request = nil
        pending = nil
        deferred = 0
        NotificationCenter.default.removeObserver(self)
    }

    func clear() {
        stop()
        for view in views.values {
            view.reset()
            view.removeFromSuperview()
        }
        views.removeAll()
    }

    // Use nominal byte boundaries so finding an arbitrary position takes
    // constant time and never needs to scan the rest of the file. The last
    // slice includes the actual remaining bytes, including any merged tail.
    func top(_ i: Int) -> CGFloat { i == count ? extent : CGFloat(i) * step }
    var index: Int {
        guard step > 0 else { return 0 }
        let row = min(count - 1, Int(position / step))
        // Division can put an exact slot boundary one ulp below its index.
        return row + 1 < count && position >= top(row + 1) ? row + 1 : row
    }

    // When the tail fits in less than a screen, the last screen starts
    // in the preceding slice. Use the same seam in both directions.
    private var tailOverlap: CGFloat {
        guard let last = views[count - 1] else { return 0 }
        return max(0, viewport.height - last.frame.height)
    }

    private func travel(_ i: Int) -> CGFloat {
        let height = views[i]?.frame.height ?? step
        if i == count - 1 { return max(1, height - viewport.height) }
        return max(1, height - (i == count - 2 ? tailOverlap : 0))
    }

    private func offset(_ i: Int) -> CGFloat {
        (position - top(i)) / (top(i + 1) - top(i)) * travel(i)
    }

    // Translate the group together. Inserting or retiring a neighbour never
    // changes the visible line, the scroll range or the knob position.
    private func place(_ i: Int) {
        guard let current = views[i] else { return }
        let local = i == count - 1 && tailOverlap > 0 ? -tailOverlap : offset(i)
        let origin = aligned(viewport.minY - local)
        for (key, view) in views {
            // Before the next read arrives the previous window of three
            // may still be mounted. Never stack two views on the same side.
            var y = origin
            if key < i {
                y -= view.frame.height
                if key < i - 1 { y -= views[i - 1]?.frame.height ?? 0 }
            } else if key > i {
                y += current.frame.height
                if key > i + 1 { y += views[i + 1]?.frame.height ?? 0 }
            }
            if view.frame.minY != y { view.setFrameOrigin(NSPoint(x: 0, y: y)) }
        }
    }

    private func measure(_ view: PreviewTextView, prepared: NSSize? = nil) {
        view.setFrameSize(NSSize(width: viewport.width, height: max(1, viewport.height)))
        let height: CGFloat
        if let prepared, prepared.width == view.contentWidth, prepared.height > 0 {
            height = prepared.height
        } else if let manager = view.textLayoutManager {
            // The window may have been resized while the worker was busy.
            manager.ensureLayout(for: manager.documentRange)
            height = ceil(manager.usageBoundsForTextContainer.maxY)
        } else {
            return
        }
        view.setFrameSize(
            NSSize(width: viewport.width, height: max(1, height + 2 * view.textContainerInset.height)))
    }

    func insert(_ layout: PreviewLayout, at i: Int, measured: NSSize?, initialProgress: Double = 0, makeText: () -> PreviewTextView) {
        pending = nil
        updating = true
        let center = index
        var reused: PreviewTextView?
        for (key, old) in views where abs(key - center) > 1 {
            old.reset()
            views.removeValue(forKey: key)
            if reused == nil { reused = old } else { old.removeFromSuperview() }
        }
        let text = reused ?? makeText()
        text.isVerticallyResizable = false
        text.autoresizingMask = []
        text.textContainerInset = NSSize(width: 26, height: i == 0 ? 20 : 0)
        text.frame = NSRect(x: 0, y: viewport.maxY, width: viewport.width, height: viewport.height)
        if text.superview !== self { addSubview(text) }
        text.present(layout)
        measure(text, prepared: measured)
        views[i] = text
        if extent == 0 {
            extent = min(8_000_000, ceil(max(2048, text.frame.height) * units))
            position = extent * initialProgress
        }
        updating = false
        changed()
        if deferred != 0, views[index] != nil {
            let delta = deferred
            deferred = 0
            advance(by: delta)
        }
    }

    @objc func changed() {
        guard !updating, extent > 0, request != nil, viewport.width > 1, viewport.height > 1 else { return }
        updating = true
        let size = NSSize(width: viewport.width, height: extent + viewport.height)
        if frame.size != size {
            if frame.width != size.width { for view in views.values { measure(view) } }
            setFrameSize(size)
            moveClip()
        } else if viewport.minY != clipY {
            // Native scroller drag, accessibility or a programmatic seek.
            clipY = viewport.minY
            position = min(extent, max(0, clipY))
            deferred = 0
        }
        let i = index
        place(i)
        updating = false
        if views[i] != nil { onProgress?(progress) }
        // Finish a nearby read when the gesture briefly reverses direction.
        let margin = max(2400, 5 * viewport.height)
        var target: Int?
        if views[i] == nil {
            target = i
        } else if i + 1 < count && views[i + 1] == nil && travel(i) - offset(i) < margin + viewport.height {
            target = i + 1
        } else if i > 0 && views[i - 1] == nil && offset(i) < margin {
            target = i - 1
        }
        if target == nil, let pending, abs(pending - i) == 1 { return }
        guard pending != target else { return }
        pending = target
        request?(target)
    }

    func advance(by delta: CGFloat) {
        let i = index
        let carry = deferred.sign == delta.sign ? deferred : 0
        guard views[i] != nil else {
            // A wheel gesture immediately after dragging the knob should
            // apply to the destination, even while its text is still loading.
            deferred = min(viewport.height, max(-viewport.height, delta + carry))
            return
        }
        var row = i
        var local = offset(i) + delta + carry
        deferred = 0
        if local < 0 && i > 0 {
            if views[i - 1] != nil {
                row -= 1
                local += travel(row)
            } else {
                deferred = max(-viewport.height, local)
                local = 0
            }
        } else if i + 1 < count {
            if views[i + 1] == nil {
                // While waiting for I/O keep the last readable screen visible.
                let limit = max(offset(i), travel(i) - viewport.height)
                deferred = min(viewport.height, max(0, local - limit))
                local = min(local, limit)
            } else if local >= travel(i) {
                local -= travel(i)
                row += 1
            }
        }
        let fraction = min(1, max(0, local / travel(row)))
        seek(top(row) + fraction * (top(row + 1) - top(row)))
    }

    func navigate(_ event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty else {
            return false
        }
        switch event.keyCode {
        case 115: scrollTo(0)
        case 119: scrollTo(extent)
        case 116: advance(by: -max(1, viewport.height - 32))
        case 121: advance(by: max(1, viewport.height - 32))
        default: return false
        }
        return true
    }

    // Avoid invalidating the whole text surface at non-pixel origins.
    private func aligned(_ y: CGFloat) -> CGFloat {
        let scale = window?.backingScaleFactor ?? 1
        return (y * scale).rounded() / scale
    }

    private func moveClip() {
        guard let clip else { return }
        clip.scroll(to: NSPoint(x: 0, y: aligned(position)))
        clipY = clip.bounds.minY
        scroll?.reflectScrolledClipView(clip)
    }

    private func seek(_ y: CGFloat) {
        position = min(extent, max(0, y))
        updating = true
        moveClip()
        updating = false
        changed()
    }

    func scrollTo(_ y: CGFloat) {
        deferred = 0
        seek(y)
    }
}
