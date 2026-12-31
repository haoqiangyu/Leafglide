import AppKit
import ReaderCore
import ReaderRendering

extension LeafglidePreview {
    package func setSelectionToolbarEnabled(_ enabled: Bool) {
        stream?.markRail?.selectionToolbarEnabled = enabled
    }

    package var selectedMark: MarkHit? { stream?.selectedMark }
    package var streamBookmark: MarkHit? { stream?.bookmark() }
    package func visitMark(page: Int, range: NSRange) {
        stream?.go(page: page, hit: range, mark: true)
    }
    package func bindMarks(_ language: ReaderLanguage, action: @escaping MarkHandler) {
        guard let stream, let scroll = stream.enclosingScrollView else { return }
        if let rail = stream.markRail { rail.language = language; rail.handle = action; return }
        let rail = MarkRail()
        rail.handle = action
        rail.language = language
        rail.hover = { [weak stream, weak rail] p in
            guard let stream, let rail, let hit = stream.bookmark(at: rail.convert(p, to: stream)),
                  let page = hit.page, let view = stream.views[page] else { return nil }
            guard let excerpt = hit.bookmarkExcerpt else { return nil }
            var center: CGFloat?
            view.markRects(NSRange(location: excerpt.location, length: 1), in: rail) { box in
                if box.intersects(rail.bounds) { center = box.midY }
            }
            return center.map { (hit, $0) }
        }
        stream.markRail = rail
        scroll.addSubview(rail, positioned: .above, relativeTo: scroll.contentView)
        NotificationCenter.default.addObserver(stream, selector: #selector(PreviewStream.markSelectionChanged(_:)),
                                               name: NSTextView.didChangeSelectionNotification, object: nil)
        stream.refreshMarks(force: true)
    }
    package func setMarks(_ pages: [Int: [MarkInk]], hidden: Bool) {
        stream?.markPages = pages.mapValues(MarkInkIndex.init)
        stream?.markRail?.hiddenInk = hidden
        stream?.refreshMarks(force: true)
    }
}

extension PreviewStream {
    @objc func markSelectionChanged(_ note: Notification) {
        guard let view = note.object as? PreviewTextView, view.superview === self else { return }
        markRail?.dismissSelectionToolbar()
        guard !trackingTextSelection, !markUpdateScheduled, markRail?.hiddenInk == false, NSApp.currentEvent?.type != .leftMouseDragged else { return }
        markUpdateScheduled = true
        DispatchQueue.main.async { [weak self] in
            self?.markUpdateScheduled = false
            self?.refreshMarks(force: true)
        }
    }

    var selectedMark: MarkHit? {
        guard !entire else { return nil }
        let focused = window?.firstResponder as? PreviewTextView
        let selected = views.first { $0.value === focused } ?? views.first {
            $0.value.frame.intersects(visibleRect) && $0.value.selectedRange().length > 0
        }
        guard let (i, view) = selected, view.frame.intersects(visibleRect) else { return nil }
        return selectedMark(in: view, page: i)
    }

    private func selectedMark(in view: PreviewTextView, page i: Int) -> MarkHit? {
        let r = view.selectedRange()
        guard (1...4096).contains(r.length), NSMaxRange(r) <= (view.textStorage?.length ?? 0) else { return nil }
        let start = view.markOffset(r.location)
        let length = view.markOffset(NSMaxRange(r)) - start
        guard start >= 0, length > 0, length <= 4096, start <= view.markText.length - length else { return nil }
        let text = view.markText
        guard let range = text.markRange(NSRange(location: start, length: length), trimmingBreaks: true) else { return nil }
        return MarkHit(text, range, page: i, byte: view.map.byte(at: view.map.display(range.location)))
    }

    func bookmark(at point: NSPoint? = nil) -> MarkHit? {
        let selected = point == nil ? selectedMark : nil
        let pos = point ?? NSPoint(x: 28, y: visibleRect.minY + 10)
        let i = selected?.page ?? views.first(where: { $0.value.frame.contains(pos) })?.key ?? index
        guard let view = views[i] else { return nil }
        let p = selected?.range.location ?? view.markPosition(at: pos.y - view.frame.minY)
        return bookmark(view: view, page: i, offset: p)
    }

    private func bookmark(view: PreviewTextView, page i: Int, offset p: Int) -> MarkHit? {
        let text = view.markText
        guard p >= 0, p < text.length else { return nil }
        let line = text.lineRange(for: NSRange(location: p, length: 0))
        let start = line.location + ((p - line.location) / 4096) * 4096
        return MarkHit(text, NSRange(location: start, length: NSMaxRange(line) - start),
                       page: i, byte: view.map.byte(at: view.map.display(start)))
    }

    func showSelectionToolbar(for view: PreviewTextView, at point: NSPoint, multiClick: Bool) {
        let r = view.selectedRange()
        guard let rail = markRail, rail.selectionToolbarEnabled, !entire, r.length > 0,
              r.location <= (view.textStorage?.length ?? 0) - r.length, view.frame.intersects(visibleRect),
              let page = views.first(where: { $0.value === view })?.key else { return }
        // During mouse tracking the window may still designate the previous
        // page as first responder. Read the selection from the event's view.
        let note = selectedMark(in: view, page: page)
        let start = note?.range.location ?? view.markOffset(r.location)
        let end = note.map { NSMaxRange($0.range) } ?? view.markOffset(NSMaxRange(r))
        guard start >= 0, end > start, end <= view.markText.length else { return }
        func box(_ i: Int) -> NSRect? {
            var result: NSRect?
            view.markRects(view.markText.rangeOfComposedCharacterSequence(at: i), in: rail) { rect in
                if rect.intersects(rail.bounds) { result = rect }
            }
            return result
        }
        func isClear(_ candidate: NSRect) -> Bool {
            // Bound the exceptional side placement to the visible page.
            let range = NSIntersectionRange(view.visibleMarkRange, NSRange(location: start, length: end - start))
            guard (1...4096).contains(range.length) else { return false }
            var occupied = false
            view.markRects(range, in: rail) { if candidate.intersects($0) { occupied = true } }
            return !occupied
        }
        rail.showSelectionToolbar(first: box(start), last: box(end - 1), release: rail.convert(point, from: nil),
                                  note: note, book: bookmark(view: view, page: page, offset: start),
                                  marks: markPages[page], multiClick: multiClick, isClear: isClear) { [weak view] in
            view?.copy(nil)
        }
    }

