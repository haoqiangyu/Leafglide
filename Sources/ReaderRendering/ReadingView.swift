import AppKit
import ReaderCore
import os

class Flipped: NSView { override var isFlipped: Bool { true } }
final class Page: Flipped, NSMenuItemValidation {
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(performTableCommand(_:)):
            guard window?.firstResponder === self, let command = TableCommand(rawValue: item.tag) else { return false }
            return owner?.canPerformTableCommand(command) == true
        case #selector(copy(_:)): return (owner?.selection.length ?? 0) > 0
        case #selector(selectAll(_:)): return (owner?.model.text.length ?? 0) > 0
        default: return true
        }
    }
    weak var owner: ReadingView?
    let documentElement = AccessibleDocument()
    // Keyboard focus lands on the page group. VoiceOver asks that group
    // for rotors before interacting with its full-document text child.
    override func accessibilityCustomRotors() -> [NSAccessibilityCustomRotor] {
        documentElement.accessibilityCustomRotors()
    }
    override func accessibilityChildren() -> [Any]? {
        let visible = super.accessibilityChildren() ?? []
        return [documentElement] + visible
    }
    override var acceptsFirstResponder: Bool { true }
    override func mouseDown(with event: NSEvent) { owner?.track(event) }
    // Tiles outside the current viewport are speculative. AppKit must never
    // assume an unmounted portion of the page is ready for display.
    override func prepareContent(in rect: NSRect) { super.prepareContent(in: visibleRect) }
    override func keyDown(with event: NSEvent) {
        guard let view = owner else { return }
        if view.handle(event) { return }
        super.keyDown(with: event)
    }
    override func selectAll(_ sender: Any?) { owner?.selectAll(false) }
    @objc func copy(_ sender: Any?) { owner?.copySelection() }
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        owner?.presented()
    }
}
// Only the native scrolling surface moves between documents. Selection,
// accessibility, callbacks and layout belong to a new ReadingView each time.
public final class ReaderScroller: NSScrollView {
    // These zero-sized native controls live with the window, just like its
    // vertical scroller. Dropping and rebuilding them on every file under
    // pressure grows AppKit's dependency tables. Allocate only on demand.
    // Allow several short code blocks in tall windows and a few controls
    // still receiving momentum. Never retain a tile or document here.
    static let horizontalControlLimit = 24
    private var idleControls = [HorizontalControl]()
    func acquireHorizontalControl() -> HorizontalControl {
        if let index = idleControls.lastIndex(where: { $0.available }) {
            return idleControls.remove(at: index)
        }
        let control = HorizontalControl(frame: .zero)
        addSubview(control, positioned: .above, relativeTo: contentView)
        return control
    }
    func parkHorizontalControl(_ control: HorizontalControl) {
        guard idleControls.count < Self.horizontalControlLimit else {
            control.removeFromSuperview()
            return
        }
        idleControls.append(control)
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        reader?.movedToWindow()
    }
    public override func setFrameSize(_ size: NSSize) {
        guard let reader else { super.setFrameSize(size); return }
        reader.resize(to: size) { super.setFrameSize(size) }
    }

    public fileprivate(set) weak var reader: ReadingView?
    private(set) var lastWheel = -Double.infinity

    // The override records navigation, leaving both axes to AppKit. Opt
    // back in explicitly because overriding scrollWheel opts out by default.
    public override class var isCompatibleWithResponsiveScrolling: Bool { true }
    public override func scrollWheel(with event: NSEvent) {
        lastWheel = ProcessInfo.processInfo.systemUptime
        if event.scrollingDeltaY != 0 { reader?.navigated(leaveEnd: event.scrollingDeltaY > 0) }
        super.scrollWheel(with: event)
    }
}

@preconcurrency @MainActor public final class ReadingView: NSObject {
    private var surface: ReaderScroller?
    private var initialFrame: NSRect
    public var scrollView: ReaderScroller {
        if let surface { return surface }
        return attach(nil)
    }
    public var frame: NSRect { surface?.frame ?? initialFrame }
    public var window: NSWindow? { surface?.window }
    public func setFrameSize(_ size: NSSize) { scrollView.setFrameSize(size) }

    public var documentView: NSView? { surface?.documentView }

