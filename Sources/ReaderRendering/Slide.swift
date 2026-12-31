import AppKit

/// Clip the real text inside its page. The overlay only supplies native
/// horizontal input and the scroller. It never owns any document content.
final class Slide: NSClipView {
    weak var owner: ReadingView? {
        didSet { if owner == nil { control?.releaseSlide() } }
    }
    fileprivate(set) weak var control: HorizontalControl?
    var hasHorizontalScroller: Bool { control?.horizontalScroller != nil && control?.isHidden == false }
    func updateControl() {
        guard let owner, !isHidden, tableBody == nil, isDescendant(of: owner.page) else {
            control?.releaseSlide()
            return
        }
        let scroll = owner.scrollView
        var region = convert(bounds, to: owner.page)
        guard region.intersects(owner.viewport) else {
            control?.releaseSlide()
            return
        }
        region.origin.y = region.maxY
        region.size.height = HorizontalControl.trackHeight
        region = owner.page.convert(region, to: scroll).intersection(scroll.contentView.frame)
        guard region.width > 0, region.height > 0 else {
            control?.releaseSlide()
            return
        }
        let bar = control ?? scroll.acquireHorizontalControl()
        bar.bind(self, region: region)
    }
    let block: Int
    let canvas = Flipped()
    private var syncing = false
    var onEdges: ((Bool, Bool) -> Void)?
    // The title actions stay fixed. Forward horizontal wheel gestures over
    // the header to the body so only one native scroller owns momentum.
    private(set) weak var tableBody: Slide?
    func placeHeader(above body: Slide?) {
        guard let owner, let tile = superview else { return }
        tableBody = body
        // A very tall header may occupy the whole viewport. Only clip its
        // last visible pixels while it owns the track. Restore the full
        // height as soon as the data band takes over.
        let top = tile.convert(frame.origin, to: owner.page).y
        let available = owner.viewport.maxY - top - HorizontalControl.trackHeight
        let height = body == nil ? min(canvas.frame.height, max(0, available)) : canvas.frame.height
        if frame.height != height {
            syncing = true
            setFrameSize(NSSize(width: frame.width, height: height))
            syncing = false
            sync(owner.horizontal[block] ?? 0)
        }
        updateControl()
    }
    func updateEdges() {
        onEdges?(bounds.minX > 0.5, bounds.maxX < canvas.frame.width - 0.5)
    }
    func pageAcross(forward: Bool) {
        let amount = max(40, floor(bounds.width * 0.8))
        sync(bounds.minX + (forward ? amount : -amount))
        moved()
    }

