import AppKit
import CoreText

/// Virtualized document actions share the same pointer, keyboard and VoiceOver behavior.
/// Keep the hit area local even if the parent view does not clip its children.
class ReadingButton: Flipped {
    private let invoke: () -> Void
    private var trackingClick = false
    private var pressed = false { didSet { if pressed != oldValue { needsDisplay = true } } }
    private var hovered = false { didSet { if hovered != oldValue { needsDisplay = true } } }
    var showsHighlight: Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        guard showsHighlight, !trackingAreas.contains(where: { $0.owner === self }) else { return }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }
    override func mouseEntered(with event: NSEvent) { hovered = true }
    override func mouseExited(with event: NSEvent) { hovered = false }
    override func mouseDragged(with event: NSEvent) {
        pressed = trackingClick && hitArea.contains(convert(event.locationInWindow, from: nil))
    }
    override func draw(_ dirtyRect: NSRect) {
        guard isEnabled && (hovered || pressed) else { return }
        NSColor.labelColor.withAlphaComponent(pressed ? 0.15 : 0.075).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 5, yRadius: 5).fill()
    }
    var isEnabled = true {
        didSet {
            guard isEnabled != oldValue else { return }
            if !isEnabled { trackingClick = false; pressed = false }
            setAccessibilityEnabled(isEnabled)
            needsDisplay = true
            window?.invalidateCursorRects(for: self)
        }
    }
    init(_ action: @escaping () -> Void) {
        invoke = action
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        focusRingType = .exterior
    }
    required init?(coder: NSCoder) { fatalError() }
    override var mouseDownCanMoveWindow: Bool { false }
    override var acceptsFirstResponder: Bool { isEnabled }
    override var canBecomeKeyView: Bool { super.canBecomeKeyView && NSApp.isFullKeyboardAccessEnabled }
    override var focusRingMaskBounds: NSRect { bounds }
    override func drawFocusRingMask() { bounds.fill() }
    var hitArea: NSRect { bounds.intersection(visibleRect) }
    var cursor: NSCursor { .pointingHand }
    override func resetCursorRects() {
        super.resetCursorRects()
        if isEnabled && !hitArea.isEmpty { addCursorRect(hitArea, cursor: cursor) }
    }
    override func mouseDown(with event: NSEvent) {
        trackingClick = isEnabled && event.clickCount == 1 && hitArea.contains(convert(event.locationInWindow, from: nil))
        pressed = trackingClick
    }
    override func viewWillMove(toWindow newWindow: NSWindow?) {
        trackingClick = false
        hovered = false
        pressed = false
        super.viewWillMove(toWindow: newWindow)
    }
    override func mouseUp(with event: NSEvent) {
        pressed = false
        defer { trackingClick = false }
        if isEnabled && trackingClick && hitArea.contains(convert(event.locationInWindow, from: nil)) { activate() }
    }
    func activate() { invoke() }
    override func keyDown(with event: NSEvent) {
        if [36, 49, 76].contains(event.keyCode),
           event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty {
            if isEnabled && !event.isARepeat { activate() }
        } else { super.keyDown(with: event) }
    }
    override func accessibilityPerformPress() -> Bool {
        guard isEnabled, superview != nil else { return false }
        activate()
        return true
    }
}

