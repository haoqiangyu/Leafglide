import AppKit

// Repainting an identical run of superscripts is much more expensive than
// moving its TextKit layout. Retain just one native-scale image
// for consecutive repeats. All interactivity stays with each run's own layout.
@MainActor final class ParagraphInk {
    private weak var reader: ReadingView?
    init(_ reader: ReadingView) { self.reader = reader }

    private func reserve(_ bytes: Int) -> Bool {
        guard let reader, reader.paragraphInk === self else { return false }
        return LayoutBudget.shared.reserve(reader, .ink, extra: bytes)
    }
    private var sample: NSAttributedString?
    private var size = NSSize.zero
    private var scale: CGFloat = 0
    private var space: CGColorSpace?
    private var image: CGImage?
    private var background: CGColor?
    private var hintSample: NSAttributedString?
    private var hintSize = NSSize.zero
    private var positions = [(NSRect, Int)]()

    // A tooltip tag belongs to one NSView. Only reuse local geometry,
    // never the tag, action, URL or absolute document position.
    func hints(for text: NSAttributedString, size: NSSize) -> [(NSRect, Int)]? {
        guard let hintSample, hintSize == size, !positions.isEmpty,
            Self.same(hintSample, text), reserve(cost) else { return nil }
        return positions
    }

    func remember(_ hints: [RunView.Hint], for text: NSAttributedString, size: NSSize) {
        guard !hints.isEmpty, hints.count <= 128, reserve(cost) else { return }
        hintSample = text
        hintSize = size
        positions = hints.map { ($0.rect, $0.offset) }
    }

    private static func same(_ a: NSAttributedString, _ b: NSAttributedString) -> Bool {
        a === b || (a.string.utf8.elementsEqual(b.string.utf8) && a.isEqual(to: b))
    }

    var cost: Int { image.map { $0.bytesPerRow * $0.height } ?? 0 }

    func draw(_ original: NSAttributedString, bounds: NSRect, paper: CGColor, in context: CGContext,
              paint: (CGContext) -> Void) -> Bool {
        let transform = context.ctm
        let factor = transform.a
        guard (factor == 1 || factor == 2), transform.d == -factor, transform.b == 0, transform.c == 0,
            transform.tx.rounded() == transform.tx, transform.ty.rounded() == transform.ty,
            bounds.origin == .zero, !bounds.isEmpty, bounds == bounds.integral,
            bounds.width * bounds.height * factor * factor <= 524288,
            NSPrintOperation.current == nil,
            let colors = context.colorSpace, colors.model == .rgb
        else { return false }

        guard let sample, scale == factor, size == bounds.size, space == colors,
            background == paper, Self.same(sample, original)
        else {
            guard reserve(0) else { return false }
            sample = original
            size = bounds.size
            background = paper
            scale = factor
            space = colors
            image = nil
            return false
        }
        let width = Int(bounds.width * factor)
        let height = Int(bounds.height * factor)
        guard reserve(width * height * 4) else { return false }
        if image == nil {
            guard let bitmap = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: width * 4, space: colors, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return false }
            bitmap.translateBy(x: 0, y: CGFloat(height))
            bitmap.scaleBy(x: factor, y: -factor)
            // Match the page background before antialiasing. Compositing
            // transparent glyphs later changes edge pixels by a rounding step.
            bitmap.setFillColor(paper)
            bitmap.fill(bounds)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: bitmap, flipped: true)
            paint(bitmap)
            NSGraphicsContext.restoreGraphicsState()
            image = bitmap.makeImage()
        }
        guard let image else { return false }
        context.saveGState()
        context.translateBy(x: 0, y: bounds.height)
        context.scaleBy(x: 1, y: -1)
        context.interpolationQuality = .none
        context.draw(image, in: bounds)
        context.restoreGState()
        return true
    }
}
