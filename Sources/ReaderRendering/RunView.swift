import AppKit
import CoreText
import ReaderCore

// Plain paragraphs have stable local rectangles between reflows. Keep only
// geometry and range offsets for recently visited pages, never their text.
struct HighlightCache {
    struct Key: Hashable {
        let range: NSRange
        let width, height: CGFloat
        let matches: [NSRange]
    }
    private var entries = [Key: [NSRect]]()
    private(set) var cost = 0

    subscript(_ key: Key) -> [NSRect]? {
        entries[key]
    }
    mutating func insert(_ rects: [NSRect], for key: Key) {
        let units = key.matches.capacity + rects.capacity
        guard !rects.isEmpty, units <= 1024, entries[key] == nil else { return }
        if cost + units > 8192 || entries.count >= 64 {
            entries.removeAll(keepingCapacity: true)
            cost = 0
        }
        entries[key] = rects
        cost += units
    }
}

final class RunView: Flipped, NSViewToolTipOwner {
    // One bounded TextKit document per run. The reader already manages the
    // viewport, selection and responder chain. Keep AppKit's native caret and
    // word calculations without mounting an additional scrollable text view.
    private let engine: NSTextView = {
        let text = NSTextView(usingTextLayoutManager: true)
        text.isEditable = false
        text.isSelectable = true
        text.allowsUndo = false
        // A read-only NSTextView can still schedule substitutions and
        // language analysis. Configure once, before any document is bound.
        text.enabledTextCheckingTypes = 0
        return text
    }()
    var textLayoutManager: NSTextLayoutManager? { engine.textLayoutManager }
    var textStorage: NSTextStorage? { engine.textStorage }
    var string: String { engine.string }
    var isEditable: Bool { engine.isEditable }
    var isSelectable: Bool { engine.isSelectable }
    var allowsUndo: Bool { engine.allowsUndo }
    var isVerticallyResizable: Bool {
        get { engine.isVerticallyResizable }
        set { engine.isVerticallyResizable = newValue }
    }
    func characterIndexForInsertion(at point: NSPoint) -> Int {
        engine.characterIndexForInsertion(at: point)
    }
    override func setFrameSize(_ newSize: NSSize) {
        if engine.frame.size != newSize { engine.setFrameSize(newSize) }
        super.setFrameSize(newSize)
    }
    override var mouseDownCanMoveWindow: Bool { false }
    override func accessibilityValue() -> Any? {
        if heldFormula || inlineImage != nil, let reader, let document = reader.doc { return document.copy(range) }
        return string
    }

    // Only the reader's view is in the window. AppKit won't register the
    // detached text view's hover regions. Preserve distinct tips even for
    // adjacent links and split a wrapped destination by visual line.
    struct Hint {
        let rect: NSRect
        let offset: Int
        let tag: NSView.ToolTipTag
    }
    private(set) var hints = [Hint]()
    private func registerHints() {
        guard !spans.isEmpty else { return }
        let cache = reusableInk && !RunView.poolSuspended ? reader?.paragraphInk : nil
        if let positions = cache?.hints(for: original, size: bounds.size) {
            hints.reserveCapacity(positions.count)
            for (rect, offset) in positions {
                let tag = addToolTip(rect, owner: self, userData: nil)
                hints.append(Hint(rect: rect, offset: offset, tag: tag))
            }
            window?.invalidateCursorRects(for: self)
            return
        }
        // Markdown spans can overlap (e.g. a footnote and its backing
        // link). Register only the effective attributes after styling.
        original.enumerateAttribute(.toolTip, in: NSRange(location: 0, length: original.length)) {
            value, local, _ in
            guard value != nil else { return }
            let part = NSRange(location: range.location + local.location, length: local.length)
            segments(part) { rect in
                let clipped = rect.intersection(bounds)
                guard !clipped.isEmpty else { return }
                if let last = hints.last, last.offset == local.location, last.rect == clipped { return }
                let tag = addToolTip(clipped, owner: self, userData: nil)
                hints.append(Hint(rect: clipped, offset: local.location, tag: tag))
            }
        }
        cache?.remember(hints, for: original, size: bounds.size)
        if !hints.isEmpty { window?.invalidateCursorRects(for: self) }
    }

    struct LinkRegion {
        let rect: NSRect
        let span: Int
        let tag: NSView.ToolTipTag
    }
    private(set) var linkRegions = [LinkRegion]()
    private var compactLinks = false
    private var reusableInk = false

    // Only coalesce adjacent links with simple separators. Prose and
    // mixed formatting keep their normal text attributes.
    private func directory(_ str: String) -> Bool {
        guard !isCell, spans.count >= 12 else { return false }
        func separator(_ value: unichar) -> Bool {
            switch value {
            case 32, 183, 124, 47, 12289: return true  // space, ·, |, /, 、
            default: return false
            }
        }
        let text = str as NSString
        var end = 0
        for span in spans {
            guard case .link = span.style else { return false }
            let r = NSIntersectionRange(span.range, range)
            let start = r.location - range.location
            guard r.length > 0 && start >= end else { return false }
            for i in end..<start where !separator(text.character(at: i)) { return false }
            end = start + r.length
        }
        for i in end..<text.length where !separator(text.character(at: i)) {
            return false
        }
        return true
    }

