import AppKit
import ReaderCore

package struct MarkInk {
    package let id: UUID
    package let range: NSRange
    package let note: Bool
    package init(_ id: UUID, _ range: NSRange, note: Bool) {
        self.id = id
        self.range = range
        self.note = note
    }
}

/// Prefix maxima include annotations beginning above the visible range.
package struct MarkInkIndex {
    private let ink: [MarkInk]
    private var ends = [Int]()
    package var count: Int { ink.count }

    package init(_ marks: [MarkInk]) {
        ink = marks.sorted { $0.range.location < $1.range.location }
        ends.reserveCapacity(ink.count)
        for item in ink { ends.append(max(ends.last ?? 0, NSMaxRange(item.range))) }
    }

    func containsBookmark(_ hit: MarkHit) -> Bool {
        guard let start = hit.bookmarkExcerpt?.location else { return false }
        var found = false
        intersect(NSRange(location: start, length: 1)) {
            if !$0.note, $0.range.location == start { found = true }
        }
        return found
    }

    package func intersect(_ range: NSRange, visit: (MarkInk) -> Void) {
        guard range.length > 0 else { return }
        var lo = 0, hi = ends.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if ends[mid] <= range.location { lo = mid + 1 } else { hi = mid }
        }
        while lo < ink.count && ink[lo].range.location < NSMaxRange(range) {
            if NSMaxRange(ink[lo].range) > range.location { visit(ink[lo]) }
            lo += 1
        }
    }
}

package struct MarkHit {
    package let text: NSString
    package let range: NSRange
    package var page: Int?
    package var byte: Int?
    package var revision: UUID?
    package var source: Bool?
    package var bookmarkExcerpt: NSRange? { Self.excerpt(text, at: range.location, end: NSMaxRange(range)) }

    package static func excerpt(_ text: NSString, at position: Int, end: Int? = nil) -> NSRange? {
        var p = max(0, position)
        let limit = min(text.length, end ?? text.length)
        while p < min(limit, position + 256), let u = UnicodeScalar(text.character(at: p)),
              CharacterSet.whitespacesAndNewlines.contains(u) { p += 1 }
        guard p < limit else { return nil }
        let window = NSRange(location: p, length: min(90, limit - p))
        let nl = text.rangeOfCharacter(from: .newlines, range: window)
        let count = nl.location == NSNotFound ? window.length : nl.location - p
        return count > 0 ? NSRange(location: p, length: count) : nil
    }

    package init(_ text: NSString, _ range: NSRange, page: Int? = nil, byte: Int? = nil,
                 revision: UUID? = nil, source: Bool? = nil) {
        self.revision = revision
        self.source = source
        self.text = text
        self.range = range
        self.page = page
        self.byte = byte
    }
}

package enum MarkAction {
    case bookmark(MarkHit), annotate(MarkHit), invalidSelection, open([UUID]), preview([UUID])
}

package typealias MarkHandler = (MarkAction, NSView, NSRect) -> Void

