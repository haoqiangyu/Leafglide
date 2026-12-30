import AppKit
import ReaderRendering

extension Desk {
    func zoom(_ preview: ImagePreview) {
        let existing = app.imageWindow
        let window = existing ?? ImageWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 650),
            styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        window.title = active.name
        window.appearance = self.window?.appearance
        window.matchColorSpace(to: preview)
        window.isReleasedWhenClosed = false
        window.contentMinSize = NSSize(width: 380, height: 220)
        window.delegate = app
        let viewer = ImageViewer(preview, size: window.contentLayoutRect.size)
        window.contentView = viewer
        window.initialFirstResponder = viewer
        window.makeFirstResponder(viewer)
        app.imageWindow = window
        if existing == nil { window.center() }
        window.makeKeyAndOrderFront(nil)
    }
}

extension App {
    var activeImage: ImageViewer? { NSApp.keyWindow?.contentView as? ImageViewer }
}

final class ImageWindow: NSWindow {
    // The scroll view can keep three full viewport surfaces. On wide-gamut
    // displays use sRGB backing only for a known 8-bit sRGB decode. Restore
    // the display profile for all other images, diagrams and vector math.
    func matchColorSpace(to preview: ImagePreview) {
        colorSpace = preview.usesStandardRGB ? .sRGB : nil
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if let viewer = contentView as? ImageViewer, viewer.shortcut(event) { return true }
        return super.performKeyEquivalent(with: event)
    }
}

private final class CenteredClip: NSClipView {
    override func constrainBoundsRect(_ proposedBounds: NSRect) -> NSRect {
        var result = super.constrainBoundsRect(proposedBounds)
        guard let frame = documentView?.frame else { return result }
        if frame.width < result.width { result.origin.x = frame.midX - result.width / 2 }
        if frame.height < result.height { result.origin.y = frame.midY - result.height / 2 }
        return result
    }
}

private class ImageCanvas: NSView {
    weak var viewer: ImageViewer?
    private var start: NSPoint?
    // Preserve vector drawing and the native display profile on this path.
    override func draw(_ dirtyRect: NSRect) {
        guard let image = viewer?.preview.image else { return }
        let tile = bounds.intersection(dirtyRect)
        guard !tile.isEmpty else { return }
        image.draw(in: tile, from: tile, operation: .sourceOver, fraction: 1)
    }
    override func resetCursorRects() {
        addCursorRect(visibleRect, cursor: visibleRect.contains(bounds) ? .pointingHand : .openHand)
    }
    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            viewer?.toggleSize(at: convert(event.locationInWindow, from: nil))
            return
        }
        start = event.locationInWindow
    }
    override func mouseDragged(with event: NSEvent) {
        guard let start, let viewer else { return }
        let next = event.locationInWindow
        viewer.pan(x: start.x - next.x, y: start.y - next.y)
        self.start = next
    }
    override func mouseUp(with event: NSEvent) { start = nil }
}

// With matching sRGB backing the layer can reuse the bounded bitmap for
// every pan and zoom, avoiding multiple full-size viewport buffers.
private final class BitmapCanvas: ImageCanvas {
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        layer?.contents = window == nil ? nil : viewer?.preview.image
        layer?.contentsGravity = .resize
    }
    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil { layer?.contents = nil }
        super.viewWillMove(toWindow: newWindow)
    }
}

final class ImageViewer: NSView {
    let preview: ImagePreview
    let scroll = NSScrollView()
    private var canvas: ImageCanvas

    private static func canReusePixels(_ preview: ImagePreview) -> Bool {
        preview.usesStandardRGB
    }

    private static func makeCanvas(for preview: ImagePreview) -> ImageCanvas {
        guard canReusePixels(preview) else { return ImageCanvas() }
        let view = BitmapCanvas()
        view.wantsLayer = true
        view.layerContentsRedrawPolicy = .onSetNeedsDisplay
        return view
    }