    func refreshMarks(force: Bool = false) {
        guard let rail = markRail, let fixed = enclosingScrollView?.contentView.frame else { return }
        let rect = visibleRect
        if !force && !rail.hasContent && (markPages.isEmpty || rail.hiddenInk) &&
            ((window?.firstResponder as? PreviewTextView)?.selectedRange().length ?? 0) == 0 {
            if rail.frame != fixed { rail.frame = fixed }
            return
        }
        rail.begin(fixed, inset: 26)
        let selection = rail.hiddenInk || trackingTextSelection ? nil : selectedMark
        for (page, text) in views where text.frame.intersects(rect) {
            if let flash = rail.flash, flash.page == page {
                text.markRects(flash.range, in: rail) { rail.highlightRect($0) }
            }
            if !rail.hiddenInk, let marks = markPages[page] {
                // Avoid asking TextKit for offscreen segments on densely marked pages.
                let visible = marks.count > 12 ? text.visibleMarkRange : NSRange(location: 0, length: Int.max)
                marks.intersect(visible) { mark in
                    var first = true
                    let r = mark.note ? mark.range : NSRange(location: mark.range.location, length: 1)
                    text.markRects(r, in: rail) { box in
                        if box.intersects(rail.bounds) {
                            rail.add(mark, rect: box, first: first)
                            first = false
                        }
                    }
                }
            }
            if let selection, selection.page == page {
                text.markRects(NSRange(location: selection.range.location, length: 1), in: rail) { box in
                    rail.selected(selection, at: box.midY)
                }
            }
        }
        rail.finish()
    }
}

extension PreviewTextView {
    func markOffset(_ p: Int) -> Int {
        guard p != NSNotFound else { return -1 }
        return map.logical(p - breaks.count(in: 0..<p))
    }

    /// Restore logical lengths for image attachments without reading a file
    /// or opening a network connection. Selections through an image are rejected.
    var markText: NSString {
        if let cachedMarkText { return cachedMarkText }
        if let raw = map.raw {
            let source = raw as NSString
            cachedMarkText = source
            return source
        }
        let result = NSMutableString(string: original(NSRange(location: 0, length: string.utf16.count)))
        var delta = map.delta
        for image in map.images.reversed() {
            delta -= image.width - image.length
            let r = NSRange(location: image.start + delta, length: image.width)
            if NSMaxRange(r) <= result.length {
                result.replaceCharacters(in: r, with: String(repeating: "\u{fffc}", count: image.length))
            }
        }
        cachedMarkText = result
        return result
    }

    // TextKit can return end-of-storage for both hit tests while the
    // viewport is being moved. Line origins stay ordered, even for RTL text.
    // Search in display offsets without synthetic breaks, like lineY().
    private func firstLine(after y: CGFloat) -> Int {
        var lo = 0, hi = max(0, (textStorage?.length ?? 0) - breaks.count)
        while lo < hi {
            let mid = (lo + hi) / 2
            if lineY(mid) <= y { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }

    func markPosition(at y: CGFloat) -> Int {
        map.logical(max(0, firstLine(after: y) - 1))
    }

    var visibleMarkRange: NSRange {
        let rect = visibleRect.insetBy(dx: 0, dy: -64).intersection(bounds)
        guard !rect.isEmpty else { return NSRange(location: 0, length: 0) }
        let first = rect.minY == 0 ? 0 : markPosition(at: rect.minY)
        let last = map.logical(firstLine(after: rect.maxY))
        let start = max(0, first - 128)
        return NSRange(location: start, length: max(0, last + 128 - start))
    }

    func markRects(_ r: NSRange, in rail: MarkRail, yield: (NSRect) -> Void) {
        if let cached = cachedMarkRects[r] {
            for rect in cached { yield(convert(rect, to: rail)) }
            return
        }
        let start = withBreaks(map.display(r.location))
        let end = withBreaks(map.display(NSMaxRange(r), end: true))
        guard start < end, let layout = textLayoutManager,
              let a = layout.location(layout.documentRange.location, offsetBy: start),
              let b = layout.location(a, offsetBy: end - start),
              let segment = NSTextRange(location: a, end: b) else { return }
        var boxes = [NSRect]()
        layout.enumerateTextSegments(in: segment, type: .standard, options: [.rangeNotRequired]) { _, rect, _, _ in
            let box = rect.offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y)
            if boxes.count <= 16 { boxes.append(box) }
            yield(convert(box, to: rail))
            return true
        }
        // Only cache short, view-local runs for this width and page.
        if !boxes.isEmpty && boxes.count <= 16 {
            if cachedMarkRects.count >= 768 { cachedMarkRects.removeAll(keepingCapacity: true) }
            cachedMarkRects[r] = boxes
        }
    }
}