class ReadingAction: ReadingButton {
    private(set) var title: String
    var symbol: String?
    var color: NSColor = .controlAccentColor
    private let font = NSFont.systemFont(ofSize: 12, weight: .medium)
    init(_ title: String, _ action: @escaping () -> Void) {
        self.title = title
        super.init(action)
        setAccessibilityLabel(title)
        setFrameSize(NSSize(width: ceil(title.size(withAttributes: [.font: font]).width) + 6, height: 24))
    }
    required init?(coder: NSCoder) { fatalError() }
    func updateTitle(_ title: String) {
        self.title = title
        setAccessibilityLabel(title)
        let width = ceil(title.size(withAttributes: [.font: font]).width) + 6
        setFrameSize(NSSize(width: min(width, (superview?.frame.width ?? width + 24) - 24), height: 24))
        needsDisplay = true
    }
    func drawSymbol(_ name: String, at x: CGFloat, size: CGFloat = 12) {
        guard let icon = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: size, weight: .semibold)
                .applying(.init(paletteColors: [isEnabled ? color : NSColor.labelColor.withAlphaComponent(0.36)]))) else { return }
        let rect = NSRect(x: x - icon.size.width / 2, y: bounds.midY - icon.size.height / 2,
                          width: icon.size.width, height: icon.size.height)
        icon.draw(in: backingAlignedRect(rect, options: .alignAllEdgesNearest), from: .zero, operation: .sourceOver,
                  fraction: 1, respectFlipped: true, hints: nil)
    }
    var titleBounds: NSRect { bounds }
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        // Only fixed application icons and the localized table menu. No page
        // text or callbacks. At most 12 × 112 × 28 × 2² × 4 bytes of pixels.
        guard let icon = symbol ?? accessory, let context = NSGraphicsContext.current,
              !RunView.poolSuspended, NSPrintOperation.current == nil,
              bounds.origin == .zero, !bounds.isEmpty, bounds == bounds.integral,
              bounds.width <= 112, bounds.height <= 28 else { paint(); return }
        guard context.isDrawingToScreen, let scale = window?.backingScaleFactor, scale == 1 || scale == 2 else {
            paint()
            return
        }
        let key = Badge(icon: icon, title: title, size: bounds.size, color: color, enabled: isEnabled,
                        scale: scale, appearance: effectiveAppearance.name)
        if let image = Self.badges[key] { drawBadge(image, context.cgContext); return }
        let width = Int(bounds.width * scale)
        let height = Int(bounds.height * scale)
        guard let bitmap = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { paint(); return }
        bitmap.translateBy(x: 0, y: CGFloat(height))
        bitmap.scaleBy(x: scale, y: -scale)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: bitmap, flipped: true)
        paint()
        NSGraphicsContext.restoreGraphicsState()
        guard let image = bitmap.makeImage() else { paint(); return }
        if Self.badges.count >= 12 { Self.badges.removeAll() }
        Self.badges[key] = image
        drawBadge(image, context.cgContext)
    }
    private struct Badge: Hashable {
        let icon, title: String
        let size: NSSize
        let color: NSColor
        let enabled: Bool
        let scale: CGFloat
        let appearance: NSAppearance.Name
    }
    private static var badges = [Badge: CGImage]()
    static var iconBytes: Int { badges.values.reduce(0) { $0 + $1.bytesPerRow * $1.height } }
    static func purgeIcons() { badges.removeAll() }
    var accessory: String? { nil }
    private func drawBadge(_ image: CGImage, _ context: CGContext) {
        context.saveGState()
        context.translateBy(x: 0, y: bounds.height)
        context.scaleBy(x: 1, y: -1)
        context.draw(image, in: bounds)
        context.restoreGState()
    }
    func paint() {
        if let symbol { drawSymbol(symbol, at: bounds.midX); return }
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        style.lineBreakMode = .byTruncatingTail
        title.draw(in: titleBounds.insetBy(dx: 0, dy: (bounds.height - 16) / 2), withAttributes: [
            .font: font, .foregroundColor: isEnabled ? color : NSColor.disabledControlTextColor,
            .paragraphStyle: style,
        ])
    }
}

final class ReadingLabel: Flipped {
    static let captionFont = NSFont.monospacedSystemFont(ofSize: 11, weight: .medium)
    private(set) var text: String
    private let font: NSFont
    private let color: NSColor
    var alignment: NSTextAlignment = .left
    private let truncation: NSLineBreakMode
    // Keep one shaped line with its visible label. Resolve color at draw time.
    private var caption: CTLine?
    init(_ text: String, font: NSFont, color: NSColor, truncation: NSLineBreakMode) {
        self.text = text
        self.font = font
        self.color = color
        self.truncation = truncation
        super.init(frame: NSRect(origin: .zero, size: text.size(withAttributes: [.font: font])))
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityValue(text)
    }
    required init?(coder: NSCoder) { fatalError() }
    func update(_ text: String) {
        self.text = text
        caption = nil
        setAccessibilityValue(text)
        needsDisplay = true
    }
    override func draw(_ dirtyRect: NSRect) {
        if font == Self.captionFont, let context = NSGraphicsContext.current?.cgContext {
            let line = caption ?? CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [
                .font: font, NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true,
            ]))
            caption = line
            let width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
            if width <= bounds.width {
                context.saveGState()
                let matrix = context.textMatrix
                context.textMatrix = .identity
                context.translateBy(x: alignment == .right ? bounds.width - width : 0, y: ceil(font.ascender))
                context.scaleBy(x: 1, y: -1)
                context.textPosition = .zero
                context.setFillColor(color.cgColor)
                CTLineDraw(line, context)
                context.textMatrix = matrix
                context.restoreGState()
                return
            }
        }
        let style = NSMutableParagraphStyle()
        style.alignment = alignment
        style.lineBreakMode = truncation
        text.draw(in: bounds, withAttributes: [.font: font, .foregroundColor: color, .paragraphStyle: style])
    }
}
