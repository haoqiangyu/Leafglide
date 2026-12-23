import SwiftUI

enum SidebarWidth {
    static let initial: CGFloat = 236
    static let minimum: CGFloat = 220
    static let maximum: CGFloat = 520
    // Keep the pane readable until the pointer crosses its midpoint. A small
    // gap on the way back prevents jitter while holding the divider there.
    static let collapseThreshold = minimum / 2
    static let reopenThreshold = collapseThreshold + 8
    private static let minimumReaderWidth: CGFloat = 460

    static var saved: CGFloat {
        get {
            let value = UserDefaults.standard.double(forKey: "sidebarWidth")
            return (minimum...maximum).contains(value) ? value : initial
        }
        set { UserDefaults.standard.set(newValue, forKey: "sidebarWidth") }
    }

    static func limit(in available: CGFloat) -> CGFloat {
        max(minimum, min(maximum, floor(available / 2), available - minimumReaderWidth))
    }
}

// Interpolate the space allocated to the sidebar. A plain animated
// SwiftUI frame can jump the neighbouring NSView straight to its final size.
private struct SidebarReveal: ViewModifier, Animatable {
    var width: CGFloat
    var preview: CGFloat = 0
    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { .init(width, preview) }
        set { (width, preview) = (newValue.first, newValue.second) }
    }
    func body(content: Content) -> some View {
        // A floating preview fades at full width. During a resize, clip from
        // the divider edge so the labels stay anchored and never reflow.
        content.frame(width: preview > 0 ? nil : max(0, width.rounded()), alignment: .leading).clipped()
    }
}

struct SidebarSplit<Side: View, Detail: View>: View {
    let available: Bool
    let visible: Bool
    private var expanded: Bool { available && visible }
    @Binding var preferredWidth: CGFloat
    @Binding var preview: Bool
    let canPreview: Bool
    let collapse: () -> Void
    @ViewBuilder let sidebar: Side
    @ViewBuilder let detail: Detail
    // Zero is a provisional collapse. Leave the splitter attached until mouse-up.
    @State private var dragWidth: CGFloat?
    @State private var closingWidth: CGFloat?
    @Environment(\.accessibilityReduceMotion) private var reducedMotion
    private var trackEdge: Bool { available && !visible && canPreview }

    var body: some View {
        GeometryReader { geometry in
            let limit = SidebarWidth.limit(in: geometry.size.width)
            let pinned = expanded && dragWidth != 0
            let floating = trackEdge && preview
            let shown = pinned || floating
            let proposed = shown ? dragWidth : closingWidth ?? dragWidth
            let width = min(max(SidebarWidth.minimum, proposed ?? preferredWidth), limit)
            let inset = pinned ? width : 0
            let animation: Animation? = reducedMotion ? nil : .timingCurve(0.22, 0.48, 0.28, 1, duration: 0.20)
            HStack(spacing: 0) {
                // Reserve space only for the pinned pane. The same sidebar fades
                // over the reader on hover without resizing its native scroll view.
                Color.clear
                    .modifier(SidebarReveal(width: inset))
                    .animation(animation, value: pinned)
                detail
            }
            .overlay(alignment: .leading) {
                sidebar
                    .frame(width: width)
                    .allowsHitTesting(shown)
                    .accessibilityHidden(!shown)
                    .modifier(SidebarReveal(width: inset, preview: floating ? 1 : 0))
                    .overlay(alignment: .trailing) { HStack(spacing: 0) { Divider() } }
                    .background {
                        Color(nsColor: .windowBackgroundColor)
                            .shadow(color: .black.opacity(floating ? 0.17 : 0), radius: 8, y: 2)
                    }
                    .overlay(alignment: .trailing) {
                        if expanded {
                            SidebarDivider(width: width, limit: limit) { value, finished in
                                if !finished {
                                    if dragWidth != value { dragWidth = value }
                                } else {
                                    if value == 0 {
                                        // Mouse-up can land mid-fade. Restore the saved
                                        // width only when the pane next becomes visible.
                                        closingWidth = width
                                        collapse()
                                    } else if value != min(preferredWidth, limit) {
                                        preferredWidth = value
                                    }
                                    dragWidth = nil
                                }
                            }
                            .frame(width: 10)
                            .padding(.trailing, -5)
                        }
                    }
                    .opacity(shown ? 1 : 0)
                    .animation(animation, value: pinned)
                    .animation(reducedMotion ? nil : .easeOut(duration: 0.15), value: floating)
            }
            .clipped()
            .background(alignment: .leading) {
                if trackEdge {
                    SidebarHover(preview: $preview).frame(width: floating ? width : 8)
                }
            }
        }
        .onChange(of: expanded) {
            dragWidth = nil
            if expanded { closingWidth = nil }
        }
        .onChange(of: preview) { if preview { closingWidth = nil } }
        .onChange(of: trackEdge) { if !trackEdge && preview { preview = false } }
    }
}