/// At most one overlay per live page. It draws only in the viewport and
/// passes hits outside the visible controls through to the original reader.
package final class MarkRail: NSView {
    package override var isFlipped: Bool { true }
    package override func hitTest(_ point: NSPoint) -> NSView? {
        let view = super.hitTest(point)
        return view === self ? nil : view
    }
    package var handle: MarkHandler?
    package var language = ReaderLanguage.chinese
    package var tint = ReadingStyle().green
    package var hover: ((NSPoint) -> (MarkHit, CGFloat)?)?
    package weak var notePreview: NSView?
    package var hiddenInk = false {
        didSet {
            if hiddenInk && !oldValue { cancelNoteClick(); clearHighlight() }
        }
    }
    package var pageInsets: CGFloat = 32
    private var buttonWidth: CGFloat { min(22, pageInsets) }
    private var tracker: NSTrackingArea?
    private var preview: NSButton?
    private var lines = [(box: NSRect, id: UUID)]()
    private var click: DispatchWorkItem?
    private var clearFlash: DispatchWorkItem?
    package private(set) var flash: (range: NSRange, page: Int?)?
    private(set) var flashRects = [NSRect]()
    private var buttons = [Button]()
    private var used = 0
    private var notes = [(CGFloat, [UUID])]()
    private var bookmarks = [(CGFloat, [UUID])]()
    private var selection: (CGFloat, MarkHit)?
    private(set) var index = MarkInkIndex([])
    weak var selectionToolbar: SelectionToolbar?
    weak var selectionButton: NSButton?
    package var selectionToolbarEnabled = true {
        didSet { if !selectionToolbarEnabled { dismissSelectionToolbar() } }
    }
    package var hasInk: Bool { !hiddenInk && index.count > 0 }
    package var hasContent: Bool { used > 0 || !lines.isEmpty || preview != nil || flash != nil }
    private final class Button: NSButton {
        var event: MarkAction?
    }

    package func set(_ marks: [MarkInk]) { index = MarkInkIndex(marks) }

    package func intersect(_ range: NSRange, visit: (MarkInk) -> Void) {
        if hasInk { index.intersect(range, visit: visit) }
    }

    // A visit highlights the actual quote, independent of text selection,
    // search results and the visibility preference for persistent marks.
    package func highlight(_ range: NSRange, page: Int? = nil) {
        clearHighlight()
        flash = (range, page)
        let work = DispatchWorkItem { [weak self] in self?.clearHighlight() }
        clearFlash = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: work)
    }

    package func clearHighlight() {
        clearFlash?.cancel()
        clearFlash = nil
        flash = nil
        if !flashRects.isEmpty { flashRects.removeAll(); needsDisplay = true }
    }

    package func highlightRect(_ rect: NSRect) {
        // TextKit can report the final line twice when a quote includes
        // its paragraph break. Apply the highlight once to each segment.
        if bounds.intersects(rect), flashRects.last != rect { flashRects.append(rect) }
    }

    package override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow !== window { cancelNoteClick() }
        super.viewWillMove(toWindow: newWindow)
    }

    package func begin(_ rect: NSRect, inset: CGFloat) {
        if frame != rect { frame = rect }
        if pageInsets != inset { pageInsets = inset; updateTrackingAreas() }
        preview?.removeFromSuperview()
        preview = nil
        used = 0
        selectionButton = nil
        if !lines.isEmpty || !flashRects.isEmpty { needsDisplay = true }
        flashRects.removeAll(keepingCapacity: true)
        lines.removeAll(keepingCapacity: true)
        notes.removeAll(keepingCapacity: true)
        bookmarks.removeAll(keepingCapacity: true)
        selection = nil
    }

    package func add(_ item: MarkInk, rect: NSRect, first: Bool) {
        guard bounds.intersects(rect) else { return }
        if item.note {
            lines.append((rect, item.id))
            if first { notes.append((rect.midY, [item.id])) }
        } else if first {
            bookmarks.append((rect.midY, [item.id]))
        }
    }

    package func selected(_ hit: MarkHit, at y: CGFloat) { selection = (y, hit) }

    package func finish() {
        if !hiddenInk && pageInsets >= 16 {
            let x = bounds.width - pageInsets
            if let (y, hit) = selection {
                button(.annotate(hit), x, y, "plus.bubble", language.text("添加批注", "Add note"))
                selectionButton = buttons[used - 1]
                selectionButton?.isHidden = selectionToolbar != nil
            }
            func drawGroups(_ items: [(CGFloat, [UUID])], note: Bool) {
                var groups = [(CGFloat, [UUID])]()
                for (y, ids) in items.sorted(by: { $0.0 < $1.0 }) {
                    if let last = groups.last, y - last.0 < 22 {
                        groups[groups.count - 1].1 += ids
                    } else { groups.append((y, ids)) }
                }
                for (y, ids) in groups {
                    if note, let selection, abs(selection.0 - y) < 22 { continue }
                    button(.open(ids), note ? x : pageInsets - buttonWidth, y, note ? "text.bubble" : "bookmark.fill",
                           note ? language.text("批注", "Note") : language.text("书签", "Bookmark"), count: ids.count)
                }
            }
            drawGroups(notes, note: true)
            drawGroups(bookmarks, note: false)
        }
        while buttons.count > used { buttons.removeLast().removeFromSuperview() }
        if !lines.isEmpty || !flashRects.isEmpty { needsDisplay = true }
    }

    private func button(_ event: MarkAction, _ x: CGFloat, _ y: CGFloat, _ symbol: String,
                        _ title: String, count: Int = 1, temporary: Bool = false) {
        let b: Button
        if !temporary && used < buttons.count {
            b = buttons[used]
        } else {
            b = Button(frame: .zero)
            b.isBordered = false
            b.imagePosition = .imageOnly
            b.alignment = .center
            b.target = self
            b.action = #selector(press)
            addSubview(b)
            if temporary { preview = b } else { buttons.append(b) }
        }
        if !temporary { used += 1 }
        b.isHidden = false
        b.event = event
        let name = count > 1 ? (count <= 50 ? "\(count).circle.fill" : "ellipsis.circle.fill") : symbol
        if b.identifier?.rawValue != name {
            b.identifier = NSUserInterfaceItemIdentifier(name)
            b.image = NSImage(systemSymbolName: name, accessibilityDescription: nil)
        }
        b.contentTintColor = temporary ? .secondaryLabelColor : tint
        let label = count > 1 ? "\(title) · \(count)" : title
        if b.toolTip != label { b.toolTip = label; b.setAccessibilityLabel(label) }
        let center = max(11, min(bounds.height - 11, y))
        let frame = NSRect(x: floor(x), y: (center - 11).rounded(), width: buttonWidth, height: 22)
        if b.frame != frame { b.frame = frame }
    }

    @objc private func press(_ sender: Button) {
        if let event = sender.event { handle?(event, self, sender.frame) }
    }

    package override func draw(_ dirtyRect: NSRect) {
        if !flashRects.isEmpty {
            let fill = NSBezierPath()
            for box in flashRects where box.intersects(dirtyRect) {
                fill.appendRoundedRect(box, xRadius: 3, yRadius: 3)
            }
            NSColor.systemYellow.withAlphaComponent(0.30).setFill()
            fill.fill()
        }
        guard !lines.isEmpty else { return }
        let path = NSBezierPath()
        path.setLineDash([2, 2], count: 2, phase: 0)
        for (box, _) in lines where box.intersects(dirtyRect) {
            let y = floor(box.maxY - 1) + 0.5
            path.move(to: NSPoint(x: box.minX, y: y))
            path.line(to: NSPoint(x: box.maxX, y: y))
        }
        tint.withAlphaComponent(0.72).setStroke()
        path.stroke()
    }

    package override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracker { removeTrackingArea(tracker); self.tracker = nil }
        guard pageInsets >= 16, bounds.height > 0 else { return }
        let r = NSRect(x: pageInsets - buttonWidth, y: 0, width: buttonWidth, height: bounds.height)
        let t = NSTrackingArea(rect: r, options: [.activeInKeyWindow, .mouseMoved, .mouseEnteredAndExited],
                               owner: self, userInfo: nil)
        tracker = t
        addTrackingArea(t)
    }

    package override func mouseEntered(with event: NSEvent) { mouseMoved(with: event) }
    package override func mouseExited(with event: NSEvent) { preview?.removeFromSuperview(); preview = nil }
    package override func mouseMoved(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if preview?.frame.contains(p) == true { return }
        mouseExited(with: event)
        guard !hiddenInk, pageInsets >= 16, let (hit, y) = hover?(p), !bookmarks.contains(where: { abs($0.0 - y) < 22 }) else { return }
        button(.bookmark(hit), pageInsets - buttonWidth, y, "bookmark", language.text("添加书签", "Add bookmark"), temporary: true)
    }

    // Use the very same rectangles as the dotted underlines, including
    // wrapped lines, overlapping notes and clipped table cells.
    package func noteIDs(at point: NSPoint) -> [UUID] {
        guard !hiddenInk, bounds.contains(point) else { return [] }
        var ids = [UUID]()
        for (box, id) in lines where box.contains(point) && !ids.contains(id) { ids.append(id) }
        return ids
    }

    package func cancelNoteClick() {
        dismissSelectionToolbar()
        click?.cancel()
        click = nil
        notePreview?.removeFromSuperview()
        notePreview = nil
    }

    package func openNote(after event: NSEvent) {
        guard event.clickCount == 1, event.modifierFlags.intersection([.command, .shift, .control, .option]).isEmpty,
              !lines.isEmpty, let window, window === event.window else { return }
        let p = convert(event.locationInWindow, from: nil)
        let ids = noteIDs(at: p)
        guard !ids.isEmpty else { return }
        cancelNoteClick()
        // Coalesce quick double clicks. A later second press can still select
        // the word because the in-window preview never takes focus.
        let work = DispatchWorkItem { [weak self, weak window, weak responder = window.firstResponder] in
            guard let self, let window, self.window === window, window.firstResponder === responder,
                  self.noteIDs(at: p) == ids else { return }
            self.click = nil
            self.handle?(.preview(ids), self, NSRect(x: p.x - 1, y: p.y - 1, width: 2, height: 2))
        }
        click = work
        DispatchQueue.main.asyncAfter(deadline: .now() + min(0.09, NSEvent.doubleClickInterval), execute: work)
    }

    package func menu(_ menu: NSMenu, book: MarkHit?, note: MarkHit?, hasSelection: Bool, in view: NSView, at point: NSPoint) {
        cancelNoteClick()
        let ids = noteIDs(at: convert(point, from: view))
        guard handle != nil, book != nil || hasSelection || !ids.isEmpty else { return }
        if !menu.items.isEmpty { menu.addItem(.separator()) }
        func append(_ title: String, _ action: MarkAction) {
            let item = menu.addItem(withTitle: title, action: #selector(invoke(_:)), keyEquivalent: "")
            item.target = self
            let callback = handle
            let work: () -> Void = { [weak view] in
                if let view { callback?(action, view, NSRect(origin: point, size: NSSize(width: 2, height: 2))) }
            }
            item.representedObject = work
        }
        if !ids.isEmpty { append(language.text("查看批注", "View note"), .open(ids)) }
        if hasSelection { append(language.text("添加批注", "Add note"), note.map(MarkAction.annotate) ?? .invalidSelection) }
        if let book { append(language.text("切换书签", "Toggle bookmark"), .bookmark(book)) }
    }

    @objc private func invoke(_ item: NSMenuItem) { (item.representedObject as? () -> Void)?() }
}