    private static func simpleScalar(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 32...126, 183, 12289, 0x4E00...0x9FFF: return true
        default: return false
        }
    }

    // TextKit's per-range segment enumeration is expensive in a directory
    // with a hundred short links per tile. For one simple left-to-right
    // paragraph the line fragments already have exact insertion coordinates.
    private func simpleLines(_ str: String) -> [NSTextLineFragment] {
        guard
            str.unicodeScalars.allSatisfy(Self.simpleScalar), let manager = textLayoutManager,
            let fragment = manager.textLayoutFragment(for: manager.documentRange.location),
            fragment.layoutFragmentFrame.origin == .zero
        else { return [] }
        let lines = fragment.textLineFragments
        guard let last = lines.last, NSMaxRange(last.characterRange) == range.length else { return [] }
        return lines
    }

    private func registerLinks(_ str: String) {
        let lines = simpleLines(str)
        var lineIndex = 0
        linkRegions.reserveCapacity(spans.count)
        func add(_ rect: NSRect, index: Int) {
            guard !rect.isEmpty else { return }
            let tag = addToolTip(rect, owner: self, userData: nil)
            linkRegions.append(LinkRegion(rect: rect, span: index, tag: tag))
        }
        for (index, span) in spans.enumerated() {
            let part = NSIntersectionRange(span.range, range)
            let start = part.location - range.location
            let end = start + part.length
            while lineIndex < lines.count && NSMaxRange(lines[lineIndex].characterRange) <= start {
                lineIndex += 1
            }
            if lineIndex < lines.count {
                let line = lines[lineIndex]
                if line.characterRange.location <= start && end < NSMaxRange(line.characterRange) {
                    let left = line.locationForCharacter(at: start).x
                    let right = line.locationForCharacter(at: end).x
                    if right > left {
                        let box = line.typographicBounds
                        add(
                            NSRect(x: box.minX + left, y: box.minY, width: right - left, height: box.height),
                            index: index)
                        continue
                    }
                }
            }
            segments(part) { add($0, index: index) }
        }
        window?.invalidateCursorRects(for: self)
    }

    // Track a whole mounted run once, even for a directory containing
    // hundreds of links. AppKit's automatic tooltip delay can be disabled.
    private var linkTracking: NSTrackingArea?

    private func registerLinkTracking() {
        guard linkTracking == nil, spans.contains(where: {
            if case .link = $0.style { return true }
            return false
        }) else { return }
        let area = NSTrackingArea(rect: .zero, options: [.inVisibleRect, .activeInKeyWindow,
            .mouseEnteredAndExited, .mouseMoved], owner: self, userInfo: nil)
        linkTracking = area
        addTrackingArea(area)
    }

    override func mouseEntered(with event: NSEvent) { mouseMoved(with: event) }
    override func mouseExited(with event: NSEvent) { hideLinkHint() }
    override func viewWillMove(toWindow newWindow: NSWindow?) {
        hideLinkHint()
        super.viewWillMove(toWindow: newWindow)
    }
    private func hideLinkHint() {
        if reader?.linkHover?.run === self { reader?.linkHover?.dismiss() }
    }

    override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let reader, !reader.interacting, !reader.model.source, visibleRect.contains(point),
            let rect = linkRegions.first(where: { $0.rect.contains(point) })?.rect
                ?? hints.first(where: { $0.rect.contains(point) })?.rect,
            let span = interactiveSpan(at: point), case .link(let path) = span.style
        else { hideLinkHint(); return }
        if let current = reader.linkHover, current.run === self, current.target == span.range {
            current.anchor = rect
            return
        }
        reader.linkHover?.dismiss()
        reader.linkHover = LinkHover(run: self, anchor: rect, target: span.range) { run in
            run.linkHint(span, path)
        }
    }

    func view(
        _ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint,
        userData data: UnsafeMutableRawPointer?
    ) -> String {
        if reader?.linkHover?.run === self { return "" }
        if let hint = hints.first(where: { $0.tag == tag }) {
            if let span = interactiveSpan(at: point), case .link(let path) = span.style {
                return linkHint(span, path)
            }
            return original.attribute(.toolTip, at: hint.offset, effectiveRange: nil) as? String ?? ""
        }
        guard let region = linkRegions.first(where: { $0.tag == tag }),
            case .link(let path) = spans[region.span].style
        else { return "" }
        return linkHint(spans[region.span], path)
    }

    // Build only the hovered label. Neither laying out nor hovering a link
    // should query Launch Services or access the target file.
    private func linkHint(_ span: Span, _ path: String) -> String {
        let address = Paths.linkPreview(path)
        guard let doc = reader?.doc, span.range.length > 0, span.range.length <= 256 else { return address }
        let text = doc.copy(span.range)
        guard !text.isEmpty, !text.utf8.elementsEqual(path.utf8) else { return address }
        return Paths.linkPreview(text, limit: 96) + "\n→ " + address
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .iBeam)
        for hint in hints {
            if let cursor = original.attribute(.cursor, at: hint.offset, effectiveRange: nil) as? NSCursor {
                addCursorRect(hint.rect, cursor: cursor)
            }
        }
        for region in linkRegions {
            addCursorRect(region.rect, cursor: .pointingHand)
        }
    }

    // Recreating an entire URL on each visible fragment is particularly
    // expensive for auto-links and embedded resources. Never truncate the
    // document span or the actual destination used for navigation.
    private static func tooltip(_ path: String) -> String {
        guard path.utf8.count > 1024 else { return path }
        return String(path.unicodeScalars.prefix(240)) + "…"
    }
    // Keep a bounded pool: repeatedly constructing TextKit 2 surfaces otherwise
    // leaves a long tail of AppKit viewport backing views on macOS 27.
    static var poolSuspended = false
    private static var pool = [RunView]()
    // A rebuild can replace every surface at once. Under pressure a burst of
    // jumps may run before AppKit releases the previous TextKit allocations.
    // Hand off at most 16 empty, attachment-free surfaces until the main queue
    // next drains. Ordinary layout still drops its spares immediately.
    private static var layoutDepth = 0
    private static var handoffScheduled = false
    static func beginLayout() { layoutDepth += 1 }
    static func endLayout(jump: Bool = false) {
        layoutDepth -= 1
        guard layoutDepth == 0, poolSuspended else { return }
        guard jump else { return purge() }
        pool.removeAll { $0.heldFormula }
        if pool.count > 16 { pool.removeFirst(pool.count - 16) }
        guard !pool.isEmpty, !handoffScheduled else { return }
        handoffScheduled = true
        DispatchQueue.main.async {
            handoffScheduled = false
            if poolSuspended { purge() }
        }
    }
    static var pooledCount: Int { pool.count }
    private var generation = 0
    private var highlight: Syntax.Request?
    deinit { highlight?.cancel() }
    private var paintedSelection = NSRange()
    private var paintedMatches = [NSRange]()
    private var paintedCurrent = NSRange()
    private var overlay = false
    private final class Glyphs: Flipped {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func draw(_ dirtyRect: NSRect) {
            (superview as? RunView)?.drawGlyphs(dirtyRect)
        }
    }

    // Drawing a translucent rectangle and glyphs in the same view can turn
    // every visible text fragment into a full-size bitmap during a jump.
    // Keep these paths independent of TextKit's glyph backing.
    private final class Marks: Flipped {
        let selection: Bool
        private var shapes = [CAShapeLayer]()
        init(frame: NSRect, selection: Bool) {
            self.selection = selection
            super.init(frame: frame)
            setAccessibilityElement(false)
            autoresizingMask = [.width, .height]
            wantsLayer = true
        }
        required init?(coder: NSCoder) { fatalError() }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override var wantsUpdateLayer: Bool { true }
        override func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            needsDisplay = true
        }
        override func updateLayer() {
            guard let run = superview as? RunView, let layer else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            var i = 0
            run.paintMarks(selection: selection) { color, rectangles in
                if rectangles.isEmpty { return }
                if i == shapes.count {
                    let shape = CAShapeLayer()
                    shapes.append(shape)
                }
                let shape = shapes[i]
                if shape.superlayer !== layer { layer.addSublayer(shape) }
                shape.frame = bounds
                let path = CGMutablePath()
                path.addRects(rectangles)
                shape.path = path
                shape.fillColor = color.cgColor
                i += 1
            }
            while shapes.count > i { shapes.removeLast().removeFromSuperlayer() }
            CATransaction.commit()
        }
        // Bitmap capture and print contexts also need vector marks when
        // AppKit draws the view hierarchy without compositing its layers.
        override func draw(_ dirtyRect: NSRect) {
            guard let run = superview as? RunView else { return }
            run.paintMarks(selection: selection) { color, rectangles in
                color.setFill()
                for rect in rectangles where rect.intersects(dirtyRect) { rect.fill() }
            }
        }
    }
    weak var jumpInk: NSView?
    private var ink: Marks?
    var canRetainSelectionInk: Bool { ink != nil && !heldFormula && inlineImage == nil && spans.count <= 16 }
    private var underlay: Marks?
    private var glyphs: Glyphs?
    private var floatingSelection = false
    private func refreshInk(updateSearch: Bool = true) {
        if overlay {
            if underlay == nil {
                let background = Marks(frame: bounds, selection: false)
                let text = Glyphs(frame: bounds)
                text.autoresizingMask = [.width, .height]
                text.setAccessibilityElement(false)
                addSubview(background, positioned: .below, relativeTo: nil)
                addSubview(text, positioned: .above, relativeTo: background)
                underlay = background
                glyphs = text
                needsDisplay = true
            }
            if updateSearch { underlay?.needsDisplay = true }
        } else if let background = underlay {
            background.removeFromSuperview()
            glyphs?.removeFromSuperview()
            glyphs = nil
            underlay = nil
            needsDisplay = true
        }
        guard floatingSelection else {
            ink?.removeFromSuperview()
            ink = nil
            return
        }
        if ink == nil {
            let view = Marks(frame: bounds, selection: true)
            view.layer?.zPosition = 1
            addSubview(view, positioned: .above, relativeTo: nil)
            ink = view
        }
        ink?.needsDisplay = true
    }
    private var highlightRects: [NSRect]?
    static func acquire() -> RunView { pool.popLast() ?? RunView(frame: .zero) }
    // Even after the storage has been cleared, a detached TextKit stack
    // can keep the backing surfaces from its last attachment layout.
    private var heldFormula = false
    static func trim() {
        let limit = pool.contains(where: { $0.heldFormula }) ? 64 : 32
        for view in pool where view.heldFormula {
            guard let manager = view.textLayoutManager, let storage = view.textStorage else { continue }
            // A zero-length replacement may not create a new layout fragment.
            // Lay out one blank character, then leave the pooled view empty.
            storage.setAttributedString(NSAttributedString(string: " "))
            manager.ensureLayout(for: manager.documentRange)
            storage.setAttributedString(NSAttributedString())
        }
        if pool.count > limit { pool.removeFirst(pool.count - limit) }
    }
    static func purge() { pool.removeAll() }

    // Invalidate while the outgoing document range is still addressable.
    // Emptying or replacing the storage first can leave older fragments and
    // their shaped glyphs alive for the entire lifetime of a recycled view.
    private func discardLayout() {
        if let manager = textLayoutManager {
            manager.invalidateLayout(for: manager.documentRange)
        }
    }
    private func reset(keepColumns: Bool = false) {
        hideLinkHint()
        if let linkTracking {
            removeTrackingArea(linkTracking)
            self.linkTracking = nil
        }
        discardLayout()
        if isHidden { isHidden = false }
        inlineImage = nil
        jumpInk?.removeFromSuperview()
        compactLinks = false
        reusableInk = false
        if !hints.isEmpty {
            for hint in hints { removeToolTip(hint.tag) }
            hints.removeAll()
            window?.invalidateCursorRects(for: self)
        }
        if !linkRegions.isEmpty {
            for region in linkRegions { removeToolTip(region.tag) }
            linkRegions.removeAll()
            window?.invalidateCursorRects(for: self)
        }
        highlight?.cancel()
        highlight = nil
        generation &+= 1
        overlay = false
        floatingSelection = false
        refreshInk()
        highlightRects = nil
        paintedSelection = NSRange()
        paintedMatches = []
        paintedCurrent = NSRange()
        reader = nil
        spans = []
        if !keepColumns {
            columns = []
            stops = []
            firstIndent = 0
        }
        menuCell = nil
        original = NSAttributedString()
        setAccessibilityLabel(nil)
        setAccessibilityCustomActions(nil)
    }
    func recycle() {
        removeFromSuperview()
        reset()
        textStorage?.setAttributedString(original)
        if (!Self.poolSuspended || Self.layoutDepth > 0) && Self.pool.count < RenderLimits.recycledViews { Self.pool.append(self) }
    }
    weak var reader: ReadingView?
    var range = NSRange()
    var block = -1
    var isCell = false
    var columns = [NSRange]()
    private var menuCell: NSRange?
    private var rowIndex = 0
    func cellRange(at position: Int) -> NSRange? {
        if !columns.isEmpty { return columns[columns.floorIndex(position) { $0.location }] }
        return isCell ? range : nil
    }
    var firstIndent: CGFloat = 0
    var stops = [NSTextTab]()
    var original = NSAttributedString()
    var spans = [Span]()
    // A recycled surface can keep its actual TextKit layout on repeated
    // lines. Compare literal code units and complete links, since canonical
    // equality could transfer the wrong URL or shift a selection.
    func moveIdenticalText(to next: NSRange, spans proposed: [Span]) -> Bool {
        guard let reader, !reader.interacting, reader.matches.isEmpty, reader.selection.length == 0,
            paintedSelection.length == 0, paintedMatches.isEmpty, !floatingSelection, !overlay,
            range.length == next.length, spans.count == proposed.count
        else { return false }
        var math = false
        let delta = next.location - range.location
        for (old, new) in zip(spans, proposed) {
            guard old.range.location + delta == new.range.location, old.range.length == new.range.length,
                old.range.location >= range.location, NSMaxRange(old.range) <= NSMaxRange(range)
            else { return false }
            switch (old.style, new.style) {
            case (.footnote(let a, let x), .footnote(let b, let y)):
                guard a == b, x == y else { return false }
            case (.link(let a), .link(let b)):
                guard a.utf8.count <= 8192, a.utf8.elementsEqual(b.utf8) else { return false }
            case (.math(let a), .math(let b)):
                guard a.utf8.elementsEqual(b.utf8) else { return false }
                math = true
            case (.strong, .strong), (.italic, .italic), (.mono, .mono), (.strike, .strike),
                (.superscript, .superscript), (.subscriptText, .subscriptText), (.marker, .marker):
                break
            default: return false
            }
        }
        // TextKit substitutes U+FFFC for each formula. Compare the original
        // logical ranges after checking the corresponding TeX byte for byte.
        let prior = math ? reader.model.text.substring(with: range) : original.string
        guard reader.model.text.compare(prior, options: .literal, range: next) == .orderedSame else {
            return false
        }
        hideLinkHint()
        jumpInk?.removeFromSuperview()
        range = next
        spans = proposed
        menuCell = nil
        return true
    }
    // A second paragraph in a loose list has no marker of its own. Look
    // through nearby child items, but keep navigation to deep runs bounded.
    private func listMarker(_ reader: ReadingView, depth: Int) -> NSRange? {
        for i in stride(from: block, through: max(0, block - 32), by: -1) {
            let candidate = reader.doc.blocks[i]
            guard case .list(let level) = candidate.kind, level >= depth else { return nil }
            if level == depth, let span = candidate.spans.first, case .marker = span.style { return span.range }
        }
        return nil
    }

    func configure(
        _ reader: ReadingView, _ piece: Piece, _ range: NSRange, _ width: CGFloat, _ align: Int? = nil,
        keepColumns: Bool = false, groupStart: Int? = nil
    ) {
        needsDisplay = true
        let replacing = self.reader != nil
        if replacing { reset(keepColumns: keepColumns) }
        self.reader = reader
        self.range = range
        block = piece.block
        rowIndex = piece.row
        isCell = align != nil
        let theme = reader.style
        if !replacing {
            setAccessibilityElement(true)
            setAccessibilityRole(.staticText)
            // Match the native text viewport. Without this boundary a view
            // can paint the previous line of a split paragraph and allocate
            // a backing surface beyond its visible text.
            clipsToBounds = true
            engine.drawsBackground = false
            engine.textContainerInset = .zero
            engine.isHorizontallyResizable = false
            isVerticallyResizable = true
            engine.textContainer?.lineFragmentPadding = 0
            engine.textContainer?.widthTracksTextView = true
            setFrameSize(NSSize(width: width, height: 2))
        } else if frame.width != width {
            setFrameSize(NSSize(width: width, height: frame.height))
        }
        let str = reader.model.text.substring(with: range)
        let p = NSMutableParagraphStyle()
        var font = theme.normal
        var color = theme.ink
        var code = false
        var language = ""
        let kind = block == -1 ? Kind.code("") : reader.doc.blocks[block].kind
        switch kind {
        case .heading(let n):
            font = .systemFont(
                ofSize: theme.size * [2, 1.6, 1.33, 1.15, 1, 0.94][n - 1], weight: n <= 2 ? .bold : .semibold)
            setAccessibilityLabel(theme.label("标题", "Heading") + " \(n) · " + str)
        case .code(let lang):
            font = theme.mono
            code = true
            language = lang
        case .summary:
            font = .systemFont(ofSize: theme.size, weight: .medium)
            color = theme.green
        case .quote: color = theme.ink.withAlphaComponent(0.86)
        case .list(let depth):
            // The marker is part of the logical text, even when this tile
            // starts midway through a single long item. Use its actual glyph
            // advance including the space, with room left for wrapped text.
            if let marker = listMarker(reader, depth: depth) {
                let label = NSAttributedString(
                    string: reader.model.text.substring(with: marker), attributes: [.font: font])
                let line = CTLineCreateWithAttributedString(label)
                p.headIndent = min(width * 0.4, CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil)))
                if range.location > marker.location { p.firstLineHeadIndent = p.headIndent }
            } else {
                p.headIndent = min(width * 0.4, theme.size * 1.2)
                p.firstLineHeadIndent = p.headIndent
            }
        case .table:
            font = .systemFont(ofSize: theme.size * 0.91, weight: piece.row == 0 ? .semibold : .regular)
            p.alignment = align == 2 ? .right : align == 1 ? .center : .left
            setAccessibilityLabel(theme.label("表格，第", "Table, row ") + "\(piece.row+1) · " + str)
        default: break
        }
        if !stops.isEmpty {
            p.tabStops = stops
            p.firstLineHeadIndent = firstIndent
        }
        p.lineSpacing = max(1, (theme.spacing - 1.25) * font.pointSize)
        p.lineBreakMode = code ? .byCharWrapping : .byWordWrapping
        let s = NSMutableAttributedString(
            string: str, attributes: [.font: font, .paragraphStyle: p, .foregroundColor: color])
        // TextKit starts a new paragraph at a hard break, but the Markdown
        // item has just one marker. Align the rest with the first word.
        if case .list = kind, p.firstLineHeadIndent != p.headIndent {
            let next = NSMaxRange((str as NSString).paragraphRange(for: NSRange(location: 0, length: 0)))
            if next < s.length {
                let continuation = p.mutableCopy() as! NSMutableParagraphStyle
                continuation.firstLineHeadIndent = p.headIndent
                s.addAttribute(.paragraphStyle, value: continuation, range: NSRange(location: next, length: s.length - next))
            }
        }
        var hasFormula = false, largeFormula = false
        if block >= 0 {
            spans = reader.doc.blocks[block].visibleSpans(in: range)
            compactLinks = directory(str)
            let denseNotes =
                spans.count >= 24
                && spans.allSatisfy {
                    if case .footnote = $0.style { return true }
                    return false
                }
            if case .paragraph = kind, !compactLinks, range.length <= 520, spans.count >= 8 {
                var interactive = false
                let eligible = spans.allSatisfy { span in
                    switch span.style {
                    case .footnote, .link: interactive = true
                    case .mono, .strong, .italic, .strike: break
                    default: return false
                    }
                    return true
                }
                reusableInk = eligible && interactive && (denseNotes || spans.count <= 128)
            }
            if compactLinks || denseNotes {
                // A numbered Chinese directory can otherwise create hundreds
                // of alternating system and fallback runs on every page.
                if case .paragraph = kind, theme.font.isEmpty,
                    str.unicodeScalars.contains(where: { (0x4E00...0x9FFF).contains($0.value) }),
                    str.unicodeScalars.allSatisfy(Self.simpleScalar)
                {
                    let chinese =
                        CTFontCreateForString(font, "中" as CFString, CFRange(location: 0, length: 1)) as NSFont
                    if chinese.fontName.contains("PingFang") {
                        s.addAttribute(.font, value: chinese, range: NSRange(location: 0, length: s.length))
                    }
                }
                if compactLinks {
                    s.addAttribute(
                        .foregroundColor, value: theme.green, range: NSRange(location: 0, length: s.length))
                }
            }
            var missing: [NSRange] = []
            for span in spans where !compactLinks {
                var r = NSIntersectionRange(span.range, range)
                r.location -= range.location
                switch span.style {
                case .strong, .italic:
                    let trait: NSFontTraitMask
                    if case .strong = span.style { trait = .boldFontMask } else { trait = .italicFontMask }
                    s.enumerateAttribute(.font, in: r) { value, part, _ in
                        let old = (value as? NSFont) ?? font
                        let f = NSFontManager.shared.convert(old, toHaveTrait: trait)
                        s.addAttribute(.font, value: f, range: part)
                        if trait == .italicFontMask && old == f {
                            s.addAttribute(.obliqueness, value: 0.16, range: part)
                        }
                    }
                case .strike: s.addAttribute(.strikethroughStyle, value: 1, range: r)
                case .mono:
                    s.addAttributes(
                        [
                            .font: theme.mono,
                            .foregroundColor: theme.dark
                                ? NSColor.systemPink.blended(withFraction: 0.45, of: .white)!
                                : NSColor(srgbRed: 0.62, green: 0.18, blue: 0.3, alpha: 1),
                            .backgroundColor: theme.tint,
                        ], range: r)
                case .footnote(let n, let definition):
                    var attributes: [NSAttributedString.Key: Any] = [
                        .foregroundColor: theme.green, .underlineStyle: 1, .cursor: NSCursor.pointingHand,
                        .toolTip: theme.footnoteLabel(n, definition),
                    ]
                    if !definition {
                        attributes[.baselineOffset] = theme.size * 0.35
                        attributes[.font] = NSFont.systemFont(ofSize: theme.size * 0.75)
                    }
                    s.addAttributes(attributes, range: r)
                case .link(let path):
                    s.addAttributes(
                        [
                            .foregroundColor: theme.green, .underlineStyle: 1, .cursor: NSCursor.pointingHand,
                            .toolTip: Self.tooltip(path),
                        ], range: r)
                case .image(let path):
                    s.addAttributes([.foregroundColor: theme.green, .toolTip: Self.tooltip(path)], range: r)
                case .superscript, .subscriptText:
                    var up = false
                    if case .superscript = span.style { up = true }
                    s.addAttributes(
                        [
                            .baselineOffset: theme.size * (up ? 0.35 : -0.2),
                            .font: NSFont.systemFont(ofSize: theme.size * 0.75),
                        ], range: r)
                case .marker: s.addAttribute(.foregroundColor, value: theme.green, range: r)
                case .math(let tex):
                    let display: Bool
                    if case .formula = kind { display = true } else { display = false }
                    if let result = Resources.shared.formula(tex, theme, display) {
                        let a = NSTextAttachment()
                        let size = result.image.size
                        let scale = min(1, (width - 2) / size.width)
                        a.image = result.image
                        a.bounds = NSRect(
                            x: 0, y: -result.descent * scale, width: size.width * scale,
                            height: size.height * scale)
                        s.replaceCharacters(in: r, with: NSAttributedString(attachment: a))
                        let cursor: NSCursor
                        if #available(macOS 15, *) { cursor = .zoomIn } else { cursor = .pointingHand }
                        s.addAttributes([.cursor: cursor, .toolTip: theme.label("放大公式", "Zoom formula")
                            + "\n" + Resources.formulaText(tex)], range: r)
                    } else {
                        // Keep one UTF-16 unit for the semantic object, including in table cells.
                        missing.append(r)
                        s.replaceCharacters(in: r, with: "⚠")
                        s.addAttribute(.foregroundColor, value: theme.warningInk, range: r)
                        s.addAttribute(.toolTip, value: Resources.formulaText(tex), range: r)
                    }
                    if tex.utf8.count >= Resources.formulaLimit { largeFormula = true }
                    hasFormula = true
                }
            }
            if missing.count > 1 && !isCell {
                for (index, r) in missing.enumerated() {
                    s.replaceCharacters(in: r, with: SourceNotice.marker(index))
                }
            }
        }
        // TextKit aligns subsequent cells at tab stops. The first rendered
        // cell has no preceding tab, so account for its actual styled width.
        if keepColumns, let first = columns.firstIndex(where: { $0.location == range.location }),
            columns[first].length > 0,
            groupStart != nil
                || spans.contains(where: { NSIntersectionRange($0.range, columns[first]).length > 0 }),
            case .table(let grid) = kind, grid.align[groupStart ?? first] != 0
        {
            let geometry = reader.columns(for: block, grid: grid)
            let leading = NSMutableAttributedString(
                attributedString: s.attributedSubstring(from: NSRange(location: 0, length: columns[first].length))
            )
            leading.removeAttribute(.paragraphStyle, range: NSRange(location: 0, length: leading.length))
            let col = groupStart ?? first
            let available = geometry.widths[col] - 24
            firstIndent =
                (groupStart == nil ? geometry.origins[col] : 0) + max(0, available - leading.size().width)
                * (grid.align[col] == 2 ? 1 : 0.5)
            let adjusted = p.mutableCopy() as! NSMutableParagraphStyle
            adjusted.firstLineHeadIndent = firstIndent
            s.addAttribute(.paragraphStyle, value: adjusted, range: NSRange(location: 0, length: s.length))
        }
        heldFormula = hasFormula
        if hasFormula {
            // An inline formula is represented by one attachment in TextKit.
            // Keep surrounding words. The document element also provides
            // actions to copy or navigate to a large formula in full.
            let label: String
            if largeFormula {
                let summary = NSMutableString(string: str)
                for span in spans.reversed() where NSLocationInRange(span.range.location, range) {
                    if case .math(let tex) = span.style {
                        let local = NSRange(location: span.range.location - range.location, length: 1)
                        summary.replaceCharacters(in: local, with: Resources.formulaText(tex))
                    }
                }
                label = summary as String
            } else {
                label = reader.doc.copy(range)
            }
            switch kind {
            case .heading(let n): setAccessibilityLabel(theme.label("标题", "Heading") + " \(n) · " + label)
            case .table: setAccessibilityLabel(theme.label("表格，第", "Table, row ") + "\(piece.row+1) · " + label)
            default: setAccessibilityLabel(label)
            }
        }
        let actions = spans.enumerated().compactMap { index, span -> NSAccessibilityCustomAction? in
            if case .footnote(let n, let definition) = span.style {
                return NSAccessibilityCustomAction(name: theme.footnoteLabel(n, definition)) { [weak self] in
                    // A repeated paragraph can reuse this view at a different logical offset.
                    guard let self, self.spans.indices.contains(index),
                        case .footnote(let current, let back) = self.spans[index].style,
                        current == n, back == definition
                    else { return false }
                    return self.reader?.activateLink(self.spans[index]) ?? false
                }
            }
            guard case .link(let target) = span.style else { return nil }
            let label: String
            if span.range.length > 256 {
                let last = reader.doc.body.character(at: span.range.location + 239)
                let prefix = NSRange(
                    location: span.range.location, length: (0xD800...0xDBFF).contains(last) ? 239 : 240)
                label = reader.doc.body.substring(with: prefix) + "…"
            } else {
                label = Self.tooltip(reader.doc.copy(span.range))
            }
            return NSAccessibilityCustomAction(name: theme.label("打开链接 ", "Open link ") + label) {
                [weak reader] in
                reader?.onLink?(target)
                return reader != nil
            }
        }
        setAccessibilityCustomActions(actions)
        original = s
        // New tiles already know the search and selection. Include both
        // before measuring to avoid laying out every fragment twice.
        if !reader.matches.isEmpty || reader.selection.length > 0 {
            decorate(reader, force: true)
        } else {
            textStorage?.setAttributedString(s)
        }
        if let manager = textLayoutManager { manager.ensureLayout(for: manager.documentRange) }
        measure(width: width, fontSize: font.pointSize)
        if compactLinks { registerLinks(str) } else { registerHints() }
        registerLinkTracking()
        if code && block >= 0, !reader.model.plainCode.contains(block), let lang = CodeLanguage(label: language) {
            let token = generation
            let start = range.location - reader.doc.blocks[block].range.location
            let stop = start + range.length
            highlight = Syntax.highlight(reader.doc, block: block, language: lang) { [weak self] tokens in
                guard let self, token == self.generation, self.reader != nil, let storage = self.textStorage
                else { return }
                self.highlight = nil
                var index = tokens.floorIndex(start) { $0.lower }
                if index < tokens.count && tokens[index].upper <= start { index += 1 }
                guard index < tokens.count, tokens[index].lower < stop else { return }
                autoreleasepool {
                    let colored = NSMutableAttributedString(attributedString: self.original)
                    // The first uncolored pass can still own line fragments
                    // when the asynchronous token pass replaces attributes.
                    self.discardLayout()
                    storage.beginEditing()
                    colored.beginEditing()
                    while index < tokens.count && tokens[index].lower < stop {
                        let item = tokens[index]
                        let a = max(start, item.lower)
                        let b = min(stop, item.upper)
                        if b > a {
                            let color = item.role.color(dark: theme.dark)
                            let r = NSRange(location: a - start, length: b - a)
                            colored.addAttribute(.foregroundColor, value: color, range: r)
                            storage.addAttribute(.foregroundColor, value: color, range: r)
                        }
                        index += 1
                    }
                    colored.endEditing()
                    self.original = colored
                    storage.endEditing()
                    self.needsDisplay = true
                    self.glyphs?.needsDisplay = true
                    if let manager = self.textLayoutManager { manager.ensureLayout(for: manager.documentRange) }
                }
            }
        }
    }
    private(set) var inlineImage: NSRange?

    // Keep every UTF-16 coordinate after the alt text stable. Only the
    // layout string contains an attachment and zero-width continuation
    // characters. Selection, copy and accessibility read the snapshot.
    func embedIcon(_ image: NSImage, size: NSSize, at label: NSRange, reader: ReadingView) {
        let local = NSRange(location: label.location - range.location, length: label.length)
        let content = NSMutableAttributedString(attributedString: original)
        let attachment = NSTextAttachment()
        attachment.image = image
        attachment.bounds = NSRect(x: 0, y: -size.height * 0.18, width: size.width, height: size.height)
        content.replaceCharacters(in: local, with: "\u{fffc}" + String(repeating: "\u{2060}", count: local.length - 1))
        content.addAttribute(.attachment, value: attachment, range: NSRange(location: local.location, length: 1))
        original = content
        inlineImage = label
        for hint in hints { removeToolTip(hint.tag) }
        hints.removeAll()
        decorate(reader, force: true)
        measure(width: frame.width, fontSize: reader.style.size)
        registerHints()
    }

    private func measure(width: CGFloat, fontSize: CGFloat) {
        if let manager = textLayoutManager {
            var measured: CGFloat = 0
            manager.enumerateTextLayoutFragments(from: manager.documentRange.location, options: [.ensuresLayout])
            { fragment in
                measured = max(measured, fragment.layoutFragmentFrame.maxY)
                return true
            }
            measured = ceil(measured)
            let size = NSSize(width: width, height: max(measured, ceil(fontSize * 1.25)))
            if size != frame.size { setFrameSize(size) }
        }
    }
    func replaceRow(_ reader: ReadingView, piece: Piece, range: NSRange) {
        rowIndex = piece.row
        menuCell = nil
        let label = reader.style.label("表格，第", "Table, row ") + "\(piece.row+1) · "
        setAccessibilityLabel(label + reader.model.text.substring(with: piece.range))
        shiftColumns(reader, to: range)
        measure(width: frame.width, fontSize: reader.style.size * 0.91)
    }
    // A window shift never changes the font or the physical row geometry.
    // Preserve the view, native field metadata and full-row accessibility label.
    func shiftColumns(_ reader: ReadingView, to next: NSRange) {
        let p = NSMutableParagraphStyle()
        p.alignment = .left
        p.tabStops = stops
        p.firstLineHeadIndent = firstIndent
        let font = NSFont.systemFont(ofSize: reader.style.size * 0.91)
        p.lineSpacing = max(1, (reader.style.spacing - 1.25) * font.pointSize)
        hideLinkHint()
        jumpInk?.removeFromSuperview()
        range = next
        original = NSAttributedString(
            string: reader.model.text.substring(with: next),
            attributes: [
                .font: font, .paragraphStyle: p, .foregroundColor: reader.style.ink,
            ])
        decorate(reader, force: true)
    }
    func decorate(_ reader: ReadingView, force: Bool = false, onlySelection: Bool = false) {
        let selected = NSIntersectionRange(range, reader.selection)
        if onlySelection && selected == paintedSelection { return }
        var highlights = onlySelection ? paintedMatches : [NSRange]()
        var current = onlySelection ? paintedCurrent : NSRange()
        if !onlySelection {
            var n = reader.matches.floorIndex(range.location) { $0.location }
            while n < reader.matches.count, reader.matches[n].location < NSMaxRange(range) {
                let overlap = NSIntersectionRange(reader.matches[n], range)
                if overlap.length > 0 {
                    if n == reader.current { current = overlap }
                    if let previous = highlights.last, NSMaxRange(previous) == overlap.location {
                        highlights[highlights.count - 1].length += overlap.length
                    } else {
                        highlights.append(overlap)
                    }
                }
                n += 1
            }
        }
        // A moving drag endpoint should not relayout every other line in the viewport.
        guard force || selected != paintedSelection || highlights != paintedMatches || current != paintedCurrent
        else { return }
        let hadInlineSelection = !overlay && !floatingSelection && paintedSelection.length > 0
        let hadAttributes = (!overlay && !paintedMatches.isEmpty) || hadInlineSelection
        let hadUnderlay = overlay && !floatingSelection && paintedSelection.length > 0
        // Keep document-wide selections out of every visible text storage.
        floatingSelection = selected.length > 0 && (reader.interacting || reader.selection.length > 4096)
        // A live endpoint must leave search backgrounds intact. Reinstalling
        // a whole attributed fragment would invalidate all lines at reversal.
        if !force && !hadInlineSelection && !hadUnderlay && (floatingSelection || selected.length == 0)
            && highlights == paintedMatches && current == paintedCurrent
        {
            paintedSelection = selected
            refreshInk(updateSearch: false)
            return
        }
        defer { refreshInk() }
        // Replacing a long mixed-script paragraph for each match forces
        // TextKit to shape every line again. Keep its glyphs and paint the
        // search rectangles separately. Preserve inline styles and cells.
        let layeredMinimum = !isCell && range.length >= 192 ? 3 : (reader.interacting ? 8 : 16)
        if compactLinks {
            // Keep pointer regions and underlines stable during selection.
            overlay = !highlights.isEmpty || selected.length > 0
        } else if spans.isEmpty {
            overlay = highlights.count >= layeredMinimum
        } else {
            // The original background of an inline code span or attachment
            // can cover a highlight drawn under the text. Keep the attributed
            // path when the query overlaps one or a static selection is
            // active. A moving endpoint has a separate layer above the text.
            overlay =
                !isCell && range.length >= 192 && highlights.count >= layeredMinimum
                && (selected.length == 0 || floatingSelection) && canPaintUnderText(highlights)
        }
        if force || !overlay || highlights != paintedMatches { highlightRects = nil }
        paintedSelection = selected
        paintedMatches = highlights
        paintedCurrent = current
        if overlay {
            if force || hadAttributes { install(original) }
            return
        }
        if highlights.isEmpty && (selected.length == 0 || floatingSelection) {
            if force || hadAttributes { install(original) }
            return
        }
        let copy = NSMutableAttributedString(attributedString: original)
        copy.beginEditing()
        func fill(_ r: NSRange, _ color: NSColor) {
            guard r.length > 0 else { return }
            let r = includingIcon(r)
            copy.addAttribute(
                .backgroundColor, value: color,
                range: NSRange(location: r.location - range.location, length: r.length))
        }
        let yellow = NSColor.systemYellow.withAlphaComponent(0.38)
        for h in highlights { fill(h, yellow) }
        fill(current, .systemOrange.withAlphaComponent(0.65))
        if !floatingSelection { fill(selected, NSColor.selectedTextBackgroundColor) }
        copy.endEditing()
        install(copy)
    }
    private func canPaintUnderText(_ matches: [NSRange]) -> Bool {
        for span in spans {
            switch span.style {
            case .mono, .math, .image:
                let index = matches.floorIndex(NSMaxRange(span.range) - 1) { $0.location }
                if NSIntersectionRange(matches[index], span.range).length > 0 { return false }
            default: continue
            }
        }
        return true
    }
    private func install(_ content: NSAttributedString) {
        needsDisplay = true
        glyphs?.needsDisplay = true
        discardLayout()
        textStorage?.setAttributedString(content)
        // Replacing the attributed storage invalidates cached geometry. Never
        // scroll to the provisional line estimates TextKit supplies meanwhile.
        if let manager = textLayoutManager { manager.ensureLayout(for: manager.documentRange) }
    }
    private func includingIcon(_ match: NSRange) -> NSRange {
        guard let inlineImage, NSIntersectionRange(inlineImage, match).length > 0 else { return match }
        return NSUnionRange(inlineImage, match)
    }
    func segments(_ match: NSRange, _ body: (NSRect) -> Void) {
        let match = includingIcon(match)
        guard let layout = textLayoutManager, match.length > 0,
            let a = layout.location(
                layout.documentRange.location, offsetBy: match.location - range.location),
            let b = layout.location(a, offsetBy: match.length),
            let segment = NSTextRange(location: a, end: b)
        else { return }
        layout.enumerateTextSegments(in: segment, type: .standard, options: [.rangeNotRequired]) {
            _, frame, _, _ in
            body(frame)
            return true
        }
    }
    private func paintMarks(selection: Bool, _ draw: (NSColor, [NSRect]) -> Void) {
        func boxes(_ r: NSRange) -> [NSRect] {
            var result = [NSRect]()
            segments(r) { result.append($0) }
            return result
        }
        if selection {
            draw(.controlAccentColor.withAlphaComponent(0.32), boxes(paintedSelection))
        } else {
            if highlightRects == nil {
                var key: HighlightCache.Key?
                if let reader, !Self.poolSuspended, !isCell, spans.isEmpty, let doc = reader.doc,
                    doc.blocks.indices.contains(block), case .paragraph = doc.blocks[block].kind,
                    LayoutBudget.shared.reserve(reader, .highlights)
                {
                    let lookup = HighlightCache.Key(
                        range: range, width: frame.width,
                        height: frame.height, matches: paintedMatches)
                    key = lookup
                    highlightRects = reader.highlightCache[lookup]
                }
                if highlightRects == nil {
                    var rects = [NSRect]()
                    rects.reserveCapacity(paintedMatches.count)
                    for match in paintedMatches { segments(match) { rects.append($0) } }
                    if let key { reader?.highlightCache.insert(rects, for: key) }
                    highlightRects = rects
                }
            }
            draw(.systemYellow.withAlphaComponent(0.38), highlightRects ?? [])
            draw(.systemOrange.withAlphaComponent(0.65), boxes(paintedCurrent))
            if !floatingSelection { draw(.selectedTextBackgroundColor, boxes(paintedSelection)) }
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        if glyphs == nil { drawGlyphs(dirtyRect) }
    }

    private func drawGlyphs(_ dirtyRect: NSRect) {
        #if LEAF_BENCH
            reader?.glyphDraws += 1
        #endif
        if !linkRegions.isEmpty, let reader {
            reader.style.green.setFill()
            for region in linkRegions where region.rect.intersects(dirtyRect) {
                let rect = region.rect
                NSRect(x: rect.minX, y: floor(rect.maxY - 1), width: rect.width, height: 1)
                    .fill()
            }
        }
        guard let manager = textLayoutManager, let context = NSGraphicsContext.current?.cgContext else { return }
        if reusableInk, !overlay, paintedSelection.length == 0, paintedMatches.isEmpty,
            !RunView.poolSuspended, let reader,
            reader.paragraphInk.draw(original, bounds: bounds, paper: reader.style.paper.cgColor, in: context, paint: {
                drawFragments(manager, bounds, $0)
            })
        { return }
        drawFragments(manager, dirtyRect, context)
    }

    private func drawFragments(_ manager: NSTextLayoutManager, _ dirtyRect: NSRect, _ context: CGContext) {
        manager.enumerateTextLayoutFragments(from: manager.documentRange.location, options: [.ensuresLayout]) {
            fragment in
            let origin = fragment.layoutFragmentFrame.origin
            let surface = fragment.renderingSurfaceBounds.offsetBy(dx: origin.x, dy: origin.y)
            if surface.intersects(dirtyRect) || fragment.layoutFragmentFrame.intersects(dirtyRect) {
                fragment.draw(at: origin, in: context)
            }
            return true
        }
    }
    override func mouseDown(with event: NSEvent) { reader?.track(event) }
    @objc private func findSelection() { reader?.onFindSelection?() }
    override func rightMouseDown(with event: NSEvent) {
        hideLinkHint()
        guard let reader else { return }
        reader.interacting = true
        reader.onBusy?(true)
        defer {
            reader.interacting = false
            reader.changedSelection()
        }
        let point = convert(event.locationInWindow, from: nil)
        defer {
            menuCell = nil
        }
        if let menu = contextMenu(at: point) {
            NSMenu.popUpContextMenu(menu, with: event, for: self)
        }
    }

    private struct LinkAction {
        enum Operation { case open, tab(URL), reveal(URL), choose(URL), address, text }
        let operation: Operation
        let revision: UUID
        let span: Span
    }

    @objc private func performLinkAction(_ sender: NSMenuItem) {
        guard let action = sender.representedObject as? LinkAction, let reader,
            reader.doc?.revision == action.revision, !reader.model.source,
            case .link(let path) = action.span.style else { return }
        switch action.operation {
        case .open: reader.onLink?(path)
        case .tab(let url): reader.openInTab(url, path: path)
        case .reveal(let url): reader.onRevealLink?(url, path)
        case .choose(let url): reader.onChooseApplication?(url, path)
        case .address: reader.copyString(path, as: .link)
        case .text: reader.copyRange(action.span.range)
        }
    }

    func contextMenu(at point: NSPoint) -> NSMenu? {
        guard let reader, let doc = reader.doc else { return nil }
        let position = range.location + characterIndexForInsertion(at: point)
        menuCell = cellRange(at: position)
        let mathPosition = interactiveSpan(at: point).flatMap { span -> Int? in
            if case .math = span.style { return span.range.location }
            return nil
        } ?? position
        let expression = expression(at: mathPosition)
        let menu = NSMenu()
        let theme = reader.style
        func action(_ title: String, _ selector: Selector) {
            menu.addItem(withTitle: title, action: selector, keyEquivalent: "").target = self
        }
        if let span = interactiveSpan(at: point), case .link(let path) = span.style, !path.isEmpty {
            func linkItem(_ title: String, _ operation: LinkAction.Operation, _ icon: String) {
                let item = menu.addItem(withTitle: title, action: #selector(performLinkAction(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = LinkAction(operation: operation, revision: doc.revision, span: span)
                item.image = NSImage(systemSymbolName: icon, accessibilityDescription: nil)
            }
            func openItem() {
                if reader.onLink != nil {
                    linkItem(theme.label("打开链接", "Open Link"), .open, "arrow.up.right")
                }
            }
            func revealItem(_ url: URL) {
                linkItem(theme.label("在访达中显示", "Reveal in Finder"), .reveal(url), "folder")
            }
            switch Paths.linkDestination(path, relativeTo: doc.source.url) {
            case .document(let url):
                if reader.onLinkInTab != nil {
                    linkItem(theme.label("在新标签页打开", "Open in New Tab"), .tab(url), "plus.square.on.square")
                }
                openItem()
                if reader.onRevealLink != nil, path.utf8.first != 35 { revealItem(url) }
            case .reveal(let url):
                if reader.onChooseApplication != nil && reader.allowsOpenWith?(url) == true {
                    openItem()
                    linkItem(theme.label("打开方式…", "Open With…"), .choose(url), "square.and.arrow.up")
                }
                if reader.onRevealLink != nil { revealItem(url) }
                else if reader.onChooseApplication == nil { openItem() }
            case .system, .confirm: openItem()
            case .invalid, .remoteFile, .blocked: break
            }
            linkItem(theme.label("复制链接地址", "Copy Link Address"), .address, "link")
            linkItem(theme.label("复制链接文字", "Copy Link Text"), .text, "doc.on.doc")
            menu.addItem(.separator())
        }
        if reader.selection.length > 0 {
            action(theme.label("复制", "Copy"), #selector(copy(_:)))
            if reader.onFindSelection != nil {
                action(theme.label("查找所选文本", "Find selected text"), #selector(findSelection))
            }
        }
        if isCell {
            if menuCell?.length != 0 {
                action(theme.label("复制单元格", "Copy cell"), #selector(copyCell))
            }
            action(theme.label("复制行", "Copy row"), #selector(copyRow))
            action(theme.label("复制为电子表格（TSV）", "Copy for spreadsheets (TSV)"), #selector(copyBlock))
            action(theme.label("复制为 Markdown 表格", "Copy as Markdown table"), #selector(copyMarkdownTable))
        } else if block >= 0 {
            if case .code = reader.doc.blocks[block].kind {
                action(theme.label("复制代码", "Copy code"), #selector(copyBlock))
            }
        }
        func formulaAction(_ title: String, _ command: FormulaTarget.Command) {
            let item = menu.addItem(withTitle: title, action: #selector(performFormula(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = FormulaTarget(revision: doc.revision, range: range, command: command)
        }
        if let expression {
            formulaAction(theme.label("复制 TeX", "Copy TeX"), .copy(expression.location))
            if reader.onShowFormula != nil {
                formulaAction(theme.label("查看公式源码", "View formula source"), .show(expression.location))
            }
            if Resources.shared.formula(expression.tex, theme, isDisplayFormula) != nil {
                formulaAction(theme.label("放大公式", "Zoom formula"), .zoom(expression.location))
            }
        } else if formulaSpans.contains(where: {
            if case .math = $0.style { return true }
            return false
        }) {
            let title =
                isCell
                ? theme.label("复制单元格公式", "Copy formulas in cell")
                : theme.label("复制本段公式", "Copy formulas in paragraph")
            formulaAction(title, .group(menuCell))
        }
        action(theme.label("全选", "Select all"), #selector(selectAll(_:)))
        reader.markRail?.menu(menu, book: reader.bookmarkHit(at: position), note: reader.noteHit,
                              hasSelection: reader.selection.length > 0, in: self, at: point)
        return menu
    }
    private struct FormulaTarget {
        enum Command { case copy(Int), show(Int), zoom(Int), group(NSRange?) }
        let revision: UUID
        let range: NSRange
        let command: Command
    }
    @objc private func performFormula(_ item: NSMenuItem) {
        guard let target = item.representedObject as? FormulaTarget, let reader,
              reader.doc?.revision == target.revision, !reader.model.source, target.range == range else { return }
        switch target.command {
        case .show(let position): reader.onShowFormula?(position)
        case .copy(let position):
            if let tex = formula(at: position) { reader.copyFormula(tex) }
        case .zoom(let position):
            if let tex = formula(at: position), let preview = formulaPreview(tex) {
                reader.onImage?(ImagePreview(preview))
            }
        case .group(let cell):
            copyTeX(cell: cell)
        }
    }
    func formula(at position: Int) -> String? { expression(at: position)?.tex }
    private func expression(at position: Int) -> (location: Int, tex: String)? {
        // AppKit reports insertion after the attachment on its right half.
        for index in [position, position - 1] where NSLocationInRange(index, range) {
            for span in spans where NSLocationInRange(index, span.range) {
                if case .math(let tex) = span.style { return (span.range.location, tex) }
            }
        }
        return nil
    }
    private var isDisplayFormula: Bool {
        guard let reader, block >= 0, let doc = reader.doc else { return false }
        if case .formula = doc.blocks[block].kind { return true }
        return false
    }
    func formulaPreview(_ tex: String) -> NSImage? {
        guard let reader,
            let image = Resources.shared.formula(tex, reader.style, isDisplayFormula)?.image
        else { return nil }
        let paper = reader.style.paper
        return NSImage(
            size: NSSize(width: image.size.width + 48, height: image.size.height + 48), flipped: false
        ) { bounds in
            paper.setFill()
            bounds.fill()
            image.draw(in: bounds.insetBy(dx: 24, dy: 24))
            return true
        }
    }
    // A paragraph can span many offscreen tiles. The context menu covers
    // the logical paragraph, while a table action stays in the clicked cell.
    private var formulaSpans: [Span] {
        guard let reader, block >= 0, let doc = reader.doc else { return [] }
        if isCell { return doc.blocks[block].visibleSpans(in: menuCell ?? range) }
        return doc.blocks[block].spans
    }
    func copyTeX(cell: NSRange? = nil) {
        guard let reader, let doc = reader.doc, block >= 0 else { return }
        let scope = isCell ? cell ?? range : doc.blocks[block].range
        let parts = isCell ? doc.blocks[block].visibleSpans(in: scope) : doc.blocks[block].spans
        let prepare = {
            var text = ""
            for part in parts {
                guard case .math(let tex) = part.style else { continue }
                if !text.isEmpty { text.append("\n") }
                text.append(tex)
            }
            return text
        }
        reader.copyTeXGroup(background: parts.count > 64 || doc.needsBackgroundCopy(scope, sourceMode: false), prepare)
    }
    @objc func copyMarkdownTable() {
        if let reader, case .table(let grid) = reader.doc.blocks[block].kind { reader.copyTable(grid) }
    }
    @objc func copyCell() {
        let cell = menuCell ?? cellRange(at: range.location) ?? range
        if cell.length > 0 { reader?.copyRange(cell, as: .cell) }
    }
    @objc func copyRow() {
        guard let reader, block >= 0, case .table(let grid) = reader.doc.blocks[block].kind,
            let row = grid.rows.bounds(of: rowIndex)
        else { return }
        // A tall row can span multiple tiles. The semantic grid still owns
        // the complete tab-separated range, including adjacent columns.
        reader.copyRange(row, as: .row)
    }
    @objc func copyBlock() {
        guard let reader else { return }
        let item = reader.doc.blocks[block]
        if case .table = item.kind {
            reader.copyRange(item.range, as: .spreadsheet)
        } else {
            reader.copyRange(item.range, as: .code)
        }
    }
    @objc func copy(_ sender: Any?) { reader?.copySelection() }
    override func selectAll(_ sender: Any?) {
        reader?.cell = menuCell ?? cellRange(at: range.location)
        reader?.selectAll(false)
    }
    func word(at p: Int) -> NSRange {
        var r = engine.selectionRange(
            forProposedRange: NSRange(location: max(0, p - range.location), length: 0), granularity: .selectByWord
        )
        r.location += range.location
        let local = NSIntersectionRange(r, range)
        guard let reader, inlineImage == nil, !heldFormula, NSLocationInRange(p, range) else { return local }
        return reader.clickedWord(at: p, in: range, cell: cellRange(at: p), local: local)
    }

    // Double-click selects the glyph under the pointer, not the nearest
    // insertion point. Leave single clicks and drag endpoints unchanged.
    func glyph(at point: NSPoint, insertion: Int) -> Int {
        guard insertion > range.location, insertion <= NSMaxRange(range),
              rect(at: insertion - 1).contains(point), let reader else { return insertion }
        return reader.model.text.rangeOfComposedCharacterSequence(at: insertion - 1).location
    }
    // The insertion index follows the nearest caret. In particular the
    // trailing half of the last glyph can be outside the link's logical range.
    // Use TextKit's physical segments for pointer activation only.
    private func interactiveSpan(at point: NSPoint) -> Span? {
        guard bounds.contains(point), block >= 0 else { return nil }
        if !linkRegions.isEmpty {
            guard let region = linkRegions.first(where: { $0.rect.contains(point) }) else { return nil }
            return spans[region.span]
        }
        for span in spans {
            switch span.style {
            case .link, .footnote, .math: break
            default: continue
            }
            let part = NSIntersectionRange(range, span.range)
            var hit = false
            segments(part) { if $0.contains(point) { hit = true } }
            if hit { return span }
        }
        return nil
    }

    @discardableResult func activate(at point: NSPoint, newTab: Bool = false) -> Bool {
        guard bounds.contains(point), let reader, block >= 0 else { return false }
        if case .summary(let id) = reader.doc.blocks[block].kind {
            reader.toggle(id)
            return true
        }
        guard let span = interactiveSpan(at: point) else { return false }
        if case .link(let path) = span.style {
            if newTab, let url = reader.tabDestination(path) {
                reader.openInTab(url, path: path)
            } else {
                reader.onLink?(path)
            }
        } else {
            activate(max(range.location, span.range.location))
        }
        return true
    }
    func activate(_ p: Int) {
        guard let reader, block >= 0 else { return }
        if case .summary(let id) = reader.doc.blocks[block].kind {
            reader.toggle(id)
            return
        }
        for span in spans where NSLocationInRange(p, span.range) {
            switch span.style {
            case .link, .footnote: reader.activateLink(span)
            case .math(let tex):
                if let preview = formulaPreview(tex) { reader.onImage?(ImagePreview(preview)) }
                else { reader.onShowFormula?(span.range.location) }
            default: continue
            }
            return
        }
    }
    func rect(at p: Int) -> NSRect {
        // A single UTF-16 unit inside an accent or a joined emoji may
        // have no TextKit segment. Use the full cluster in this render run.
        guard let layout = textLayoutManager, let text = textStorage?.mutableString, text.length > 0
        else { return .zero }
        let p = inlineImage.flatMap { NSLocationInRange(p, $0) ? $0.location : nil } ?? p
        let index = min(max(0, p - range.location), text.length - 1)
        let cluster = text.rangeOfComposedCharacterSequence(at: index)
        guard let a = layout.location(layout.documentRange.location, offsetBy: cluster.location),
            let b = layout.location(a, offsetBy: cluster.length), let r = NSTextRange(location: a, end: b)
        else { return .zero }
        var rect = NSRect.zero
        layout.enumerateTextSegments(in: r, type: .standard, options: []) { _, frame, _, _ in
            rect = frame
            return false
        }
        return rect
    }
}