// Grow the edge target to the entire preview immediately, independent of the
// slide animation. Tracking must not intercept clicks or scrolling in the reader.
private struct SidebarHover: NSViewRepresentable {
    @Binding var preview: Bool

    func makeNSView(context: Context) -> Region { Region(frame: .zero) }
    func updateNSView(_ view: Region, context: Context) { view.preview = $preview }

    final class Region: NSView {
        var preview: Binding<Bool>?
        private var pending: DispatchWorkItem?

        override init(frame: NSRect) {
            super.init(frame: frame)
            clipsToBounds = true
        }
        required init?(coder: NSCoder) { nil }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            pending?.cancel()
            let center = NotificationCenter.default
            center.removeObserver(self, name: NSWindow.didResignKeyNotification, object: nil)
            guard let window else { return }
            center.addObserver(self, selector: #selector(dismiss),
                               name: NSWindow.didResignKeyNotification, object: window)
            guard trackingAreas.isEmpty else { return }
            var options: NSTrackingArea.Options = [.inVisibleRect, .activeInKeyWindow, .mouseEnteredAndExited]
            // Releasing a collapsed splitter at the edge should leave it closed.
            if bounds.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil)) {
                options.insert(.assumeInside)
            }
            addTrackingArea(NSTrackingArea(rect: .zero, options: options, owner: self, userInfo: nil))
        }

        @objc private func dismiss() {
            pending?.cancel()
            if preview?.wrappedValue == true { preview?.wrappedValue = false }
        }
        override func mouseEntered(with event: NSEvent) { schedule(true) }
        override func mouseExited(with event: NSEvent) { schedule(false) }
        private func schedule(_ show: Bool) {
            pending?.cancel()
            guard preview?.wrappedValue != show else { return }
            let work = DispatchWorkItem { [weak self] in
                guard let self, self.window != nil, !show || NSEvent.pressedMouseButtons == 0 else { return }
                self.preview?.wrappedValue = show
            }
            pending = work
            DispatchQueue.main.asyncAfter(deadline: .now() + (show ? 0.15 : 0.10), execute: work)
        }
    }
}

private struct SidebarDivider: NSViewRepresentable {
    let width: CGFloat
    let limit: CGFloat
    let resize: (CGFloat, Bool) -> Void

    func makeNSView(context: Context) -> Handle { Handle(self) }

    func updateNSView(_ view: Handle, context: Context) {
        view.model = self
        view.rtl = context.environment.layoutDirection == .rightToLeft
        view.setAccessibilityLabel(L("侧栏", "Sidebar"))
        view.setAccessibilityValue(width)
        view.setAccessibilityMaxValue(limit)
    }

    final class Handle: NSView {
        var model: SidebarDivider
        var rtl = false
        private var start: (x: CGFloat, width: CGFloat)?
        private var collapsed = false

        init(_ model: SidebarDivider) {
            self.model = model
            super.init(frame: .zero)
            setAccessibilityElement(true)
            setAccessibilityRole(.splitter)
            setAccessibilityOrientation(.vertical)
            setAccessibilityMinValue(SidebarWidth.minimum)
        }
        required init?(coder: NSCoder) { nil }

        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func resetCursorRects() {
            super.resetCursorRects()
            if #available(macOS 15, *) {
                addCursorRect(bounds, cursor: .frameResize(position: .right, directions: .all))
            } else {
                addCursorRect(bounds, cursor: .resizeLeftRight)
            }
        }

        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 {
                model.resize(SidebarWidth.initial, true)
                return
            }
            collapsed = false
            start = (event.locationInWindow.x, model.width)
        }
        override func mouseDragged(with event: NSEvent) { drag(event, finished: false) }
        override func mouseUp(with event: NSEvent) {
            drag(event, finished: true)
            start = nil
        }
        private func drag(_ event: NSEvent, finished: Bool) {
            guard let start else { return }
            let delta = (event.locationInWindow.x - start.x) * (rtl ? -1 : 1)
            let proposed = (start.width + delta).rounded()
            collapsed = proposed < (collapsed ? SidebarWidth.reopenThreshold : SidebarWidth.collapseThreshold)
            let width = collapsed ? 0 : min(model.limit, max(SidebarWidth.minimum, proposed))
            model.resize(width, finished)
        }
        override func accessibilityPerformIncrement() -> Bool {
            model.resize(min(model.limit, model.width + 20), true)
            return true
        }
        override func accessibilityPerformDecrement() -> Bool {
            model.resize(max(SidebarWidth.minimum, model.width - 20), true)
            return true
        }
    }
}