extension ReadingView {
    package func bindMarks(_ action: @escaping MarkHandler) {
        let rail = MarkRail()
        rail.handle = action
        rail.hover = { [weak self, weak rail] p in
            guard let self, let rail, !self.model.pieces.isEmpty else { return nil }
            let point = rail.convert(p, to: self.page)
            let i = self.model.at(point.y)
            guard let tile = self.tiles[i] else { return nil }
            let piece = tile.piece
            let frame = tile.convert(tile.bounds, to: rail)
            guard frame.minY <= p.y && p.y <= frame.maxY else { return nil }
            var position = piece.range.location
            if let doc = self.doc, doc.blocks.indices.contains(piece.block), case .code = doc.blocks[piece.block].kind,
               !self.model.source, let text = tile.texts.first {
                let local = text.convert(point, from: self.page)
                let index = text.characterIndexForInsertion(at: NSPoint(x: 1, y: local.y))
                if index < text.range.length {
                    position = text.range.location + index
                }
            }
            guard let hit = self.bookmarkHit(at: position), let excerpt = hit.bookmarkExcerpt,
                  let run = self.tiles[self.model.index(excerpt.location)]?.texts.first(where: {
                      !$0.isHidden && NSLocationInRange(excerpt.location, $0.range)
                  }) else { return nil }
            var center: CGFloat?
            run.segments(NSRange(location: excerpt.location, length: 1)) { rect in
                let box = rect.intersection(run.visibleRect)
                if !box.isEmpty { center = run.convert(box, to: rail).midY }
            }
            return center.map { (hit, $0) }
        }
        markRail = rail
    }

