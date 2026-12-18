import AppKit
import ReaderCore

/// The host can resize a preview without asking the extension to prepare
/// again. Only cross a layout boundary when the table no longer fits.
struct PreviewTable {
    enum Mode { case regular, compact, wrapped }
    var range: NSRange
    private let align: [Int]
    private let preferred: [CGFloat]
    private let compact: [CGFloat]
    private let fullWidth: CGFloat
    private let minimumWidth: CGFloat
    private(set) var mode: Mode?
    private(set) var original: NSString?

    init(_ grid: Grid, range: NSRange) {
        self.range = range
        align = grid.align
        // Size for CJK as well as Latin cells. A UTF-16 unit does not
        // necessarily occupy just one monospaced Latin glyph.
        compact = grid.widths.map { max(20, CGFloat($0) * 13 + 2) }
        preferred = compact.map { max(64, $0) }
        let gaps = CGFloat(max(0, compact.count - 1))
        fullWidth = preferred.reduce(0, +) + 20 * gaps
        minimumWidth = compact.reduce(0, +) + 10 * gaps
    }

    func mode(for width: CGFloat) -> Mode {
        if width >= fullWidth { return .regular }
        if width >= minimumWidth || compact.count == 1 { return .compact }
        return .wrapped
    }

    private func style(_ mode: Mode) -> NSParagraphStyle {
        let p = NSMutableParagraphStyle()
        p.paragraphSpacing = mode == .wrapped ? 9 : 4
        p.lineSpacing = mode == .wrapped ? 2 : 4
        guard mode != .wrapped else {
            p.headIndent = 14
            return p
        }
        let widths = mode == .regular ? preferred : compact
        let gap: CGFloat = mode == .regular ? 20 : 10
        var x: CGFloat = 0
        p.tabStops = widths.indices.dropFirst().map { i in
            x += widths[i - 1] + gap
            switch align[i] {
            case 2: return NSTextTab(textAlignment: .right, location: x + widths[i])
            case 1: return NSTextTab(textAlignment: .center, location: x + widths[i] / 2)
            default: return NSTextTab(textAlignment: .left, location: x)
            }
        }
        return p
    }

    // Replacing hundreds of thousands of tabs via a substring search can
    // allocate a range for every match. Both glyphs occupy one UTF-16 unit.
    private static func separated(_ text: NSString) -> String {
        guard text.length > 0 else { return "" }
        return withUnsafeTemporaryAllocation(of: UInt16.self, capacity: text.length) { units in
            text.getCharacters(units.baseAddress!, range: NSRange(location: 0, length: units.count))
            for i in units.indices where units[i] == 9 { units[i] = 0x2502 }
            return String(decoding: units, as: UTF16.self)
        }
    }

    /// Install the initial style before decorating the cells so a dense
    /// table never needs a second attributed copy just to change separators.
    /// Substitutions and long rows need their final UTF-16 positions first.
    mutating func prepareWrapped(
        _ text: String, grid: Grid, spans: [Span], width: CGFloat
    ) -> (text: String, style: NSParagraphStyle)? {
        guard mode(for: width) == .wrapped else { return nil }
        let bound = grid.widths.reduce(max(0, grid.widths.count - 1), +)
        guard bound <= PreviewLayout.paragraphLimit else { return nil }
        for span in spans {
            switch span.style {
            case .image, .math: return nil
            default: break
            }
        }
        let source = (text + "\n") as NSString
        original = source
        mode = .wrapped
        return (Self.separated(source), style(.wrapped))
    }

    /// Keep every UTF-16 position stable, including selections, image
    /// attachments, synthetic long-line breaks and literal box characters.
    mutating func apply(_ next: Mode, to storage: NSMutableAttributedString) {
        if (next == .wrapped) != (mode == .wrapped) {
            let prior = storage.attributedSubstring(from: range)
            let value: String
            if let original {
                value = original as String
                self.original = nil
            } else {
                let source = prior.string as NSString
                original = source
                value = Self.separated(source)
            }
            let updated = NSMutableAttributedString(string: value)
            // A rich table can have multiple runs per cell. Copy each
            // dictionary directly without bridging its contents to Swift.
            var run = CFRange()
            while run.location + run.length < prior.length {
                let index = run.location + run.length
                let attributes = CFAttributedStringGetAttributes(prior, index, &run)
                CFAttributedStringSetAttributes(updated, run, attributes, true)
            }
            storage.replaceCharacters(in: range, with: updated)
        }
        storage.addAttribute(.paragraphStyle, value: style(next), range: range)
        mode = next
    }
}
