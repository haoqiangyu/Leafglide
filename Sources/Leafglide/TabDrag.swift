import AppKit
import ReaderCore

extension Desk {
    /// Slots are gaps in the original order, including the gap after the last tab.
    @discardableResult
    func moveTab(_ tab: Tab, to destination: Desk, slot: Int) -> Bool {
        guard let index = tabs.firstIndex(where: { $0 === tab }),
              (0...destination.tabs.count).contains(slot),
              window?.attachedSheet == nil, destination.window?.attachedSheet == nil else { return false }
        openingIntent = UUID()
        if destination === self {
            let target = slot > index ? slot - 1 : slot
            if target != index {
                var order = tabs
                order.remove(at: index)
                order.insert(tab, at: target)
                tabs = order
            }
            activate(tab)
        } else {
            // Switch before removal so stop() parks selections, history and
            // the last readable revision. A move never enters Reopen Closed.
            let emptied = tabs.count == 1
            if tab === active {
                if emptied { tabs.append(Tab()) }
                let adjacent = index + 1 < tabs.count ? index + 1 : index - 1
                activate(tabs.first { $0 === tab.openedFrom && $0 !== tab } ?? tabs[adjacent])
            }
            tabs.remove(at: index)
            tab.openedFrom = nil
            for sibling in tabs where sibling.openedFrom === tab { sibling.openedFrom = nil }
            if destination.tabs.count == 1 && destination.active.url == nil {
                destination.tabs = [tab]
            } else {
                destination.tabs.insert(tab, at: slot)
            }
            destination.activate(tab)
            if emptied && folder.ref != nil { showFolder() }
            if emptied && folder.ref == nil && openings.isEmpty && drops.isEmpty { window?.close() }
        }
        destination.window?.makeKeyAndOrderFront(nil)
        library.save()
        return true
    }
}

/// Only a live in-process drag can move a tab. Do not export a URL, bookmark
/// or text to the pasteboard, or route a tab through Finder's file importer.
@MainActor final class TabDrag: NSObject, NSDraggingSource {
    static let type = NSPasteboard.PasteboardType("app.leafglide.reader.tab")
    private static var current: TabDrag?
    weak var origin: Desk?
    let tab: Tab
    private var targets = [TabDropSurface]()

    init(origin: Desk, tab: Tab) {
        self.origin = origin
        self.tab = tab
    }

    func begin(in view: NSView, event: NSEvent) {
        guard Self.current == nil, let origin else { return }
        let item = NSPasteboardItem()
        item.setString(tab.id.uuidString, forType: Self.type)
        let drag = NSDraggingItem(pasteboardWriter: item)
        let rect = view.bounds
        let image = NSImage(size: rect.size, flipped: false) { bounds in
            NSColor.windowBackgroundColor.setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 7, yRadius: 7).fill()
            let style = NSMutableParagraphStyle()
            style.lineBreakMode = .byTruncatingMiddle
            (self.tab.name as NSString).draw(
                in: bounds.insetBy(dx: 12, dy: 10),
                withAttributes: [.font: NSFont.systemFont(ofSize: 12, weight: .medium),
                                 .foregroundColor: NSColor.labelColor, .paragraphStyle: style])
            return true
        }
        drag.setDraggingFrame(rect, contents: image)
        Self.current = self
        for desk in app.desks {
            guard let content = desk.window?.contentView, desk.window?.attachedSheet == nil,
                  desk.jump == nil else { continue }
            let surface = TabDropSurface(frame: content.bounds)
            surface.desk = desk
            surface.autoresizingMask = [.width, .height]
            surface.registerForDraggedTypes([Self.type])
            content.addSubview(surface)
            targets.append(surface)
        }
        origin.window?.makeKeyAndOrderFront(nil)
        view.beginDraggingSession(with: [drag], event: event, source: self)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext)
        -> NSDragOperation { context == .withinApplication ? .move : [] }

    func ignoreModifierKeys(for session: NSDraggingSession) -> Bool { true }

    func draggingSession(_ session: NSDraggingSession, endedAt point: NSPoint, operation: NSDragOperation) {
        for target in targets { target.removeFromSuperview() }
        targets.removeAll()
        Self.current = nil
    }
}

@MainActor final class TabDropSurface: NSView {
    weak var desk: Desk?
    private var marker = NSRect.zero {
        didSet { if oldValue != marker { needsDisplay = true } }
    }
    private var lastScroll: TimeInterval = 0
    override func draw(_ dirtyRect: NSRect) {
        guard !marker.isEmpty, let desk else { return }
        desk.library.style.greenAccent.set()
        let line = NSBezierPath(roundedRect: marker, xRadius: 2, yRadius: 2)
        if marker.width < 5 {
            line.fill()
        } else {
            line.lineWidth = 3
            line.stroke()
        }
    }

    private func slot(_ sender: NSDraggingInfo, scroll: Bool) -> Int? {
        guard let drag = sender.draggingSource as? TabDrag, let origin = drag.origin else { return nil }
        return slot(at: sender.draggingLocation, from: origin, scroll: scroll)
    }

    func slot(at location: NSPoint, from origin: Desk, scroll: Bool) -> Int? {
        marker = .zero
        guard let desk, window?.attachedSheet == nil, desk.jump == nil,
              app.desks.contains(where: { $0 === origin }), app.desks.contains(where: { $0 === desk })
        else { return nil }
        let point = convert(location, from: nil)
        let rtl = desk.library.language.rightToLeft
        if desk.showsTabs, let first = desk.tabSurfaces.allObjects.first(where: {
            $0.window === window && $0.visibleRect.intersects($0.bounds) && $0.id != nil
        }), let id = first.id, let index = desk.tabs.firstIndex(where: { $0.id == id }) {
            let rect = convert(first.bounds, from: first)
            let strip = first.enclosingScrollView
            let viewport = strip.map { convert($0.bounds, from: $0) } ?? bounds
            if abs(point.y - rect.midY) <= 23 && point.x >= viewport.minX && point.x <= viewport.maxX {
                let stride = rect.width + 4
                let direction: CGFloat = rtl ? -1 : 1
                let distance = (point.x - rect.midX) * direction
                let gap = min(desk.tabs.count, max(0, index + Int(floor(distance / stride)) + 1))
                let x = rect.midX + (CGFloat(gap - index) - 0.5) * stride * direction
                marker = NSRect(x: min(viewport.maxX - 3, max(viewport.minX, x - 1.5)),
                                y: rect.midY - 17, width: 3, height: 34)
                if scroll, let clip = strip?.contentView, CACurrentMediaTime() - lastScroll > 0.08 {
                    let delta: CGFloat = point.x < viewport.minX + 22 ? -1 : point.x > viewport.maxX - 22 ? 1 : 0
                    if delta != 0 {
                        lastScroll = CACurrentMediaTime()
                        let next = clip.constrainBoundsRect(clip.bounds.offsetBy(dx: delta * 28, dy: 0))
                        clip.scroll(to: next.origin)
                        strip?.reflectScrolledClipView(clip)
                    }
                }
                return gap
            }
        }
        // A different window also accepts the tab on its reading or start page.
        guard origin !== desk else { return nil }
        marker = bounds.insetBy(dx: 4, dy: 4)
        return desk.tabs.count
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        slot(sender, scroll: true) == nil ? [] : .move
    }
    override func draggingExited(_ sender: NSDraggingInfo?) { marker = .zero }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let desk, let drag = sender.draggingSource as? TabDrag, let origin = drag.origin,
              let gap = slot(sender, scroll: false) else { return false }
        return origin.moveTab(drag.tab, to: desk, slot: gap)
    }
}
