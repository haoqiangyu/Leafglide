import AppKit
import ReaderCore

/// TextKit lays out a whole paragraph at a time. Limit that unit of work
/// without truncating a long line or introducing newlines in a copied range.
struct PreviewLayout {
    var map = StreamMap()
    static let paragraphLimit = 4096
    private(set) var display: NSAttributedString
    let breaks: IndexSet
    private(set) var tables = [PreviewTable]()
    var thumbnails = [PreviewThumbnail]()

    // A detached TextKit stack belongs exclusively to the preview worker.
    // Hand off just the dimensions. The live text view lays out its viewport.
    func measure(contentWidth: CGFloat) -> NSSize {
        let storage = NSTextContentStorage()
        let manager = NSTextLayoutManager()
        let container = NSTextContainer()
        container.size = NSSize(
            width: contentWidth + 2 * container.lineFragmentPadding, height: .greatestFiniteMagnitude)
        storage.addTextLayoutManager(manager)
        defer { storage.removeTextLayoutManager(manager) }
        manager.textContainer = container
        storage.textStorage?.setAttributedString(display)
        manager.ensureLayout(for: manager.documentRange)
        return NSSize(width: contentWidth, height: ceil(manager.usageBoundsForTextContainer.maxY))
    }

    mutating func format(tables: [PreviewTable], width: CGFloat, cancelled: () -> Bool) throws {
        guard !tables.isEmpty else { return }
        let storage =
            (display as? NSMutableAttributedString) ?? NSMutableAttributedString(attributedString: display)
        display = storage
        var cut = breaks.makeIterator()
        var next = cut.next()
        var added = 0
        for var table in tables {
            if cancelled() { throw CancellationError() }
            while let n = next, n < table.range.location + added {
                added += 1
                next = cut.next()
            }
            table.range.location += added
            while let n = next, n < NSMaxRange(table.range) {
                table.range.length += 1
                added += 1
                next = cut.next()
            }
            let nextMode = table.mode(for: width)
            if table.mode != nextMode { table.apply(nextMode, to: storage) }
            self.tables.append(table)
        }
    }

    init(message: NSAttributedString) {
        display = message
        breaks = []
    }

    init(_ value: NSAttributedString, cancelled: () -> Bool = { false }) throws {
        let chunk = Self.paragraphLimit
        let text = value.string as NSString
        var cuts = [Int]()
        var cursor = 0
        while cursor + chunk < text.length {
            if cancelled() { throw CancellationError() }
            var stop = 0
            var end = 0
            text.getParagraphStart(nil, end: &stop, contentsEnd: &end, for: NSRange(location: cursor, length: 0))
            while cursor + chunk < end {
                let target = cursor + chunk
                let space = text.rangeOfCharacter(
                    from: .whitespaces, options: .backwards, range: NSRange(location: target - 192, length: 192))
                let boundary = space.location == NSNotFound ? target : NSMaxRange(space)
                let cut = text.rangeOfComposedCharacterSequence(at: boundary).location
                guard cut > cursor else { throw Failure.complexity }
                cuts.append(cut)
                cursor = cut
            }
            cursor = stop
        }
        guard !cuts.isEmpty else {
            display = value
            breaks = []
            return
        }
        let result = NSMutableAttributedString()
        var starts = IndexSet()
        var previous = 0
        for cut in cuts {
            if cancelled() { throw CancellationError() }
            result.append(value.attributedSubstring(from: NSRange(location: previous, length: cut - previous)))
            starts.insert(result.length)
            let style = value.attributes(at: cut - 1, effectiveRange: nil).filter { $0.key != .attachment }
            result.append(NSAttributedString(string: "\n", attributes: style))
            previous = cut
        }
        result.append(
            value.attributedSubstring(from: NSRange(location: previous, length: value.length - previous)))
        // A synthetic break inside a numbered item begins a new TextKit
        // paragraph, but must not align that paragraph with the number.
        for cut in starts where cut + 1 < result.length {
            guard
                let style = result.attribute(.paragraphStyle, at: cut + 1, effectiveRange: nil)
                    as? NSParagraphStyle, style.firstLineHeadIndent < style.headIndent
            else { continue }
            let continuation = style.mutableCopy() as! NSMutableParagraphStyle
            continuation.firstLineHeadIndent = style.headIndent
            let span = (result.string as NSString).paragraphRange(for: NSRange(location: cut + 1, length: 0))
            result.addAttribute(.paragraphStyle, value: continuation, range: span)
        }
        display = result
        breaks = starts
    }
}

