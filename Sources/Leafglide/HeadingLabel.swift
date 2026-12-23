import AppKit
import ReaderCore

extension HeadingPreview {
    func outlineLabel(widthLimit: CGFloat, font: NSFont = .systemFont(ofSize: 13, weight: .medium))
        -> (text: String, highlight: NSRange)
    {
        var left = before
        func width(_ text: String) -> CGFloat { (text as NSString).size(withAttributes: [.font: font]).width }
        if !before.isEmpty && width(before + match) > widthLimit {
            // Fit the longest suffix on whole character boundaries. HeadingPreview
            // already bounds the prefix, even for very large Markdown headings.
            var low = 0, high = before.count
            while low < high {
                let count = (low + high + 1) / 2
                if width("…" + before.suffix(count) + match) <= widthLimit {
                    low = count
                } else {
                    high = count - 1
                }
            }
            left = "…" + before.suffix(low)
        }
        let active = NSRange(location: left.utf16.count, length: match.utf16.count)
        return (left + match + after, active)
    }
}