    private let status = NSTextField(labelWithString: "")
    private let percentage = NSButton(title: "", target: nil, action: nil)
    private let fit = NSButton(title: L("适应窗口", "Fit"), target: nil, action: nil)
    private let minus = NSButton(), plus = NSButton()
    private let line = NSBox()
    private(set) var autoFit = true
    private var lastSize = NSSize.zero
    private var nativeScale: CGFloat {
        preview.nativeScale(backing: window?.backingScaleFactor ?? 1)
    }
    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        if autoFit { fitImage() } else { update() }
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil && autoFit { fitImage() }
    }
    private var fitScale: CGFloat {
        let room = scroll.contentSize
        return min(nativeScale, max(1, room.width - 28) / canvas.frame.width, max(1, room.height - 28) / canvas.frame.height)
    }

    init(_ preview: ImagePreview, size: NSSize) {
        self.preview = preview
        canvas = Self.makeCanvas(for: preview)
        super.init(frame: NSRect(origin: .zero, size: size))
        scroll.contentView = CenteredClip()
        scroll.hasHorizontalScroller = true
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.allowsMagnification = true
        scroll.minMagnification = 0.01
        scroll.maxMagnification = 6
        scroll.drawsBackground = false
        installCanvas()
        line.boxType = .separator
        for item in [scroll, line, status, minus, percentage, plus, fit] as [NSView] { addSubview(item) }
        status.font = .systemFont(ofSize: 12)
        status.textColor = .secondaryLabelColor
        status.lineBreakMode = .byTruncatingTail
        percentage.font = .monospacedDigitSystemFont(ofSize: 13, weight: .medium)
        for button in [minus, percentage, plus, fit] {
            button.target = self
            button.action = #selector(press(_:))
            button.isBordered = false
        }
        func symbol(_ button: NSButton, _ name: String, _ text: String) {
            button.title = ""
            button.image = NSImage(systemSymbolName: name, accessibilityDescription: text)
            button.imagePosition = .imageOnly
            button.setAccessibilityLabel(text)
            button.toolTip = text
        }
        symbol(minus, "minus.magnifyingglass", L("缩小", "Zoom out") + " (⌘−)")
        symbol(plus, "plus.magnifyingglass", L("放大", "Zoom in") + " (⌘+)")
        fit.toolTip = L("适应窗口", "Fit to window") + " (⌘9)"
        percentage.toolTip = L("恢复到 100%", "Reset to 100%") + " (⌘0)"
        NotificationCenter.default.addObserver(self, selector: #selector(pinched),
            name: NSScrollView.willStartLiveMagnifyNotification, object: scroll)
        NotificationCenter.default.addObserver(self, selector: #selector(pinched),
            name: NSScrollView.didEndLiveMagnifyNotification, object: scroll)
        preview.onChange = { [weak self] in self?.replaceImage() }
        layoutControls()
        update()
    }
    required init?(coder: NSCoder) { fatalError() }
    deinit { NotificationCenter.default.removeObserver(self) }
    override var acceptsFirstResponder: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        dirtyRect.fill()
    }
    override func layout() {
        super.layout()
        layoutControls()
    }
    private func layoutControls() {
        guard bounds.size != lastSize else { return }
        lastSize = bounds.size
        let w = bounds.width
        scroll.frame = NSRect(x: 0, y: 44, width: w, height: max(1, bounds.height - 44))
        line.frame = NSRect(x: 0, y: 43, width: w, height: 1)
        fit.frame = NSRect(x: w - 90, y: 7, width: 80, height: 30)
        plus.frame = NSRect(x: w - 130, y: 7, width: 34, height: 30)
        percentage.frame = NSRect(x: w - 190, y: 7, width: 60, height: 30)
        minus.frame = NSRect(x: w - 224, y: 7, width: 34, height: 30)
        status.frame = NSRect(x: 14, y: 13, width: max(1, w - 247), height: 18)
        if autoFit { fitImage() }
        else { pan(x: 0, y: 0) }
    }
    private func installCanvas() {
        canvas.viewer = self
        canvas.setAccessibilityElement(true)
        canvas.setAccessibilityRole(.image)
        canvas.setAccessibilityLabel(L("放大的图片", "Enlarged image"))
        canvas.setFrameSize(preview.image.size)
        scroll.documentView = canvas
    }
    private func replaceImage() {
        (window as? ImageWindow)?.matchColorSpace(to: preview)
        let old = canvas.frame
        let center = scroll.contentView.bounds
        let ratio = preview.image.size.width / old.width
        // A file can be replaced between the thumbnail and the full decode.
        if Self.canReusePixels(preview) != (canvas is BitmapCanvas) {
            canvas = Self.makeCanvas(for: preview)
            installCanvas()
        } else {
            canvas.setFrameSize(preview.image.size)
        }
        canvas.needsDisplay = true
        if autoFit { fitImage() }
        else {
            let point = NSPoint(x: center.midX * ratio, y: center.midY * canvas.frame.height / old.height)
            zoom(scroll.magnification / ratio, around: point)
        }
    }
    private func update() {
        let number = Int((scroll.magnification / nativeScale * 100).rounded())
        percentage.title = "\(number)%"
        percentage.setAccessibilityLabel("\(number)% · " + (percentage.toolTip ?? ""))
        fit.contentTintColor = autoFit ? Library.shared.style.greenAccent : .labelColor
        minus.isEnabled = canHandle("minus")
        plus.isEnabled = canHandle("plus")
        let hint = L("双击切换缩放 · 拖动查看", "Double-click to zoom · Drag to pan")
        status.stringValue = preview.loading ? L("正在加载大图…", "Loading…")
            : preview.failed ? L("大图不可用，显示缩略图", "Showing thumbnail only") : hint
        if let pixels = preview.originalPixels, !preview.loading && !preview.failed {
            let dimensions = "\(Int(pixels.width)) × \(Int(pixels.height)) px"
            status.stringValue = preview.reduced
                ? L("已缩小采样", "Downsampled preview") + " · " + dimensions : dimensions + " · " + hint
        }
        status.toolTip = status.stringValue
        window?.invalidateCursorRects(for: canvas)
    }
    @objc private func pinched() {
        autoFit = false
        update()
    }
    @objc private func press(_ sender: NSButton) {
        _ = handle(sender === minus ? "minus" : sender === plus ? "plus" : sender === fit ? "fit" : "reset")
    }
    func canHandle(_ key: String) -> Bool {
        switch key {
        case "plus": return scroll.magnification < scroll.maxMagnification
        case "minus": return scroll.magnification > min(0.1, fitScale)
        case "reset", "fit": return true
        default: return false
        }
    }
    func handle(_ key: String) -> Bool {
        switch key {
        case "plus": zoom(scroll.magnification * 1.25)
        case "minus": zoom(scroll.magnification / 1.25)
        case "reset": zoom(nativeScale)
        case "fit": fitImage()
        default: return false
        }
        return true
    }
    private func fitImage() {
        zoom(fitScale, around: NSPoint(x: canvas.frame.midX, y: canvas.frame.midY), fitting: true)
    }
    fileprivate func toggleSize(at point: NSPoint) {
        if autoFit { zoom(fitScale < nativeScale * 0.99 ? nativeScale : nativeScale * 2, around: point) }
        else { fitImage() }
    }
    private func zoom(_ scale: CGFloat, around point: NSPoint? = nil, fitting: Bool = false) {
        autoFit = fitting
        let visible = scroll.contentView.bounds
        let focus = point ?? NSPoint(x: visible.midX, y: visible.midY)
        scroll.maxMagnification = max(6, nativeScale * 2)
        scroll.minMagnification = min(0.1, fitScale)
        scroll.magnification = max(scroll.minMagnification, min(scroll.maxMagnification, scale))
        let now = scroll.contentView.bounds
        move(NSPoint(x: focus.x - now.width / 2, y: focus.y - now.height / 2))
        update()
    }
    private func move(_ origin: NSPoint) {
        let clip = scroll.contentView
        let next = NSRect(origin: origin, size: clip.bounds.size)
        clip.scroll(to: clip.constrainBoundsRect(next).origin)
        scroll.reflectScrolledClipView(clip)
    }
    fileprivate func pan(x: CGFloat, y: CGFloat) {
        let old = scroll.contentView.bounds.origin
        move(NSPoint(x: old.x + x / scroll.magnification, y: old.y + y / scroll.magnification))
    }
    func shortcut(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if flags.isEmpty && event.keyCode == 53 { window?.performClose(nil); return true }
        guard flags == .command || flags == [.command, .shift] else { return false }
        switch event.charactersIgnoringModifiers {
        case "+", "=": return handle("plus")
        case "-": return handle("minus")
        case "0": return handle("reset")
        case "9": return handle("fit")
        default: return false
        }
    }
    override func keyDown(with event: NSEvent) {
        if shortcut(event) { return }
        switch event.keyCode {
        case 123: pan(x: -48, y: 0)
        case 124: pan(x: 48, y: 0)
        case 125: pan(x: 0, y: -48)
        case 126: pan(x: 0, y: 48)
        default: super.keyDown(with: event)
        }
    }
}