    package func setMarks(_ items: [MarkInk], hidden: Bool) {
        markRail?.set(items)
        markRail?.hiddenInk = hidden
        refreshMarks(force: true)
    }

    package func visitMark(_ range: NSRange) {
        jump(to: range.location, y: min(120, viewport.height * 0.22), flash: false)
        markRail?.highlight(range)
        refreshMarks(force: true)
    }

    package var noteHit: MarkHit? {
        guard let coordinates, let doc, !doc.blocks.isEmpty,
              let r = coordinates.text.markRange(selection, trimmingBreaks: true) else { return nil }
        return MarkHit(coordinates.text, r, revision: doc.revision, source: coordinates.source)
    }

    package func bookmarkHit(at requested: Int? = nil) -> MarkHit? {
        guard let doc, let coordinates, !doc.blocks.isEmpty, coordinates.text.length > 0 else { return nil }
        let text = coordinates.text
        let pos = min(text.length - 1, max(0, requested ?? (selection.length > 0 ? selection.location :
            visibleAnchor.map { coordinates.restore($0) } ?? 0)))
        var start: Int, end: Int
        if coordinates.source {
            let i = doc.source.lineOffsets.floorIndex(pos)
            start = doc.source.lineOffsets[i]
            end = i + 1 < doc.source.lineOffsets.count ? doc.source.lineOffsets[i + 1] : text.length
        } else {
            let index = doc.block(at: pos)
            let block = doc.blocks[index]
            start = block.range.location
            end = NSMaxRange(block.range)
            if case .code = block.kind {
                // Search just the current layout slice, even near the end
                // of a multi-megabyte line. Folded blocks may have no slice.
                var lower = start
                if !model.pieces.isEmpty {
                    let piece = model.pieces[model.index(pos)]
                    if piece.block == index, let line = piece.codeLineStart {
                        lower = piece.range.location
                        start = line
                    }
                }
                let r = text.rangeOfCharacter(from: .newlines, options: .backwards,
                                              range: NSRange(location: lower, length: max(0, pos - lower)))
                if r.location != NSNotFound { start = r.location + 1 }
            }
        }
        guard end > start else { return nil }
        return MarkHit(text, NSRange(location: start, length: end - start), revision: doc.revision, source: coordinates.source)
    }