    init(_ reader: ReadingView, block: Int, frame: NSRect, width: CGFloat) {
        self.block = block
        super.init(frame: frame)
        drawsBackground = false
        clipsToBounds = true
        canvas.frame = NSRect(x: 0, y: 0, width: width, height: frame.height)
        documentView = canvas
        owner = reader
        sync(reader.horizontal[block] ?? 0)
        postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(
            self, selector: #selector(moved), name: NSView.boundsDidChangeNotification, object: self)
        #if LEAF_BENCH
            reader.slidesCreated += 1
        #endif
    }
    required init?(coder: NSCoder) { fatalError() }
    deinit { NotificationCenter.default.removeObserver(self) }

    override func scrollWheel(with event: NSEvent) {
        if abs(event.scrollingDeltaY) > abs(event.scrollingDeltaX) {
            owner?.scrollView.scrollWheel(with: event)
        } else if let tableBody {
            tableBody.scrollWheel(with: event)
        } else {
            control?.scrollWheel(with: event)
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        // A stacked long cell is laid out directly on the page. The transparent
        // space between rows of the same band must not intercept its clicks.
        if hit === canvas, superview === owner?.page { return nil }
        return hit
    }

    func sync(_ x: CGFloat) {
        let target = max(0, min(canvas.frame.width - bounds.width, x))
        guard bounds.origin != NSPoint(x: target, y: 0) else { return }
        syncing = true
        scroll(to: NSPoint(x: target, y: 0))
        control?.sync()
        syncing = false
        updateEdges()
    }

    func resizeCanvas(to width: CGFloat, offset: CGFloat) {
        syncing = true
        if canvas.frame.width != width {
            canvas.setFrameSize(NSSize(width: width, height: canvas.frame.height))
        }
        syncing = false
        sync(offset)
    }
    func showCell(at x: CGFloat, width: CGFloat) {
        let visible = bounds
        if x < visible.minX || width >= visible.width {
            sync(x)
        } else if x + width > visible.maxX {
            sync(x + width - visible.width)
        } else { return }
        moved()
    }
    func reveal(_ x: CGFloat) {
        sync(x - bounds.width * 0.4)
        moved()
    }

    @objc private func moved() {
        guard !syncing, let owner else { return }
        control?.sync()
        updateEdges()
        let x = bounds.minX
        guard owner.horizontal[block] != x else { return }
        owner.markRail?.dismissSelectionToolbar()
        owner.didPan(block, x: x, width: bounds.width)
        defer { if owner.markRail?.hasInk == true || owner.markRail?.hasContent == true { owner.refreshMarks() } }
        guard let doc = owner.doc, doc.blocks.indices.contains(block), case .table = doc.blocks[block].kind else { return }
        for other in owner.tiles.values where other.piece.block == block {
            if other.slide !== self { other.slide?.sync(x) }
            other.showColumns(in: bounds)
        }
    }

    /// Restrict the scroll surface to the part of the table on screen. Keep
    /// the row coordinates in the document's vertical coordinate system so
    /// slipping the band over the next rows never repositions every cell.
    func place(_ rect: NSRect) {
        guard frame != rect else { return }
        let x = bounds.minX
        let widthChanged = frame.width != rect.width
        syncing = true
        frame = rect
        if canvas.frame.height != rect.height {
            canvas.setFrameSize(NSSize(width: canvas.frame.width, height: rect.height))
        }
        canvas.setBoundsOrigin(NSPoint(x: 0, y: rect.minY))
        syncing = false
        sync(widthChanged ? owner?.horizontal[block] ?? x : x)
        if widthChanged, let owner {
            for tile in owner.tiles.values where tile.slide === self {
                tile.showColumns(in: bounds)
            }
        }
    }
}

/// A transparent native scroll view mounted on the long-lived reader surface.
/// Repeatedly attaching one to each new Page makes AppKit retain observation
/// state for the former ancestor chains. The empty extent mirrors the real
/// horizontal range and stays attached when pages change.
final class HorizontalControl: NSScrollView {
    // Fits the system scroller in the space after the last table
    // row. For a long block the track follows the bottom of the viewport.
    static let trackHeight = max(
        NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy),
        NSScroller.scrollerWidth(for: .regular, scrollerStyle: .overlay)
    ).rounded(.up) + 2
    private weak var slide: Slide?
    private let extent = Flipped()
    private var syncing = false
    private var tracking = false
    private var lastWheel = -Double.infinity
    override init(frame: NSRect) {
        super.init(frame: frame)
        automaticallyAdjustsContentInsets = false
        drawsBackground = false
        hasHorizontalScroller = true
        clipsToBounds = true
        autohidesScrollers = true
        horizontalScrollElasticity = .none
        verticalScrollElasticity = .none
        extent.setAccessibilityElement(false)
        documentView = extent
        let center = NotificationCenter.default
        contentView.postsBoundsChangedNotifications = true
        center.addObserver(self, selector: #selector(moved), name: NSView.boundsDidChangeNotification, object: contentView)
        center.addObserver(self, selector: #selector(began), name: NSScrollView.willStartLiveScrollNotification, object: self)
        center.addObserver(self, selector: #selector(ended), name: NSScrollView.didEndLiveScrollNotification, object: self)
    }
    required init?(coder: NSCoder) { fatalError() }
    deinit { NotificationCenter.default.removeObserver(self) }
    @objc private func began() { tracking = true }
    @objc private func ended() { tracking = false }
    var available: Bool {
        !tracking && ProcessInfo.processInfo.systemUptime - lastWheel > 0.4
    }
    override class var isCompatibleWithResponsiveScrolling: Bool { true }
    override func scrollWheel(with event: NSEvent) {
        guard let slide else { return }
        // The pointer can be over the native knob instead of the text.
        if abs(event.scrollingDeltaY) > abs(event.scrollingDeltaX) {
            slide.owner?.scrollView.scrollWheel(with: event)
        } else {
            lastWheel = ProcessInfo.processInfo.systemUptime
            super.scrollWheel(with: event)
        }
    }
    func bind(_ view: Slide, region: NSRect) {
        let size = NSSize(width: view.canvas.frame.width, height: region.height)
        guard slide !== view || frame != region || extent.frame.size != size else { return }
        syncing = true
        if slide !== view {
            slide = view
            view.control = self
            horizontalScroller?.setAccessibilityLabel(view.owner?.style.label("横向滚动", "Scroll horizontally"))
        }
        if frame != region { frame = region }
        if extent.frame.size != size { extent.setFrameSize(size) }
        if isHidden { isHidden = false }
        syncing = false
        sync()
    }
    func releaseSlide() {
        guard let slide else { return }
        slide.control = nil
        self.slide = nil
        isHidden = true
        // Never give the next block a live drag or a pending momentum sequence.
        guard !tracking, let surface = superview as? ReaderScroller else {
            removeFromSuperview()
            return
        }
        frame = .zero
        extent.setFrameSize(.zero)
        surface.parkHorizontalControl(self)
    }
    func sync() {
        guard !syncing, let slide, contentView.bounds.minX != slide.bounds.minX else { return }
        syncing = true
        contentView.scroll(to: NSPoint(x: slide.bounds.minX, y: 0))
        reflectScrolledClipView(contentView)
        syncing = false
    }
    @objc private func moved() {
        guard !syncing, let slide else { return }
        syncing = true
        slide.scroll(to: NSPoint(x: contentView.bounds.minX, y: 0))
        syncing = false
    }
    // Fall through to the text for clicks, drags, links and contextual menus.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard slide != nil, let hit = super.hitTest(point), let scroller = horizontalScroller,
              hit === scroller || hit.isDescendant(of: scroller) else { return nil }
        return hit
    }
}