final class PreviewTextView: NSTextView {
    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = super.menu(for: event)
        guard let stream = superview as? PreviewStream, let rail = stream.markRail else { return menu }
        let result = menu ?? NSMenu()
        let p = convert(event.locationInWindow, from: nil)
        rail.menu(result, book: stream.bookmark(at: convert(p, to: stream)), note: stream.selectedMark,
                  hasSelection: stream.entire || selectedRange().length > 0, in: self, at: p)
        return result
    }
    var map = StreamMap()
    var cachedMarkText: NSString?
    var cachedMarkRects = [NSRange: [NSRect]]()
    var markedResult: NSTextRange?
    private(set) var breaks = IndexSet()
    private var tables = [PreviewTable]()
    private var thumbnails = [PreviewThumbnail]()
    private var measuredWidth: CGFloat = 0
    private var changing = false
    private var wrapped = false
    var contentWidth: CGFloat {
        max(1, bounds.width - 2 * (textContainerInset.width + (textContainer?.lineFragmentPadding ?? 5)))
    }

    override func setFrameSize(_ size: NSSize) {
        if size.width != frame.width { cachedMarkRects.removeAll() }
        super.setFrameSize(size)
        fitTables()
    }

    private func fitTables() {
        guard !changing, !tables.isEmpty, let storage = textStorage else { return }
        let width = contentWidth
        guard width != measuredWidth, width > 1 else { return }
        measuredWidth = width
        changing = true
        defer { changing = false }
        var prior: [NSValue]?
        for i in tables.indices {
            let mode = tables[i].mode(for: width)
            guard mode != tables[i].mode else { continue }
            if prior == nil {
                prior = selectedRanges
                storage.beginEditing()
            }
            tables[i].apply(mode, to: storage)
        }
        if let prior {
            wrapped = tables.contains { $0.original != nil }
            storage.endEditing()
            if selectedRanges != prior { selectedRanges = prior }
            textLayoutManager?.textViewportLayoutController.layoutViewport()
        }
    }

    private var noticeIcon: PreviewNoticeIcon?
    private var noticeSize = NSSize.zero
    private weak var retryButton: NSButton?

    func fitNotice() {
        guard let icon = noticeIcon, let scroll = enclosingScrollView, let storage = textStorage else { return }
        let size = scroll.contentSize
        guard size.width > 0, size != noticeSize else { return }
        noticeSize = size
        let side = max(16, ceil((size.width - 400) / 2))
        let width = max(1, size.width - 2 * (side + (textContainer?.lineFragmentPadding ?? 5)))
        let height = ceil(
            storage.boundingRect(
                with: NSSize(width: width, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading]
            ).height)
        let buttonHeight = retryButton.map { ceil($0.fittingSize.height) + 20 } ?? 0
        let room = size.height - height - buttonHeight
        icon.isHidden = room < 96
        let lead: CGFloat = icon.isHidden ? 0 : 56
        let top = max(8, min(room - lead - 8, floor((room - lead) * 0.44)))
        icon.frame = NSRect(x: floor(size.width / 2) - 21, y: top, width: 42, height: 40)
        textContainerInset = NSSize(width: side, height: top + lead)
        if let button = retryButton {
            let fit = button.fittingSize
            button.frame = NSRect(
                x: floor((size.width - fit.width) / 2), y: top + lead + height + 20,
                width: fit.width, height: fit.height)
        }
        // Do not inherit the last document's height, or duplicate the top
        // inset at the bottom. Very small hosts can still scroll the message.
        let total = max(size.height, top + lead + height + buttonHeight + 8)
        setFrameSize(NSSize(width: size.width, height: ceil(total)))
    }

    private func clearNotice() {
        guard let icon = noticeIcon else { return }
        noticeIcon = nil
        noticeSize = .zero
        icon.removeFromSuperview()
        retryButton?.removeFromSuperview()
        retryButton = nil
        isVerticallyResizable = true
        textContainerInset = NSSize(width: 26, height: 20)
    }

    func present(_ layout: PreviewLayout, notice: PreviewNotice? = nil, retry: NSButton? = nil) {
        clearNotice()
        tables = []
        cachedMarkText = nil
        cachedMarkRects.removeAll()
        map = layout.map
        breaks = layout.breaks
        textStorage?.setAttributedString(layout.display)
        if let notice {
            isVerticallyResizable = false
            let icon = PreviewNoticeIcon(warning: notice.action == .retry)
            if notice.action == .retry, let retry {
                retryButton = retry
                addSubview(retry)
            }
            noticeIcon = icon
            addSubview(icon)
            fitNotice()
        }
        tables = layout.tables
        thumbnails = layout.thumbnails
        measuredWidth = 0
        wrapped = tables.contains { $0.original != nil }
        fitTables()
        if !(superview is PreviewStream) { scrollToBeginningOfDocument(nil) }
    }

    override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? {
        guard let icon = noticeIcon, let retryButton, retryButton.isEnabled, !retryButton.isHidden else {
            return super.accessibilityCustomActions()
        }
        let retry = NSAccessibilityCustomAction(name: retryButton.title) { [weak self, weak icon] in
            guard let self, let icon, self.noticeIcon === icon else { return false }
            return self.retryCurrentFile()
        }
        return (super.accessibilityCustomActions() ?? []) + [retry]
    }

    private func retryCurrentFile() -> Bool {
        guard let retryButton, retryButton.isEnabled, !retryButton.isHidden else { return false }
        return retryButton.sendAction(retryButton.action, to: retryButton.target)
    }

    private var flow: PreviewStream? { superview as? PreviewStream }

    override func selectAll(_ sender: Any?) {
        guard let flow, flow.copyAll != nil else { super.selectAll(sender); return }
        flow.selectDocument()
    }

    override func copy(_ sender: Any?) {
        if let flow, flow.entire, let copy = flow.copyAll { copy() }
        else { super.copy(sender) }
    }

    override func mouseDown(with event: NSEvent) {
        guard let flow, let rail = flow.markRail else {
            self.flow?.clearDocumentSelection()
            super.mouseDown(with: event)
            return
        }
        flow.clearDocumentSelection()
        rail.cancelNoteClick()
        rail.clearHighlight()
        let hit = rail.noteIDs(at: rail.convert(event.locationInWindow, from: nil))
        flow.trackingTextSelection = true
        super.mouseDown(with: event)
        flow.trackingTextSelection = false
        guard self.flow === flow, flow.markRail === rail, window != nil else { return }
        flow.refreshMarks(force: true)
        if selectedRange().length > 0 {
            let release = NSApp.currentEvent.flatMap {
                $0.type == .leftMouseUp && $0.window === window ? $0.locationInWindow : nil
            }
            let dragged = release.map { hypot($0.x - event.locationInWindow.x, $0.y - event.locationInWindow.y) > 3 } ?? false
            flow.showSelectionToolbar(for: self, at: release ?? event.locationInWindow, multiClick: event.clickCount > 1 && !dragged)
            return
        }
        guard !hit.isEmpty,
              hit == rail.noteIDs(at: rail.convert(event.locationInWindow, from: nil)) else { return }
        if let release = NSApp.currentEvent, release.type == .leftMouseUp,
           hypot(release.locationInWindow.x - event.locationInWindow.x,
                 release.locationInWindow.y - event.locationInWindow.y) > 3 { return }
        rail.openNote(after: event)
    }

    override func keyDown(with event: NSEvent) {
        if let stream = superview as? PreviewStream, stream.navigate(event) { return }
        if flow?.entire == true && !event.modifierFlags.contains(.command) { flow?.clearDocumentSelection() }
        if event.keyCode == 36 || event.keyCode == 76,
            event.modifierFlags.intersection([.command, .control, .shift, .option]).isEmpty,
            !event.isARepeat, retryCurrentFile()
        {
            return
        }
        super.keyDown(with: event)
    }

    func reset() {
        clearNotice()
        tables.removeAll()
        wrapped = false
        highlight(nil)
        cachedMarkText = nil
        cachedMarkRects.removeAll()
        map = StreamMap()
        breaks.removeAll()
        string = ""
        // TextKit can keep retired fragments around after clearing storage.
        // Drop only the thumbnails belonging to the outgoing preview.
        for thumbnail in thumbnails { thumbnail.image = nil }
        thumbnails.removeAll()
        if !(superview is PreviewStream) { scrollToBeginningOfDocument(nil) }
    }

    func original(_ range: NSRange) -> String {
        let text = string as NSString
        if !wrapped && breaks.isEmpty { return text.substring(with: range) }
        // Merge two ordered sequences without shifting the rest of a large
        // selection for each synthetic line break or wrapped table.
        var result = ""
        var position = range.location
        var cuts = breaks.makeIterator()
        var next = cuts.next()
        func append(to end: Int, from source: NSString, origin: Int) {
            func copy(to limit: Int) {
                if limit > position {
                    result += source.substring(
                        with: NSRange(location: position - origin, length: limit - position))
                }
            }
            while let cut = next, cut < end {
                if cut >= position {
                    copy(to: cut)
                    position = cut + 1
                }
                next = cuts.next()
            }
            copy(to: end)
            position = end
        }
        let end = NSMaxRange(range)
        if wrapped {
            for table in tables {
                if table.range.location >= end { break }
                guard let original = table.original, NSMaxRange(table.range) > position else { continue }
                if table.range.location > position { append(to: table.range.location, from: text, origin: 0) }
                append(to: min(end, NSMaxRange(table.range)), from: original, origin: table.range.location)
            }
        }
        append(to: end, from: text, origin: 0)
        return result
    }

    override var writablePasteboardTypes: [NSPasteboard.PasteboardType] {
        breaks.isEmpty && !wrapped ? super.writablePasteboardTypes : [.string]
    }

    override func writeSelection(to board: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        guard wrapped || !breaks.isEmpty else { return super.writeSelection(to: board, type: type) }
        guard type == .string else { return false }
        return board.setString(
            selectedRanges.map { original($0.rangeValue) }.joined(separator: "\n"), forType: type)
    }
}