    func refreshMarks(force: Bool = false) {
        guard let rail = markRail, !interacting, doc != nil, !model.pieces.isEmpty, viewport.height > 0 else { return }
        let inset = floor((viewport.width - model.width) / 2)
        let fixed = scrollView.contentView.frame
        if rail.superview == nil {
            scrollView.addSubview(rail, positioned: .above, relativeTo: scrollView.contentView)
            rail.language = style.language
        }
        if !force && !rail.hasInk && !rail.hasContent && (rail.hiddenInk || selection.length == 0) {
            if rail.frame != fixed { rail.frame = fixed }
            if rail.pageInsets != inset { rail.pageInsets = inset; rail.updateTrackingAreas() }
            return
        }
        rail.language = style.language
        rail.tint = style.green
        rail.begin(fixed, inset: inset)
        let chosen = rail.hiddenInk ? nil : noteHit
        if rail.hasInk || chosen != nil || rail.flash != nil {
            for tile in tiles.values {
                for t in tile.texts {
                    guard !t.isHidden else { continue }
                    func frame(_ rect: NSRect) -> NSRect {
                        let clipped = rect.intersection(t.visibleRect)
                        return clipped.isEmpty ? .zero : t.convert(clipped, to: rail)
                    }
                    if let flash = rail.flash, !t.visibleRect.isEmpty {
                        let r = NSIntersectionRange(flash.range, t.range)
                        if r.length > 0 { t.segments(r) { rail.highlightRect(frame($0)) } }
                    }
                    rail.intersect(t.range) { item in
                        guard !t.visibleRect.isEmpty else { return }
                        let r = NSIntersectionRange(item.range, t.range)
                        let piece = item.note ? r : NSRange(location: r.location, length: min(1, r.length))
                        var first = r.location == item.range.location
                        t.segments(piece) { box in
                            let rect = frame(box)
                            if rect.intersects(rail.bounds) {
                                rail.add(item, rect: rect, first: first)
                                first = false
                            }
                        }
                    }
                    if let chosen, NSLocationInRange(chosen.range.location, t.range) {
                        t.segments(NSRange(location: chosen.range.location, length: 1)) { rect in
                            let box = frame(rect)
                            if !box.isEmpty { rail.selected(chosen, at: box.midY) }
                        }
                    }
                }
            }
        }
        rail.finish()
    }
}