    let page = Page()
    var markRail: MarkRail?
    var linkHover: LinkHover?
    var doc: Snapshot!
    public private(set) var coordinates: ReadingCoordinates?
    var model = Layout()
    var style = ReadingStyle()
    var expanded = Set<Int>()
    var expandedPreviews = Set<Int>()
    var tiles = [Int: Tile]()
    // Retain at most one set of tab stops for consecutive rows. Invalidate
    // on every reflow, even if the document itself is unchanged.
    private var lastColumns: TableColumns?
    private(set) var preparedHeader: Tile?
    private var preparation: DispatchWorkItem?
    private static let headerLookahead = 6
    private var lastViewportY: CGFloat?
    private var prepareAfter = DispatchTime.now()
    fileprivate func movedToWindow() {
        if window == nil { discardHeader() } else { scheduleHeader() }
    }
    @objc private func purgeRenderingCaches(_ note: Notification) {
        // Keep the visible tiles and their measured layout. Discard geometry
        // retained only for previously visited paragraphs and table rows.
        for part in LayoutBudget.Part.allCases { discardCache(part) }
    }
    func discardCache(_ part: LayoutBudget.Part) {
        LayoutBudget.shared.release(self, part)
        switch part {
        case .ink: paragraphInk = ParagraphInk(self)
        case .rows: measuredRows = [:]
        case .columns: lastColumns = nil
        case .highlights: highlightCache = HighlightCache()
        case .header:
            preparation?.cancel()
            preparation = nil
            preparedHeader?.detach()
            preparedHeader = nil
        }
    }
    private func discardHeader() { discardCache(.header) }
    // A table header creates text, actions, sometimes a scroller and
    // accessibility labels together. Prepare just one small, nearby header
    // after a pause, leaving the document geometry and visible tiles alone.
    private func scheduleHeader() {
        guard model.hasTables, preparedHeader == nil, !interacting, !RunView.poolSuspended,
            window != nil
        else { return }
        prepareAfter = .now() + .milliseconds(120)
        if preparation == nil { armPreparation() }
    }
    // Keep a single pending callback during momentum scrolling.
    private func armPreparation() {
        let task = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.preparation = nil
            if DispatchTime.now() < self.prepareAfter {
                self.armPreparation()
            } else {
                self.prepareHeader()
            }
        }
        preparation = task
        DispatchQueue.main.asyncAfter(deadline: prepareAfter, execute: task)
    }
    func prepareHeader() {
        preparation?.cancel()
        preparation = nil
        guard !modelSource, !interacting, !rebuilding, !RunView.poolSuspended, doc != nil,
            preparedHeader == nil, let last = tiles.keys.max()
        else { return }
        let limit = min(model.pieces.count, last + 49)
        for i in (last + 1)..<limit {
            if model.top(i) > viewport.maxY + 4 * viewport.height { break }
            if stageHeader(i, scrolling: false) { break }
        }
    }
    private func stageHeader(_ i: Int, scrolling: Bool) -> Bool {
        let p = model.pieces[i]
        guard p.first, p.stackedColumn == nil, p.range.length <= 512, p.block >= 0,
            case .table(let grid) = doc.blocks[p.block].kind, grid.widths.count <= 24
        else { return false }
        // Avoid building many individually wrapped cells during momentum.
        if scrolling && grid.widths.count > 6 {
            let widths = Tile.columnWidths(grid, size: style.size, width: model.width)
            guard Tile.compact(self, p, grid.rows[p.row], widths) else { return false }
        }
        let spans = doc.blocks[p.block].visibleSpans(in: p.range)
        guard spans.count <= 32,
            spans.allSatisfy({ span in
                switch span.style {
                case .image, .math: return false
                default: return true
                }
            })
        else { return false }
        #if LEAF_BENCH
            let start = CACurrentMediaTime()
        #endif
        let candidate = Tile(self, i)
        guard LayoutBudget.shared.reserve(self, .header) else {
            candidate.detach()
            return false
        }
        preparedHeader = candidate
        #if LEAF_BENCH
            headerMs += (CACurrentMediaTime() - start) * 1000
            headerCount += 1
        #endif
        return true
    }
    // Split building the next toolbar and first drawing it across two
    // scroll updates. Use only the spare time on inexpensive updates.
    private func approachHeader(from edge: Int, by step: Int) {
        for distance in 1...Self.headerLookahead {
            let i = edge + step * distance
            guard model.pieces.indices.contains(i) else { break }
            guard model.pieces[i].first, tiles[i] == nil else { continue }
            let gap = step > 0 ? model.top(i) - viewport.maxY : viewport.minY - model.top(i + 1)
            if gap > 320 { break }
            if stageHeader(i, scrolling: true) { break }
        }
    }
    func columns(for block: Int, grid: Grid) -> TableColumns {
        let cache = LayoutBudget.shared.reserve(self, .columns, extra: grid.widths.count * 256)
        if cache, let lastColumns, lastColumns.block == block { return lastColumns }
        let value = TableColumns(block: block, grid: grid, size: style.size, width: model.width)
        if let saved = tableOffsets[block], value.widths.indices.contains(saved.column) {
            let end = max(0, value.extent - model.width)
            let left = value.origins[saved.column] + value.widths[saved.column] * saved.fraction
            horizontal[block] = saved.atEnd ? end : min(end, left)
        }
        if cache { lastColumns = value }
        return value
    }
    private(set) lazy var paragraphInk = ParagraphInk(self)
    var highlightCache = HighlightCache()
    var measuredRows = [TableSegments.HeightKey: CGFloat]()
    private var bands = [Int: Slide]()
    var horizontal = [Int: CGFloat]()
    // Retain a logical column, not an array of widths, for each table the user
    // has panned. Recompute the pixel coordinate only when remounting its rows.
    private struct TableOffset {
        let column: Int, fraction: CGFloat, atEnd: Bool
    }
    private var tableOffsets = [Int: TableOffset]()
    func didPan(_ block: Int, x: CGFloat, width: CGFloat) {
        linkHover?.dismiss()
        defer { horizontal[block] = x }
        guard let doc, doc.blocks.indices.contains(block), case .table(let grid) = doc.blocks[block].kind else {
            return
        }
        guard x > 0 else {
            tableOffsets.removeValue(forKey: block)
            return
        }
        let geometry = columns(for: block, grid: grid)
        let col = geometry.index(at: x)
        guard geometry.widths.indices.contains(col) else { return }
        let part = (x - geometry.origins[col]) / geometry.widths[col]
        tableOffsets[block] = TableOffset(column: col, fraction: part, atEnd: x + width >= geometry.extent - 0.5)
    }
    // A gesture belongs to a specific presentation. The local event loop
    // may re-enter the app while the window is closing or changing tabs.
    private final class PointerGesture {
        let clicks: Int
        var anchor: NSRange?
        var last: NSRange?
        init(_ clicks: Int) { self.clicks = clicks }
    }
    private var pointer: PointerGesture?
    private func invalidatePointer() {
        if pointer != nil {
            pointer = nil
            interacting = false
        }
    }
    var interacting = false, rebuilding = false, presentedID: UUID?
    // A short line may clamp the moving end. Keep the original visual
    // column until a different selection gesture or a reflow.
    private var verticalColumn: CGFloat?
    var selectionRTL: Bool?
    var base = 0 {
        didSet {
            verticalColumn = nil
            selectionRTL = nil
        }
    }
    var focus = 0 { didSet { verticalColumn = nil } }
    weak var cellOutline: CellOutline?
    var cell: NSRange? {
        didSet {
            if cell == nil { clearCellOutline() }
        }
    }
    var selection: NSRange { NSRange(location: min(base, focus), length: abs(base - focus)) }
    var matches: SearchHits = [], current = -1
    weak var jumpInk: NSView?
    private(set) var highlightedSourceRow: Int?
    private var clearRowWork: DispatchWorkItem?
    public var onFootnote: ((Span) -> Bool)?
    @discardableResult
    func activateLink(_ span: Span) -> Bool {
        switch span.style {
        case .footnote: return onFootnote?(span) ?? false
        case .link(let path):
            guard let onLink else { return false }
            onLink(path)
            return true
        default: return false
        }
    }
    public var onLink: ((String) -> Void)?
    public var allowsOpenWith: ((URL) -> Bool)?
    public var onChooseApplication: ((URL, String) -> Void)?
    public var onRevealLink: ((URL, String) -> Void)?
    public var onLinkInTab: ((URL, String?) -> Void)?
    func openInTab(_ url: URL, path: String) {
        // The gesture has completed. Allow the tab controller to save the
        // selection without releasing a queued document update mid-click.
        interacting = false
        onLinkInTab?(url, Paths.fragment(path))
    }
    func tabDestination(_ path: String) -> URL? {
        guard onLinkInTab != nil, let doc, !model.source,
            case .document(let url) = Paths.linkDestination(path, relativeTo: doc.source.url)
        else { return nil }
        return url
    }
    public enum CopyKind { case text, spreadsheet, markdownTable, cell, row, code, formula, diagram, source, path, metadata, link }
    // Sample this at dispatch, before a later copy can change the description.
    public private(set) var copyKind: CopyKind = .text
    public var onCopy: ((String) -> Void)?
    public var onFindSelection: (() -> Void)?
    public var hasFocusedSelection: Bool { window?.firstResponder === page && selection.length > 0 }
    private static let selectionQueryLimit = 4096
    public var selectionTooLongForFind: Bool { selection.length > Self.selectionQueryLimit }
    public var selectionQuery: (text: String, offset: Int)? {
        // A copy can serialize an entire table or formula. Find works in
        // current display coordinates, and must bound work before extraction.
        let range = selection
        guard range.length > 0, !selectionTooLongForFind,
            let coordinates, NSMaxRange(range) <= coordinates.text.length else { return nil }
        let text = coordinates.text.substring(with: range)
        guard text.rangeOfCharacter(from: .newlines) == nil,
            text.rangeOfCharacter(from: CharacterSet.whitespaces.inverted) != nil,
            model.source || !text.contains("\u{fffc}") else { return nil }
        return (text, range.location)
    }
    public typealias PrepareBytes = (_ cancelled: () -> Bool) -> Data?
    public var onLargeByteCopy: ((@escaping PrepareBytes) -> Void)?
    public var onLargeCopy: ((@escaping () -> String) -> Void)?
    public var onPosition: ((Anchor?, Int, Double) -> Void)?
    public var onBusy: ((Bool) -> Void)?
    /// Explicit navigation leaves the tail. Layout and restored scroll
    /// positions never call this hook.
    public var onBrowse: (() -> Void)?
    // A delayed find result must not take the reader back after a new
    // gesture. Moving down also counts, even when still following the end.
    public private(set) var navigationVersion: UInt = 0
    func navigated(leaveEnd: Bool = true) {
        linkHover?.dismiss()
        markRail?.cancelNoteClick()
        markRail?.clearHighlight()
        clearSourceRow()
        navigationVersion &+= 1
        if leaveEnd { onBrowse?() }
    }
    public var followsEnd: (() -> Bool)?
    private var liveScrollTop: CGFloat?
    public var isAtEnd: Bool { page.frame.height - viewport.maxY <= 1 }
    private func keepEndVisible() {
        guard followsEnd?() == true, !isHoldingRevision, !waitingForSize,
            !rebuilding, doc != nil, !isAtEnd else { return }
        bottom()
    }
    @objc private func beginLiveScroll() { liveScrollTop = viewport.minY }
    @objc private func updateLiveScroll() {
        guard let old = liveScrollTop else { return }
        liveScrollTop = viewport.minY
        if !rebuilding && viewport.minY != old { navigated(leaveEnd: !isAtEnd && viewport.minY < old) }
    }
    @objc private func endLiveScroll() { liveScrollTop = nil }

    public var onWrap: (() -> Void)?
    public var onShowSource: ((Int) -> Void)?
    public var onShowFormula: ((Int) -> Void)?
    public var onRemote: ((RemoteImageSite) -> Void)?
    public var onRevealImage: ((URL) -> Void)?
    public var onGrant: ((URL) -> Void)?
    public var onImage: ((ImagePreview) -> Void)?
    public var onRendered: ((Bool) -> Void)?
    public var visibleAnchor: Anchor? { capture() }
    public var usesTextKit2: Bool { tiles.values.flatMap(\.texts).allSatisfy { $0.textLayoutManager != nil } }
    public var isInteracting: Bool { interacting }
    public var isHoldingRevision: Bool { interacting || selection.length > 0 }
    // An unmappable selection belongs only to its original representation.
    // Keep coordinates while it is hidden, never make it a copy target.
    public internal(set) var parkedSelection: ReadingSelection?
    public func discardParkedSelection() { parkedSelection = nil }
    public var selectedText: String {
        guard doc != nil, selection.length > 0 else { return "" }
        return model.source ? doc.source.substring(selection) : doc.copy(selection)
    }
    public static func clearCaches() { Resources.shared.clear() }
    #if LEAF_BENCH
        var dragSample: ((Double) -> Void)?
        public var reusedRows = 0, reusedText = 0
        public var headerMs = 0.0, headerCount = 0, headerUses = 0
        public var underPressure: Bool { RunView.poolSuspended }
        public var tileCount = 0, runCount = 0, slidesCreated = 0
        public var glyphDraws = 0
        public var bandCount: Int { bands.count }
        public var rowCount: Int { tiles.values.reduce(0) { $0 + ($1.piece.row > 0 ? 1 : 0) } }
        public var tileTime = 0.0, detachTime = 0.0
        public var liveRuns: Int { tiles.values.reduce(0) { $0 + $1.texts.count } }
        public var mediaState: (pending: Int, graphs: Int, formulas: Int) {
            (
                tiles.values.reduce(0) { $0 + $1.pending }, tiles.values.filter(\.diagramReady).count,
                tiles.values.filter(\.formulaReady).count
            )
        }
    #endif
    @discardableResult public static func clearMedia() -> Bool { Resources.shared.clearMedia() }
    public init(frame: NSRect, reusing previous: ReadingView? = nil) {
        initialFrame = frame
        super.init()
        NotificationCenter.default.addObserver(
            self, selector: #selector(purgeRenderingCaches(_:)), name: Resources.purgeNotification, object: nil)
        page.owner = self
        page.documentElement.reader = self
        page.setAccessibilityElement(true)
        page.setAccessibilityRole(.group)
        page.setAccessibilityLabel("Markdown")
        attach(previous?.takeSurface())
    }

    // A purge or live scroll might never be posted again for this surface.
    // Retire selector registrations even when the surface isn't handed off.
    deinit { NotificationCenter.default.removeObserver(self) }

    @discardableResult private func attach(_ existing: ReaderScroller?) -> ReaderScroller {
        let scroll = existing ?? ReaderScroller(frame: initialFrame)
        surface = scroll
        scroll.frame = initialFrame
        scroll.reader = self
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.documentView = page
        scroll.contentView.scroll(to: .zero)
        let center = NotificationCenter.default
        center.addObserver(
            self, selector: #selector(beginLiveScroll), name: NSScrollView.willStartLiveScrollNotification,
            object: scroll)
        center.addObserver(
            self, selector: #selector(updateLiveScroll), name: NSScrollView.didLiveScrollNotification, object: scroll)
        center.addObserver(
            self, selector: #selector(endLiveScroll), name: NSScrollView.didEndLiveScrollNotification, object: scroll)
        scroll.contentView.postsBoundsChangedNotifications = true
        center.addObserver(
            self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        return scroll
    }

    private func takeSurface() -> ReaderScroller? {
        // A pending wheel momentum sequence or a live knob drag must never
        // arrive in the next document. In these cases retire the whole view.
        guard let scroll = surface, doc == nil, !interacting, liveScrollTop == nil,
            ProcessInfo.processInfo.systemUptime - scroll.lastWheel > 0.4 else { return nil }
        let center = NotificationCenter.default
        center.removeObserver(self, name: nil, object: scroll)
        center.removeObserver(self, name: nil, object: scroll.contentView)
        surface = nil
        scroll.reader = nil
        scroll.documentView = nil
        return scroll
    }

    public func show(
        _ snapshot: Snapshot, source: Bool, style: ReadingStyle, anchor: Anchor?, folds: Set<Int> = [],
        restore: Bool = false, preserveBreaks: Bool = false
    ) {
        if surface == nil { attach(nil) }
        markRail?.dismissSelectionToolbar()
        let sameRevision = doc?.revision == snapshot.revision
        let switching = sameRevision && source != modelSource
        let changed = !sameRevision || switching
        let transfer = switching ? modeSelection() : nil
        let saved = switching ? (savedSelection(preserve: preserveBreaks) ?? parkedSelection) : nil
        if !sameRevision { expandedPreviews.removeAll() }
        if changed {
            parkedSelection = nil
            if let rail = markRail {
                rail.cancelNoteClick()
                rail.clearHighlight()
                rail.set([])
                if rail.hasContent {
                    rail.begin(rail.frame, inset: rail.pageInsets)
                    rail.finish()
                }
            }
        }
        if changed || style.language != self.style.language { page.documentElement.reset() }
        let preserving = !changed && !restore
        let hit = preserving ? visibleMatchAnchor() : nil
        let old = preserving ? (hit ?? capture()) : nil
        if changed || restore {
            clearSourceRow()
            invalidatePointer()
            deferredFlash = false
            matches = []
            current = -1
            cell = nil
            base = 0
            focus = 0
            horizontal = [:]
            discardCache(.rows)
            tableOffsets = [:]
            expanded = folds
            presentedID = nil
        }
        modelSource = source
        doc = snapshot
        if changed { coordinates = ReadingCoordinates(snapshot, source: source) }
        self.style = style
        page.wantsLayer = true
        page.layer?.backgroundColor = style.paper.cgColor
        autoreleasepool {
            rebuild(
                old ?? anchor, reveal: !preserving || hit != nil,
                restyle: preserving && !waitingForSize)
        }
        if let transfer { restoreModeSelection(transfer) }
        if let saved, !isHoldingRevision {
            restoreSelection(saved, preserve: preserveBreaks, allowParking: true)
        }
        if sameRevision { keepEndVisible() }
    }
    public var openFolds: Set<Int> { expanded }
    public static func trimRecycledViews() { RunView.trim() }
    // SwiftUI can briefly give an NSViewRepresentable a zero-sized frame
    // while swapping tabs. No TextKit geometry is valid in that interval.
    private var waitingForSize = false
    private var deferredAnchor: Anchor?
    private var deferredFlash = false
    // A heading or search hit can be well below the first visible line,
    // particularly when the final section is shorter than the window.
    private var destination: (anchor: Anchor, block: Int, index: Int, top: CGFloat)?
    public func closeDocument() {
        markRail?.cancelNoteClick()
        markRail?.clearHighlight()
        markRail?.removeFromSuperview()
        markRail?.set([])
        markRail?.begin(.zero, inset: 0)
        markRail?.finish()
        linkHover?.dismiss()
        clearSourceRow()
        invalidatePointer()
        if RunView.poolSuspended { RunView.purge() }
        parkedSelection = nil
        expandedPreviews.removeAll()
        for part in LayoutBudget.Part.allCases { discardCache(part) }
        page.documentElement.reset()
        waitingForSize = false
        deferredAnchor = nil
        deferredFlash = false
        destination = nil
        rebuilding = true
        horizontal = [:]
        tableOffsets = [:]
        for slide in bands.values {
            slide.owner = nil
            slide.removeFromSuperview()
        }
        bands.removeAll()
        for tile in tiles.values { tile.detach() }
        tiles.removeAll()
        doc = nil
        coordinates = nil
        model = Layout()
        matches = []
        cell = nil
        focus = 0
        base = 0
        interacting = false
        rebuilding = false
    }
    public func takeFocus() { window?.makeFirstResponder(page) }
    fileprivate func resize(to newSize: NSSize, apply: () -> Void) {
        let old = frame.size
        if newSize != old { linkHover?.dismiss(); markRail?.dismissSelectionToolbar() }
        // A status bar or find field can take the last line out of view.
        // Remember only an endpoint that the reader can actually see.
        let edge = !rebuilding && old.width == newSize.width && newSize.height > 0 && newSize.height < old.height
            ? visibleSelectionEdge() : nil
        let reserved: CGFloat = edge.flatMap { rect in
            tiles[model.at(rect.midY)]?.slide
        } == nil ? 0 : HorizontalControl.trackHeight
        let heightChange = destination != nil && old.height != newSize.height
        let needsAnchor = waitingForSize || old.width != newSize.width || newSize.height <= 0 || heightChange
        let hit = needsAnchor ? visibleMatchAnchor() : nil
        let a = needsAnchor ? (hit ?? capture()) : nil
        let wasRebuilding = rebuilding
        rebuilding = true
        apply()
        rebuilding = wasRebuilding
        guard doc != nil, !rebuilding else { return }
        if viewport.width <= 0 || viewport.height <= 0 {
            if !waitingForSize { deferredAnchor = a }
            waitingForSize = true
        } else if needsAnchor || old.height != newSize.height {
            defer { keepEndVisible() }
            let width = Layout.columnWidth(style, viewport.width, source: modelSource)
            if waitingForSize || model.width != width {
                rebuild(a, reveal: hit != nil || waitingForSize, reuseBands: !waitingForSize)
            } else if let edge, edge.maxY + reserved > viewport.maxY, edge.height + reserved <= viewport.height {
                // One layout at the final scroll position. Rendering the
                // intermediate height first would recycle selected lines
                // that the corrected viewport needs immediately afterwards.
                let inset = min(8 + reserved, viewport.height - edge.height)
                rebuilding = true
                resizePage()
                move(ceil(edge.maxY + inset - viewport.height))
                rebuilding = false
                scrolled()
            } else if heightChange, let a, let doc {
                resizePage()
                let pos = coordinates?.restore(a) ?? 0
                let logical = model.source ? doc.position(sourceOffset: pos) : pos
                position(
                    pos, y: a.y, reveal: false, flash: false,
                    destination: logical)
            } else {
                resizePage()
                scrolled()
            }
        }
    }
    var viewport: NSRect { surface?.contentView.bounds ?? .zero }
    private func rebuild(
        _ anchor: Anchor?, reveal: Bool = true, reuseBands: Bool = false, restyle: Bool = false,
        resolved: Int? = nil
    )
    {
        guard let doc, !rebuilding else { return }
        verticalColumn = nil
        discardHeader()
        lastViewportY = nil
        RunView.beginLayout()
        defer { RunView.endLayout() }
        Resources.shared.beginRebuild()
        defer { Resources.shared.endRebuild() }
        rebuilding = true
        destination = nil
        discardCache(.columns)
        discardCache(.highlights)
        discardCache(.ink)
        // On window resize a table may keep exactly the same column widths.
        // Reuse its row surfaces even when the next paragraph changes width.
        let width = Layout.columnWidth(style, viewport.width, source: modelSource)
        let oldWidth = model.width
        let attached = (restyle || reuseBands) && !interacting && viewport.width > 0 && viewport.height > 0
        var unchanged = Set<Int>()
        if attached { model.build(doc, style, viewport.width, modelSource, expanded, rawText: coordinates?.text) }
        for (block, band) in bands {
            if attached, block >= 0, case .table(let grid) = doc.blocks[block].kind {
                let geometry = columns(for: block, grid: grid)
                if geometry.extent > width + 0.5 {
                    if reuseBands, geometry.widths == Tile.columnWidths(grid, size: style.size, width: oldWidth) {
                        unchanged.insert(block)
                    }
                    band.resizeCanvas(to: geometry.extent, offset: horizontal[block] ?? 0)
                    continue
                }
            }
            band.owner = nil
            band.removeFromSuperview()
            bands.removeValue(forKey: block)
        }
        for (key, tile) in tiles {
            if tile.bandWidth > 0 && unchanged.contains(tile.piece.block) { continue }
            if attached && tile.restyle() { continue }
            tile.detach()
            tiles.removeValue(forKey: key)
        }
        guard viewport.width > 0, viewport.height > 0 else {
            model = Layout()
            waitingForSize = true
            deferredAnchor = anchor
            rebuilding = false
            return
        }
        waitingForSize = false
        deferredAnchor = nil
        let flash = deferredFlash
        deferredFlash = false
        if !attached {
            model.build(doc, style, viewport.width, modelSource, expanded, rawText: coordinates?.text)
        }
        for (key, tile) in tiles { model.measure(key, tile.frame.height) }
        resizePage()
        rebuilding = false
        let pos = resolved ?? coordinates?.restore(anchor) ?? 0
        let logical = model.source ? doc.position(sourceOffset: pos) : pos
        position(
            pos, y: anchor?.y ?? 24, reveal: reveal, flash: flash,
            destination: anchor?.navigation == true ? logical : nil)
        page.needsDisplay = true
    }
    private var modelSource = false
    public func sourceLocation(_ pos: Int) -> Int { sourcePos(pos) }
    func sourcePos(_ logical: Int) -> Int {
        guard !doc.blocks.isEmpty else { return 0 }
        return doc.sourcePosition(logical)
    }
    private func resizePage() {
        let size = NSSize(width: viewport.width, height: max(viewport.height, model.full))
        if size != page.frame.size { page.setFrameSize(size) }
    }
    func move(_ y: CGFloat) {
        guard let surface else { return }
        let top = max(0, min(page.frame.height - viewport.height, y.rounded()))
        surface.contentView.scroll(to: NSPoint(x: 0, y: top))
        surface.reflectScrolledClipView(surface.contentView)
    }
    // Keep a visible selected cell or find result in view while reflowing.
    // Once the reader scrolls away, respect the new reading place.
    private func visibleMatchAnchor() -> Anchor? {
        guard !waitingForSize, let coordinates, !model.pieces.isEmpty else { return nil }
        let p: Int
        if let cell, selection.length > 0, NSLocationInRange(selection.location, cell) {
            p = selection.location
        } else if matches.indices.contains(current) {
            p = matches[current].location
        } else {
            return nil
        }
        guard let tile = tiles[model.index(p)],
            let text = tile.texts.first(where: { NSLocationInRange(p, $0.range) })
        else { return nil }
        let rect = text.convert(text.rect(at: p), to: page)
        guard viewport.intersects(rect),
            tile.slide.map({ $0.convert($0.bounds, to: page).intersects(rect) }) ?? true
        else { return nil }
        if let destination {
            return coordinates.restore(destination.anchor) == p ? destination.anchor : nil
        }
        return coordinates.anchor(
            at: p,
            y: min(viewport.height * 0.8, max(0, rect.minY - viewport.minY)))
    }
    func capture() -> Anchor? {
        if waitingForSize { return deferredAnchor }
        if let destination { return destination.anchor }
        guard doc != nil, !model.pieces.isEmpty else { return nil }
        let i = model.at(viewport.minY + 2)
        let p = model.pieces[i]
        var pos = p.range.location
        var dy: CGFloat = 0
        if let tile = tiles[i], let t = tile.texts.first, viewport.minY > t.convert(t.bounds, to: page).minY {
            let local = t.convert(NSPoint(x: tile.frame.minX + 4, y: viewport.minY + 2), from: page)
            let c = min(t.range.length, t.characterIndexForInsertion(at: NSPoint(x: 0, y: local.y)))
            pos = t.range.location + c
            dy = tile.offset(pos)
        }
        return coordinates?.anchor(at: pos, y: model.top(i) + dy - viewport.minY)
    }
    // Closing Find resizes the viewport after the jump. Keep the logical
    // row across that layout pass, including blank rows and wrapped pieces.
    public func jumpToSourceLine(at offset: Int) {
        guard modelSource, let doc else { return }
        jump(to: offset, flash: false)
        let row = doc.source.lineOffsets.floorIndex(offset)
        highlightedSourceRow = row
        for tile in tiles.values where tile.piece.row == row { tile.showSourceHighlight(true) }
        let clear = DispatchWorkItem { [weak self] in self?.clearSourceRow() }
        clearRowWork = clear
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: clear)
    }
    private func clearSourceRow() {
        guard let row = highlightedSourceRow else { return }
        clearRowWork?.cancel()
        clearRowWork = nil
        highlightedSourceRow = nil
        for tile in tiles.values where tile.piece.row == row { tile.showSourceHighlight(false) }
    }
    public func jump(to position: Int, y: CGFloat = 20, flash: Bool = true) {
        guard let doc else { return }
        navigated()
        if !interacting && selection.length == 0 {
            // The layout can be empty until a newly selected tab gets a size.
            let text = coordinates?.text ?? model.text
            let p = min(max(0, position), text.length)
            cell = nil
            base = p < text.length ? text.rangeOfComposedCharacterSequence(at: p).location : p
            focus = base
        }
        let logical = modelSource ? doc.position(sourceOffset: position) : position
        autoreleasepool {
            self.position(position, y: y, reveal: true, flash: flash, destination: logical)
        }
    }
    /// Same document and reading mode. Move within the measured layout unless
    /// the history entry changes which blocks are present. Keep the selection,
    /// and return the resolved offset for the find bar.
    public func restoreHistory(_ anchor: Anchor?, folds: Set<Int>) -> Int {
        guard let doc, let coordinates else { return 0 }
        clearSourceRow()
        let pos = coordinates.restore(anchor)
        verticalColumn = nil
        if !interacting && selection.length == 0 {
            cell = nil
            base = pos
            focus = pos
        }
        autoreleasepool {
            if expanded != folds {
                expanded = folds
                deferredFlash = false
                rebuild(anchor, resolved: pos)
            } else {
                let logical = modelSource ? doc.position(sourceOffset: pos) : pos
                position(
                    pos, y: anchor?.y ?? 24, reveal: true, flash: false,
                    destination: anchor?.navigation == true ? logical : nil, history: true)
            }
        }
        return pos
    }
    private func position(
        _ position: Int, y requested: CGFloat, reveal: Bool, flash: Bool, destination logical: Int?,
        history: Bool = false
    ) {
        jumpInk?.removeFromSuperview()
        destination = nil
        if waitingForSize {
            deferredAnchor = coordinates?.anchor(at: position, y: requested)
            deferredFlash = flash && deferredAnchor != nil
            if logical != nil { deferredAnchor?.navigation = true }
            return
        }
        guard let doc, !model.pieces.isEmpty else { return }
        RunView.beginLayout()
        defer { RunView.endLayout(jump: true) }
        let y = logical == nil ? requested : min(requested, max(0, viewport.height - 3 * style.size))
        let pos = min(model.text.length, max(0, position))
        if !model.source && !doc.blocks.isEmpty {
            let folds = doc.blocks[doc.block(at: pos)].folds
            if !folds.allSatisfy(expanded.contains) {
                expanded.formUnion(folds)
                rebuild(nil)
            }
        }
        let i = model.index(pos)
        // History often traverses many distant screens without scrolling
        // between them. Only prepare the ordinary scroll margin on return.
        let margin: CGFloat = RunView.poolSuspended ? 32 : (history ? 96 : 210)
        for _ in 0..<2 {
            if reveal { tiles[i]?.prepareReveal(pos) }
            rebuilding = true
            move(model.top(i) + (tiles[i]?.offset(pos) ?? 0) - y)
            rebuilding = false
            fillViewport(margin: margin, target: i)
        }
        // Near the end of a document the second scroll can hit the old
        // bottom limit. Its fill may then discover much taller content below
        // the target. Apply the requested inset once the page has grown.
        if reveal, let tile = tiles[i] {
            let desired = (model.top(i) + tile.offset(pos) - y).rounded()
            let limit = max(0, page.frame.height - viewport.height)
            if abs(viewport.minY - min(limit, max(0, desired))) > 1 {
                rebuilding = true
                move(desired)
                rebuilding = false
                fillViewport(margin: margin, target: i)
            }
            tiles[i]?.reveal(pos, flash: flash)
        }
        if let logical { markDestination(pos, logical: logical, index: i) }
        reportPosition()
    }
    private func markDestination(_ pos: Int, logical: Int, index: Int) {
        guard let tile = tiles[index] else { return }
        let offset = model.top(index) + tile.offset(pos) - viewport.minY
        if var anchor = coordinates?.anchor(at: pos, y: offset) {
            anchor.navigation = true
            destination = (anchor, doc.block(at: logical), index, viewport.minY)
        }
    }
    /// Back from the next match should restore the selected occurrence, even
    /// when several matches fit on one screen. Do not scroll to create it.
    public func rememberSelectedOccurrence() {
        guard let doc, selection.length > 0, !waitingForSize, !model.pieces.isEmpty else { return }
        let p = selection.location
        let i = model.index(p)
        guard let tile = tiles[i], let text = tile.texts.first(where: { NSLocationInRange(p, $0.range) }),
            viewport.intersects(text.convert(text.rect(at: p), to: page)) else { return }
        markDestination(p, logical: modelSource ? doc.position(sourceOffset: p) : p, index: i)
        reportPosition()
    }
    public func goToHeading(_ index: Int) {
        guard let doc, doc.blocks.indices.contains(index) else { return }
        let b = doc.blocks[index]
        jump(to: model.source ? doc.source.utf16(b.source.lowerBound) : b.range.location)
    }
    public func bottom() {
        destination = nil
        move(page.frame.height)
        scrolled()
        move(page.frame.height)
    }
    func toggle(_ id: Int) {
        navigated()
        var old = capture()
        if !expanded.insert(id).inserted {
            expanded.remove(id)
            // Collapsing a section must not re-expand it via the hit we
            // navigated to. Preserve the disclosure row under the pointer.
            if let doc,
                let summary = tiles.values.first(where: { tile in
                    guard tile.piece.block >= 0, case .summary(let key) = doc.blocks[tile.piece.block].kind
                    else { return false }
                    return key == id
                })
            {
                old = doc.anchor(summary.piece.range.location, y: model.top(summary.index) - viewport.minY)
            }
        }
        rebuild(old)
    }
    @objc func scrolled() {
        linkHover?.dismiss()
        markRail?.dismissSelectionToolbar()
        fillViewport(margin: 96)
    }

    private func fillViewport(margin: CGFloat, target: Int? = nil) {
        guard !waitingForSize, !rebuilding, doc != nil, !model.pieces.isEmpty, viewport.width > 0,
            viewport.height > 0
        else { return }
        RunView.beginLayout()
        defer { RunView.endLayout() }
        if let destination, abs(viewport.minY - destination.top) > 0.5 { self.destination = nil }
        rebuilding = true
        // While jumping, measure relative to the requested piece. Preceding
        // pieces can grow by several screens during this pass and would
        // otherwise push a still-unmeasured destination out of the buffer.
        let top = target ?? destination?.index ?? model.at(viewport.minY + 1)
        let diff = viewport.minY - model.top(top)
        var start = model.at(viewport.minY - margin)
        let tail = model.at(viewport.maxY + margin)
        let left = floor((viewport.width - model.width) / 2)
        #if LEAF_BENCH
            let detachStart = CACurrentMediaTime()
        #endif
        // Only text and data rows without pending work can change identity.
        // Never rebind a mouse tracking target during an ongoing gesture.
        var spareRows = [Int: [Tile]]()
        var spareText = [Tile]()
        // Short reversals can otherwise recreate a composited selection
        // on each tick, particularly on non-rebindable source lines.
        let keepSelected = !interacting && target == nil && !RunView.poolSuspended && selection.length > 0
        for (key, tile) in tiles where key < start || key > tail {
            if keepSelected, key >= start - 3, key <= tail + 3, tile.frame.height <= 120,
                tile.piece.range.length <= 512, tile.texts.count == 1, tile.texts[0].canRetainSelectionInk,
                tile.slide == nil || model.source, tile.reusableText || model.source
            {
                continue
            }
            if !interacting && tile.reusableRow {
                spareRows[tile.bandWidth == 0 ? -1 : tile.piece.block, default: []].append(tile)
            } else if !interacting && tile.reusableText {
                spareText.append(tile)
            } else {
                tile.detach()
            }
            tiles.removeValue(forKey: key)
        }
        #if LEAF_BENCH
            detachTime += CACurrentMediaTime() - detachStart
        #endif
        var addedTile = false
        var end = start
        while true {
            let i: Int
            if end < model.pieces.count {
                guard model.top(end) <= model.top(top) + diff + viewport.height + margin else { break }
                i = end
                end += 1
            } else if start > 0, model.top(start) > model.full - viewport.height {
                // The final rows can be shorter than estimated. AppKit clamps
                // the viewport upwards when the page shrinks. Fill that gap
                // now so the first upward gesture moves already measured text.
                start -= 1
                i = start
            } else {
                break
            }
            if tiles[i] == nil {
                #if LEAF_BENCH
                    let tileStart = CACurrentMediaTime()
                #endif
                let block = model.pieces[i].block
                let tile: Tile
                let rowKey = spareRows[block]?.isEmpty == false ? block : -1
                if let row = spareRows[rowKey]?.last, row.reuseRow(at: i) {
                    spareRows[rowKey]?.removeLast()
                    tile = row
                    #if LEAF_BENCH
                        reusedRows += 1
                    #endif
                } else if let text = spareText.last, text.reuseText(at: i) {
                    spareText.removeLast()
                    tile = text
                    #if LEAF_BENCH
                        reusedText += 1
                    #endif
                } else {
                    if let header = preparedHeader, header.index == i {
                        LayoutBudget.shared.release(self, .header)
                        preparedHeader = nil
                        #if LEAF_BENCH
                            headerUses += 1
                        #endif
                        header.slide?.sync(horizontal[block] ?? 0)
                        header.slide?.updateEdges()
                        header.updateSelection()
                        tile = header
                    } else {
                        tile = Tile(self, i)
                    }
                    if tile.codeWidth != nil, let band = bands[block] {
                        page.addSubview(tile, positioned: .below, relativeTo: band)
                    } else if tile.bandWidth == 0 {
                        page.addSubview(tile)
                    } else {
                        if bands[block] == nil {
                            let slide = Slide(
                                self, block: block,
                                frame: NSRect(x: left, y: 0, width: model.width, height: 1), width: tile.bandWidth
                            )
                            bands[block] = slide
                            page.addSubview(slide)
                        }
                        let slide = bands[block]!
                        tile.slide = slide
                        slide.canvas.addSubview(tile)
                    }
                    #if LEAF_BENCH
                        tileCount += 1
                        runCount += tile.texts.count
                    #endif
                }
                addedTile = true
                tiles[i] = tile
                model.measure(i, tile.frame.height)
                #if LEAF_BENCH
                    tileTime += CACurrentMediaTime() - tileStart
                #endif
            }
        }
        // At 120 Hz a short row often exits one or two callbacks before
        // another is needed. Keep at most two adjacent, inexpensive surfaces
        // at each edge, in their original position and with live metadata.
        // They can then be rebound in place, or reused on a direction change.
        let cushion = target != nil || interacting || RunView.poolSuspended ? 0 : 2
        func retire(_ tile: Tile) {
            let key = tile.index
            // Measuring shorter pieces may have extended the fill beyond
            // the old tail and already installed another tile at this index.
            guard cushion > 0, key < start || key >= end, key >= start - cushion, key < end + cushion,
                tile.frame.height <= 120, tile.texts.count == 1, tile.piece.range.length <= 512,
                tile.texts[0].spans.count <= 16,
                tile.bandWidth == 0 || (end > start && tile.piece.block == model.pieces[key < start ? start : end - 1].block)
            else {
                tile.detach()
                return
            }
            tiles[key] = tile
        }
        for tile in spareText { retire(tile) }
        for rows in spareRows.values {
            for row in rows { retire(row) }
        }
        resizePage()
        let desired = model.top(top) + diff
        if abs(desired - viewport.minY) > 0.9 { move(desired) }
        if destination != nil {
            destination?.top = viewport.minY
            destination?.anchor.y += Double(desired - viewport.minY)
        }
        var extents = [Int: BandExtent]()
        let bottom = viewport.maxY
        var inlineSlides = [Slide]()
        var codeWidths = [Int: CGFloat]()
        for (key, tile) in tiles {
            if key >= end && key <= tail {
                tile.detach()
                tiles.removeValue(forKey: key)
            } else {
                let origin = NSPoint(x: tile.bandWidth == 0 ? left : 0, y: model.top(key))
                if tile.bandWidth > 0 {
                    let block = tile.piece.block
                    // A prefetched row below a stacked cell must not pull
                    // the track over that cell. Keep the band for reuse.
                    let end = origin.y < bottom ? origin.y + tile.frame.height : 0
                    extents[block, default: BandExtent()].include(origin.y, end)
                } else if let width = tile.codeWidth {
                    let block = tile.piece.block
                    if width > model.width || bands[block] != nil {
                        codeWidths[block] = max(width, codeWidths[block] ?? 0)
                    }
                } else if let slide = tile.slide {
                    inlineSlides.append(slide)
                }
                if tile.frame.origin != origin { tile.setFrameOrigin(origin) }
            }
        }
        placeBands(extents, codeWidths: codeWidths, headers: inlineSlides, left: left)
        if cell != nil { updateCellOutline() }
        rebuilding = false
        if let header = preparedHeader, header.index < start - Self.headerLookahead || header.index > tail + 48 { discardHeader() }
        let y = viewport.minY
        if model.hasTables, !modelSource, !addedTile, target == nil, !interacting,
            preparedHeader == nil, !RunView.poolSuspended, window != nil,
            let previous = lastViewportY, y != previous, abs(y - previous) <= 80
        {
            approachHeader(from: y > previous ? end - 1 : start, by: y > previous ? 1 : -1)
        }
        lastViewportY = y
        refreshMarks()
        scheduleHeader()
        if target == nil { reportPosition() }
    }

    private struct BandExtent {
        var start = CGFloat.greatestFiniteMagnitude
        var end: CGFloat = 0
        mutating func include(_ top: CGFloat, _ bottom: CGFloat) {
            start = min(start, top)
            end = max(end, bottom)
        }
    }

    private func placeBands(_ ranges: [Int: BandExtent], codeWidths: [Int: CGFloat], headers: [Slide], left: CGFloat) {
        var extents = ranges
        // Width is discovered from mounted pieces only. Keep the largest
        // measurement while the block is mounted, so scrolling past a short
        // line never shortens the track or changes the horizontal position.
        for (block, width) in codeWidths {
            let gutter: CGFloat = block == -1 ? Tile.sourceGutter : 0
            if let band = bands[block] {
                if width - gutter > band.canvas.frame.width {
                    band.resizeCanvas(to: width - gutter, offset: horizontal[block] ?? 0)
                }
            } else {
                let frame = NSRect(x: left + gutter, y: 0, width: model.width - gutter, height: 1)
                let band = Slide(self, block: block, frame: frame, width: width - gutter)
                bands[block] = band
                page.addSubview(band)
            }
        }
        if !codeWidths.isEmpty {
            for tile in tiles.values where tile.codeWidth != nil {
                let block = tile.piece.block
                guard let band = bands[block] else { continue }
                if block == -1 {
                    let hidden = tile.frame.minY >= viewport.maxY - HorizontalControl.trackHeight
                    if tile.isHidden != hidden { tile.isHidden = hidden }
                }
                tile.mountCode(in: band)
                extents[block, default: BandExtent()].include(tile.codeTop, tile.frame.maxY)
            }
        }
        for (block, band) in bands {
            guard let range = extents[block] else {
                band.owner = nil
                band.removeFromSuperview()
                bands.removeValue(forKey: block)
                continue
            }
            let y = max(viewport.minY, range.start)
            let gutter: CGFloat = block == -1 ? Tile.sourceGutter : 0
            let end = block == -1 ? viewport.maxY : min(viewport.maxY, range.end)
            let h = end - y - HorizontalControl.trackHeight
            band.isHidden = h <= 0
            if h > 0 {
                band.place(NSRect(x: left + gutter, y: y, width: model.width - gutter, height: h))
            }
        }
        for slide in headers {
            let body = bands[slide.block]
            slide.placeHeader(above: body?.isHidden == false ? body : nil)
        }
        for band in bands.values { band.updateControl() }
    }

    private func reportPosition() {
        guard let doc, !model.pieces.isEmpty else { return }
        let distance = page.frame.height - viewport.height
        let atEnd = distance > 0 && viewport.minY > 0 && isAtEnd
        let block: Int
        if let destination {
            block = destination.block
        } else if atEnd, let last = model.lastHeadingBlock {
            // A short final section cannot reach the top of the viewport.
            // Keep capture() anchored to the real reading position for reflow.
            block = last
        } else {
            let pos = model.pieces[model.at(viewport.minY + 1)].range.location
            block = doc.block(at: model.source ? doc.position(sourceOffset: pos) : pos)
        }
        let progress = atEnd ? 1 : max(0, viewport.minY / max(1, distance))
        onPosition?(capture(), block, min(1, progress))
    }
    func resized(_ tile: Tile) {
        guard !rebuilding, tiles[tile.index] === tile else { return }
        // A reveal can put the viewport's top edge inside the preceding
        // placeholder. When that image shrinks, preserve the requested
        // text's screen coordinate instead of an offset in the placeholder.
        if let destination, abs(viewport.minY - destination.top) > 0.5 { self.destination = nil }
        let top = destination?.index ?? model.at(viewport.minY + 1)
        let diff = viewport.minY - model.top(top)
        rebuilding = true
        model.measure(tile.index, tile.frame.height)
        resizePage()
        let desired = model.top(top) + diff
        move(desired)
        if destination != nil {
            destination?.top = viewport.minY
            destination?.anchor.y += Double(desired - viewport.minY)
        }
        rebuilding = false
        scrolled()
        keepEndVisible()
        if tiles.values.allSatisfy({ $0.pending == 0 }) {
            os_signpost(.event, log: trace, name: "visible_enhancements_ready")
        }
    }
    func presented() {
        guard let doc, presentedID != doc.revision, !tiles.isEmpty else { return }
        presentedID = doc.revision
        scheduleHeader()
        DispatchQueue.main.async { [weak self] in
            guard let self, self.doc?.revision == doc.revision else { return }
            os_signpost(.event, log: trace, name: "first_content_presented")
            self.onRendered?(self.usesTextKit2)
        }
    }
    public func search(_ ranges: SearchHits, index: Int, jump: Bool) {
        matches = ranges
        current = index
        if jump && ranges.indices.contains(index) {
            // Only retained tiles need updating. Departing tiles are
            // recycled and new ones get the highlights during layout.
            let previous = tiles
            self.jump(to: ranges[index].location, y: viewport.height * 0.28, flash: false)
            for (key, tile) in tiles where previous[key] === tile { tile.updateSelection() }
        } else {
            for tile in tiles.values { tile.updateSelection() }
        }
    }
    public func selectAll(_ entire: Bool) {
        takeFocus()
        if entire { cell = nil }
        let r = entire ? nil : cell
        base = r?.location ?? 0
        focus = r.map(NSMaxRange) ?? model.text.length
        changedSelection()
    }
    func copySelection() {
        if selection.length > 0 { copyRange(selection) }
    }
    func copyFormulas(_ items: [String]) {
        if items.count == 1 { return copyFormula(items[0]) }
        copyTeXGroup(background: items.reduce(0, { $0 + $1.utf8.count + 1 }) > 256 * 1024) {
            items.joined(separator: "\n")
        }
    }
    func copyTeXGroup(background: Bool, _ prepare: @escaping () -> String) {
        copyKind = .formula
        if background, let onLargeCopy { onLargeCopy(prepare) }
        else { onCopy?(prepare()) }
    }
    func copyFormula(_ tex: String) {
        copyString(tex, as: .formula)
    }
    func copyString(_ value: String, as kind: CopyKind) {
        copyKind = kind
        if let onLargeCopy, value.utf8.count > 256 * 1024 {
            onLargeCopy { value }
        } else {
            onCopy?(value)
        }
    }
    func copyTable(_ grid: Grid) {
        copyKind = .markdownTable
        if grid.byteCount > 262144 {
            if let onLargeByteCopy { return onLargeByteCopy { grid.markdownUTF8(cancelled: $0) } }
            if let onLargeCopy { return onLargeCopy { grid.markdown } }
        }
        onCopy?(grid.markdown)
    }
    func copyRange(_ range: NSRange, as kind: CopyKind = .text) {
        guard let doc else { return }
        copyKind = kind
        let raw = model.source
        let large = doc.needsBackgroundCopy(range, sourceMode: raw)
        if large, let onLargeByteCopy {
            if raw {
                let source = doc.source
                return onLargeByteCopy { source.copyUTF8(range, cancelled: $0) }
            }
            return onLargeByteCopy { doc.copyUTF8(range, cancelled: $0) }
        }
        let prepare = { raw ? doc.source.substring(range) : doc.copy(range) }
        if large, let onLargeCopy { return onLargeCopy(prepare) }
        onCopy?(prepare())
    }
    /// A table's keyboard cursor can be active with no text selected.
    @discardableResult public func cancelSelection() -> Bool {
        guard !interacting, selection.length > 0 || cell != nil else { return false }
        cell = nil
        base = focus
        changedSelection()
        return true
    }

    func changedSelection() {
        markRail?.dismissSelectionToolbar()
        refreshMarks()
        parkedSelection = nil
        for tile in tiles.values { tile.updateSelection(onlySelection: true) }
        if cell != nil { updateCellOutline() }
        onBusy?(isHoldingRevision)
    }
    // Dragging from a cell preserves its boundaries. A document selection
    // extending into the table always includes the complete semantic table.
    func extend(to raw: Int) {
        let proposed = max(0, min(model.text.length, raw))
        if let cell {
            focus = max(cell.location, min(NSMaxRange(cell), proposed))
            return
        }
        focus = proposed
        guard !model.source, let doc, !doc.blocks.isEmpty, focus != base else { return }
        let block = doc.blocks[doc.block(at: focus)]
        guard case .table = block.kind else { return }
        if base <= block.range.location, focus >= block.range.location {
            focus = NSMaxRange(block.range)
        } else if base >= NSMaxRange(block.range), focus <= NSMaxRange(block.range) {
            focus = block.range.location
        }
    }
    // Insertion points on the two sides of a table are distinct. Snapping
    // the moving end like a mouse hit would trap it when reversing direction.
    private func adjacentPosition(back: Bool, vertical: Bool, word: Bool) -> Int {
        let probe = back ? focus - 1 : focus
        guard probe >= 0, probe < model.text.length else { return focus }
        if cell == nil, !model.source, let doc, !doc.blocks.isEmpty {
            let block = doc.blocks[doc.block(at: probe)]
            if case .table = block.kind, NSLocationInRange(probe, block.range) {
                return back ? block.range.location : NSMaxRange(block.range)
            }
        }
        if vertical, let target = verticalPosition(back: back) { return target }
        if !vertical, let target = horizontalTarget(back: back, word: word, probe: probe) {
            if word, cell == nil, !model.source, !doc.blocks.isEmpty {
                let block = doc.blocks[doc.block(at: back ? target : max(0, target - 1))]
                if case .table = block.kind, target > block.range.location, target < NSMaxRange(block.range) {
                    return back ? block.range.location : NSMaxRange(block.range)
                }
            }
            return target
        }
        let r = model.text.rangeOfComposedCharacterSequence(at: probe)
        return back ? r.location : NSMaxRange(r)
    }

    private func verticalPosition(back: Bool) -> Int? {
        let index = model.index(focus)
        guard let tile = tiles[index],
            let run = tile.texts.first(where: {
                focus >= $0.range.location && focus <= NSMaxRange($0.range)
            })
        else { return nil }
        let local = run.range.length == 0 ? run.bounds : run.rect(at: focus)
        guard local.height > 0 else { return nil }
        let rect = run.convert(local, to: page)
        if verticalColumn == nil {
            // At a bidi boundary the leading edge can be on either side.
            // Probe just inside the glyph to avoid the neighbouring run.
            let dx = min(0.25, local.width / 4)
            let left = NSPoint(x: local.minX + dx, y: local.midY)
            let nearLeft = run.characterIndexForInsertion(at: left)
            verticalColumn = nearLeft == focus - run.range.location ? rect.minX + dx : rect.maxX - dx
        }
        guard let x = verticalColumn else { return nil }
        let bounds = run.convert(run.bounds, to: page)
        var y = rect.midY + (back ? -rect.height : rect.height)
        if y < bounds.minY || y >= bounds.maxY {
            if let cell { return back ? cell.location : NSMaxRange(cell) }
            let next = index + (back ? -1 : 1)
            guard model.pieces.indices.contains(next) else { return back ? 0 : model.text.length }
            // Rows of a table are never partial document-level selections.
            let piece = model.pieces[next]
            if piece.block >= 0, !model.source, case .table = doc.blocks[piece.block].kind {
                let table = doc.blocks[piece.block].range
                return back ? table.location : NSMaxRange(table)
            }
            guard let other = tiles[next]?.texts.first else { return nil }
            let end = back ? NSMaxRange(other.range) - 1 : other.range.location
            let edge = other.range.length == 0 ? other.bounds : other.rect(at: end)
            y = other.convert(edge, to: page).midY
        }
        let target = hit(NSPoint(x: x, y: y)).0
        return (back ? target < focus : target > focus) ? target : nil
    }

    private func keyboardMove(back keyBack: Bool, shift: Bool, command: Bool, vertical: Bool, word: Bool) {
        let back = vertical || command ? keyBack : horizontalBack(left: keyBack)
        let continuing = !vertical && !command && selection.length == 0 ? selectionRTL : nil
        if shift && selection.length == 0 && cell == nil && !model.source && !doc.blocks.isEmpty {
            let block = doc.blocks[doc.block(at: focus)]
            if case .table = block.kind, NSLocationInRange(focus, block.range), focus != block.range.location {
                base = back ? NSMaxRange(block.range) : block.range.location
            }
        }
        let target: Int
        if command {
            target = back ? 0 : model.text.length
        } else if !shift && selection.length > 0 {
            target = back ? selection.location : NSMaxRange(selection)
        } else {
            target = adjacentPosition(back: back, vertical: vertical, word: word)
        }
        let column = vertical && !command ? verticalColumn : nil
        if let cell {
            focus = min(NSMaxRange(cell), max(cell.location, target))
        } else {
            focus = target
        }
        if !shift {
            base = focus
            selectionRTL = continuing
        }
        verticalColumn = column
        let index = model.index(focus)
        if let tile = tiles[index], tile.frame.intersects(viewport),
            tile.texts.first(where: { NSLocationInRange(focus, $0.range) }).map({
                let rect = $0.convert($0.rect(at: focus), to: page)
                let bottom = viewport.maxY - (tile.slide == nil ? 0 : HorizontalControl.trackHeight)
                return rect.minY >= viewport.minY && rect.maxY <= bottom
            }) ?? true
        {
            tile.reveal(focus, flash: false)
        } else {
            navigated()
            let logical = modelSource ? doc.position(sourceOffset: focus) : focus
            position(
                focus, y: back ? 24 : max(20, viewport.height - 3 * style.size), reveal: true, flash: false,
                destination: logical)
        }
        // The owner may apply a staged revision as soon as selection collapses.
        changedSelection()
    }

    func handle(_ event: NSEvent) -> Bool {
        guard !model.pieces.isEmpty else { return false }
        let shift = event.modifierFlags.contains(.shift)
        let cmd = event.modifierFlags.contains(.command)
        let step = style.size * style.spacing
        if cmd && !shift && event.modifierFlags.contains(.option) && !event.modifierFlags.contains(.control),
            (123...126).contains(event.keyCode), cell != nil
        {
            // A disabled edge command can fall through the menu. Do not let
            // Command-arrow jump to the end of the selection in that case.
            let commands: [TableCommand] = [.left, .right, .down, .up]
            performTableCommand(commands[Int(event.keyCode) - 123])
            return true
        }
        if (event.keyCode == 123 || event.keyCode == 124) && !shift && !cmd
            && event.modifierFlags.contains(.option) && !event.modifierFlags.contains(.control)
        {
            // Prefer the wide block occupying the most space on screen.
            var candidate: Slide?
            var best: CGFloat = 0
            for tile in tiles.values {
                guard let slide = tile.slide, !slide.isHidden else { continue }
                let height = slide.convert(slide.bounds, to: page).intersection(viewport).height
                if height > best {
                    best = height
                    candidate = slide
                }
            }
            if let candidate {
                candidate.pageAcross(forward: event.keyCode == 124)
                return true
            }
        }
        switch event.keyCode {
        case 53:
            if !cancelSelection(), parkedSelection != nil { changedSelection() }
        case 115:
            navigated()
            move(0)
        case 119:
            navigated(leaveEnd: false)
            bottom()
        case 49 where shift, 116:
            navigated()
            move(viewport.minY - viewport.height + step)
        case 121, 49:
            navigated(leaveEnd: false)
            move(viewport.minY + viewport.height - step)
        case 125 where !shift, 126 where !shift:
            let down = event.keyCode == 125
            navigated(leaveEnd: !down)
            if cmd { if down { bottom() } else { move(0) } } else { move(viewport.minY + (down ? step : -step)) }
        case 123, 124, 125, 126:
            keyboardMove(
                back: event.keyCode == 123 || event.keyCode == 126, shift: shift, command: cmd,
                vertical: event.keyCode >= 125, word: event.keyCode < 125 && event.modifierFlags.contains(.option))
        default: return false
        }
        return true
    }
    func hit(_ point: NSPoint) -> (Int, RunView?) {
        guard !model.pieces.isEmpty else { return (0, nil) }
        if point.y < model.top(0) { return (0, nil) }
        if point.y >= model.top(model.pieces.count) { return (model.text.length, nil) }
        let n = model.at(point.y)
        guard let tile = tiles[n] else { return (model.pieces[n].range.location, nil) }
        let t = tile.texts.min { a, b in
            @MainActor func distance(_ text: RunView) -> CGFloat {
                let p = text.convert(point, from: page)
                return max(0, -p.x, p.x - text.bounds.width)
            }
            return distance(a) < distance(b)
        }
        guard let t else { return (tile.piece.range.location, nil) }
        let p = t.convert(point, from: page)
        if model.source && point.x < tile.frame.minX + Tile.sourceGutter { return (t.range.location, nil) }
        if p.y < 0 { return (t.range.location, nil) }
        if p.y >= t.bounds.height { return (NSMaxRange(t.range), nil) }
        let local = t.characterIndexForInsertion(at: p)
        let i = min(local, t.range.length)
        let boundary =
            i == t.range.length ? i : (t.string as NSString).rangeOfComposedCharacterSequence(at: i).location
        return (t.range.location + boundary, t)
    }
    // A source line consisting solely of ASCII cannot contain U+2029.
    // Use its precomputed CR/LF boundaries, even for a multi-megabyte line.
    func paragraph(at position: Int) -> NSRange {
        if model.source {
            let source = doc.source
            let lines = source.lineOffsets
            let i = lines.floorIndex(position)
            let start = lines[i]
            let end = i + 1 < lines.count ? lines[i + 1] : model.text.length
            let byteEnd = i + 1 < lines.count ? source.lineBytes[i + 1] : source.size
            if byteEnd - source.lineBytes[i] == end - start {
                return NSRange(location: start, length: end - start)
            }
            if end - start < 4096 { return model.text.paragraphRange(for: NSRange(location: position, length: 0)) }
        } else if doc.blocks.isEmpty || doc.blocks[doc.block(at: position)].range.length < 4096 {
            return model.text.paragraphRange(for: NSRange(location: position, length: 0))
        }
        // Long Unicode paragraphs can contain U+2029 inside a physical
        // line. Search outward in bounded chunks. U+2028 is a soft break.
        let text = model.text
        let size = 8192
        return withUnsafeTemporaryAllocation(of: UInt16.self, capacity: size) { buffer in
            let units = buffer.baseAddress!
            func separator(_ c: UInt16) -> Bool { c == 10 || c == 13 || c == 0x2029 }
            let crlf = position > 0 && position < text.length && text.character(at: position) == 10
                && text.character(at: position - 1) == 13
            let pivot = crlf ? position - 1 : position
            var lo = pivot
            while lo > 0 {
                let count = min(lo, size)
                lo -= count
                text.getCharacters(units, range: NSRange(location: lo, length: count))
                if let i = buffer.prefix(count).lastIndex(where: separator) {
                    lo += i + 1
                    break
                }
            }
            var hi = pivot
            while hi < text.length {
                let count = min(text.length - hi, size)
                text.getCharacters(units, range: NSRange(location: hi, length: count))
                if let i = buffer.prefix(count).firstIndex(where: separator) {
                    hi += i + 1
                    if units[i] == 13, hi < text.length, text.character(at: hi) == 10 { hi += 1 }
                    break
                }
                hi += count
            }
            return NSRange(location: lo, length: hi - lo)
        }
    }

    private func tableRange(containing position: Int) -> NSRange? {
        guard model.hasTables, !model.source, cell == nil, !doc.blocks.isEmpty else { return nil }
        let block = doc.blocks[doc.block(at: position)]
        guard case .table = block.kind, NSLocationInRange(position, block.range) else { return nil }
        return block.range
    }

    // A double- or triple-click drag keeps the complete original word or
    // paragraph, including when the moving end crosses the anchor. Cache
    // only ranges, never text views or strings from a recycled page.
    private func pointerUnit(_ gesture: PointerGesture, at p: Int, run: RunView?) -> NSRange {
        if let anchor = gesture.anchor, NSLocationInRange(p, anchor) { return anchor }
        if let last = gesture.last, NSLocationInRange(p, last) { return last }
        let range: NSRange
        if p >= model.text.length {
            return NSRange(location: model.text.length, length: 0)
        } else if let cell, !NSLocationInRange(p, cell) {
            return NSRange(location: p < cell.location ? cell.location : NSMaxRange(cell), length: 0)
        } else if let table = tableRange(containing: p) {
            range = table
        } else if gesture.clicks >= 3 {
            range = paragraph(at: p)
        } else if let run, NSLocationInRange(p, run.range) {
            range = run.word(at: p)
        } else {
            return NSRange(location: p, length: 0)
        }
        let safe = cell.map { NSIntersectionRange($0, range) } ?? range
        guard NSLocationInRange(p, safe) else { return NSRange(location: p, length: 0) }
        gesture.last = safe
        return safe
    }

    func drag(at point: NSPoint) {
        #if LEAF_BENCH
            let start = CACurrentMediaTime()
            defer { dragSample?((CACurrentMediaTime() - start) * 1000) }
        #endif
        guard !model.pieces.isEmpty else { return }
        var local = point
        let old = viewport.minY
        let low = viewport.minY + 12
        let high = viewport.maxY - 12
        if local.y < low || local.y > high {
            let delta = local.y < low ? max(-60, local.y - low) : min(60, local.y - high)
            navigated(leaveEnd: delta < 0)
            move(old + delta)
            local.y = min(viewport.maxY - 1, max(viewport.minY, local.y + viewport.minY - old))
        }
        let previous = selection
        let (insertion, run) = hit(local)
        if let pointer, let anchor = pointer.anchor {
            let p = run.map { $0.glyph(at: $0.convert(local, from: page), insertion: insertion) } ?? insertion
            let unit = pointerUnit(pointer, at: p, run: run)
            if unit.location < anchor.location {
                base = NSMaxRange(anchor)
                focus = unit.location
            } else {
                base = anchor.location
                focus = max(NSMaxRange(anchor), NSMaxRange(unit))
            }
        } else {
            extend(to: insertion)
        }
        if previous != selection { changedSelection() }
    }
    func track(_ event: NSEvent) {
        guard let window, !model.pieces.isEmpty, pointer == nil else { return }
        let gesture = PointerGesture(event.clickCount)
        pointer = gesture
        let visible = window.isVisible
        let key = window.isKeyWindow
        var release: NSPoint?
        var dragged = false
        defer {
            if pointer === gesture {
                pointer = nil
                interacting = false
                changedSelection()
                if let release { showSelectionToolbar(at: release, multiClick: event.clickCount > 1 && !dragged) }
            }
        }
        navigated(leaveEnd: false)
        takeFocus()
        guard pointer === gesture else { return }
        let start = page.convert(event.locationInWindow, from: nil)
        let (insertion, t) = hit(start)
        let p = event.clickCount >= 2
            ? t.map { $0.glyph(at: $0.convert(start, from: page), insertion: insertion) } ?? insertion
            : insertion
        interacting = true
        let openSeparately = event.clickCount == 1 && event.modifierFlags.contains(.command)
            && !event.modifierFlags.contains(.shift)
        func beginSelection() {
            if !event.modifierFlags.contains(.shift) {
                cell = t?.cellRange(at: p)
                base = p
            }
            extend(to: p)
            if event.clickCount >= 2 {
                let range = pointerUnit(gesture, at: p, run: t)
                if range.length > 0 {
                    gesture.anchor = range
                    base = range.location
                    focus = NSMaxRange(range)
                }
            }
            changedSelection()
        }
        // Keep the original selection when opening a reference separately.
        // If the gesture becomes a drag, select from the actual pointer-down.
        if openSeparately { onBusy?(true) } else { beginSelection() }
        var point = event.locationInWindow
        NSEvent.startPeriodicEvents(afterDelay: 0.25, withPeriod: 1 / 60)
        defer { NSEvent.stopPeriodicEvents() }
        while pointer === gesture, let e = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp, .periodic]) {
            guard pointer === gesture, self.window === window,
                  !visible || window.isVisible, !key || window.isKeyWindow else { return }
            if e.type == .leftMouseUp {
                if dragged {
                    autoreleasepool { drag(at: page.convert(e.locationInWindow, from: nil)) }
                } else if event.clickCount == 1, openSeparately || selection.length == 0,
                          let t, t.reader === self, t.window === window {
                    if !t.activate(at: t.convert(start, from: page), newTab: openSeparately) {
                        markRail?.openNote(after: event)
                    }
                }
                if !openSeparately || dragged { release = e.locationInWindow }
                return
            }
            if e.type == .leftMouseDragged {
                if !dragged && openSeparately {
                    beginSelection()
                    guard pointer === gesture else { return }
                }
                dragged = true
                point = e.locationInWindow
            }
            if !dragged { continue }
            let local = page.convert(point, from: nil)
            if e.type != .periodic || local.y < viewport.minY + 12 || local.y > viewport.maxY - 12 {
                // The tracking loop can run for minutes without returning to
                // the application event pool. Drain TextKit temporaries per tick.
                autoreleasepool { drag(at: local) }
            }
        }
    }
}
