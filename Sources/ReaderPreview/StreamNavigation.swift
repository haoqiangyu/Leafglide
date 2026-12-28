import AppKit
import ReaderCore

/// Only live pages need a source-to-layout map. Tables keep their offsets,
/// while image replacements and synthetic line breaks may change them.
struct StreamMap {
    var base = 0
    var raw: String?
    var rows = [(byte: Int, offset: Int)]()
    var images = [(start: Int, length: Int, width: Int)]()
    var delta = 0

    func offset(byte: Int) -> Int {
        let local = max(0, byte - base)
        if let raw { return String(decoding: raw.utf8.prefix(local), as: UTF8.self).utf16.count }
        guard !rows.isEmpty else { return 0 }
        return rows[rows.floorIndex(local) { $0.byte }].offset
    }

    func byte(at offset: Int) -> Int {
        if let raw { return base + String(decoding: raw.utf16.prefix(offset), as: UTF16.self).utf8.count }
        guard !rows.isEmpty else { return base }
        return base + rows[rows.floorIndex(offset) { $0.offset }].byte
    }

    func logical(_ offset: Int) -> Int {
        var result = offset
        for image in images {
            if result < image.start { break }
            if result < image.start + image.width {
                return max(image.start, result - (image.width - image.length))
            }
            result -= image.width - image.length
        }
        return result
    }

    func display(_ offset: Int, end: Bool = false) -> Int {
        var delta = 0
        for image in images {
            if offset < image.start || (end && offset == image.start) { break }
            if offset < image.start + image.length {
                if image.width == 1 { return image.start + delta + (end ? 1 : 0) }
                return offset + delta + image.width - image.length
            }
            delta += image.width - image.length
        }
        return offset + delta
    }
}

extension PreviewTextView {
    private func withBreaks(_ offset: Int) -> Int {
        var result = offset
        for cut in breaks {
            if cut > result { break }
            result += 1
        }
        return min(result, textStorage?.length ?? 0)
    }

    func lineY(_ offset: Int) -> CGFloat {
        guard let layout = textLayoutManager,
              let a = layout.location(layout.documentRange.location, offsetBy: withBreaks(offset)) else { return 0 }
        var y: CGFloat = 0
        layout.enumerateTextSegments(in: NSTextRange(location: a), type: .standard, options: []) { _, frame, _, _ in
            y = frame.minY
            return false
        }
        return y + textContainerInset.height
    }

    func highlight(_ hit: NSRange?) {
        guard let layout = textLayoutManager else { return }
        if let markedResult {
            layout.removeRenderingAttribute(.backgroundColor, for: markedResult)
            self.markedResult = nil
        }
        guard let hit else { return }
        let lower = withBreaks(map.display(hit.location))
        let upper = withBreaks(map.display(NSMaxRange(hit), end: true))
        guard upper > lower, let a = layout.location(layout.documentRange.location, offsetBy: lower),
              let b = layout.location(a, offsetBy: upper - lower), let range = NSTextRange(location: a, end: b)
        else { return }
        markedResult = range
        layout.addRenderingAttribute(.backgroundColor, value: NSColor.systemYellow.withAlphaComponent(0.6), for: range)
    }
}

extension LeafglidePreview {
    package var selectionQuery: (text: String, page: Int, offset: Int)? {
        guard let stream, !stream.entire, let view = stream.window?.firstResponder as? PreviewTextView,
              let page = stream.views.first(where: { $0.value === view })?.key else { return nil }
        let range = view.selectedRange()
        guard (1...4096).contains(range.length), NSMaxRange(range) <= view.string.utf16.count else { return nil }
        let text = view.original(range)
        guard !text.contains("\u{fffc}"), text.rangeOfCharacter(from: .newlines) == nil,
              text.rangeOfCharacter(from: CharacterSet.whitespaces.inverted) != nil else { return nil }
        let offset = range.location - view.breaks.count(in: 0..<range.location)
        return (text, page, view.map.logical(offset))
    }
    package func bindCopy(_ copy: @escaping () -> Void) { stream?.copyAll = copy }
    package func selectDocument() { stream?.selectDocument() }
    package func clearDocumentSelection() -> Bool { stream?.clearDocumentSelection() ?? false }
    package func focusStream() {
        guard let stream, let view = stream.views[stream.index] else { return }
        view.window?.makeFirstResponder(view)
    }
    package var visibleByte: Int? { stream?.visibleByte }
    package func visit(page: Int, byte: Int) { stream?.go(page: page, byte: byte) }
    package func show(_ matches: StreamMatches?, index: Int, jump: Bool) {
        stream?.show(matches, index: index, jump: jump)
    }
}
