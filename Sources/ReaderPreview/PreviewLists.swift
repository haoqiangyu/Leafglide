import AppKit
import ReaderCore

/// A list item's first paragraph contains a real bullet or number. Its later
/// lines, hard breaks and loose continuations all start below the first word.
struct PreviewLists {
    struct Indents: Hashable {
        let first: CGFloat
        let body: CGFloat
    }
    let markerFont = NSFont.monospacedDigitSystemFont(ofSize: 15, weight: .regular)
    private var measured = [String: CGFloat]()
    private var indentByDepth = [Int: CGFloat]()
    private var styles = [Indents: NSParagraphStyle]()

    mutating func style(_ depth: Int, marker: String?) -> NSParagraphStyle {
        // Leave room for text in a narrow Finder preview, even 20 levels in.
        let offset = CGFloat(max(0, depth - 1)) * 21
        let extra = max(0, offset - 42)
        let inset = min(offset, 42) + 48 * extra / (48 + extra)
        let body: CGFloat
        if let marker {
            // For ordered lists all digits have equal advance. Shape once per
            // digit count, not once per row in a long numbered checklist.
            let key = marker.hasSuffix(". ") ? String(marker.utf8.count) : marker
            if let width = measured[key] {
                body = inset + width
            } else {
                let label = NSAttributedString(string: marker, attributes: [.font: markerFont])
                let line = CTLineCreateWithAttributedString(label)
                let width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
                measured[key] = width
                body = inset + width
            }
            indentByDepth[depth] = body
        } else {
            body = indentByDepth[depth] ?? inset + 16
        }
        return paragraph(first: marker == nil ? body : inset, body: body)
    }

    mutating func paragraph(first: CGFloat, body: CGFloat) -> NSParagraphStyle {
        let key = Indents(first: first, body: body)
        if let style = styles[key] { return style }
        let style = NSMutableParagraphStyle()
        style.firstLineHeadIndent = first
        style.headIndent = body
        style.lineSpacing = 3
        style.paragraphSpacing = 5
        styles[key] = style
        return style
    }
}
