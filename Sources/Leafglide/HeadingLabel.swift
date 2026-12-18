import AppKit
import ReaderCore

extension HeadingPreview {
    func jumpLabel() -> (text: String, highlight: NSRange) {
        var left = before
        let rest = match + after
        // All headings share a 510 pt popup. Leave space for the line number,
        // cell padding, a persistent scroll bar and the bolder matching text.
        let font = NSFont.systemFont(ofSize: 13, weight: .medium)
        func width(_ text: String) -> CGFloat { (text as NSString).size(withAttributes: [.font: font]).width }
        if left.utf8.count > 8 && width(left + rest) > 322 {
            let tail = left.suffix(8)
            if tail.startIndex != left.startIndex { left = "…" + tail }
        }
        if !left.isEmpty && width(left + match) > 322 { left = "…" }
        let active = NSRange(location: left.utf16.count, length: match.utf16.count)
        return (left + rest, active)
    }
}
