import Foundation

/// Lightweight text for one visible result. Never retain a Substring of the
/// document or enumerate the remainder of a long line to build the preview.
public struct FindExcerpt {
    public let section: String
    public let before: String
    public let match: String
    public let after: String
}

extension ReadingCoordinates {
    public func excerpt(for hit: NSRange, chinese: Bool) -> FindExcerpt? {
        excerpt(for: hit, language: chinese ? .chinese : .english)
    }

    public func excerpt(for hit: NSRange, language: ReaderLanguage, query: String = "", exactCase: Bool = false) -> FindExcerpt? {
        guard hit.location >= 0, hit.location < text.length,
            hit.length > 0, hit.length <= text.length - hit.location
        else { return nil }

        let section: String
        if source {
            let line = document.source.lineOffsets.floorIndex(hit.location) + 1
            section = language.text("第 \(line) 行", "Line \(line)")
        } else {
            let block = document.block(at: hit.location)
            if document.blocks.indices.contains(block), case .table(let grid) = document.blocks[block].kind,
                !grid.rows.isEmpty
            {
                let row =
                    grid.rows.indices.floorIndex(hit.location) { grid.rows.bounds(of: $0)?.location ?? 0 } + 1
                if row == 1 {
                    section = language.text("表头 · 第 1 行", "Table header · Row 1")
                } else {
                    section = language.text("表格 · 第 \(row) 行", "Table · Row \(row)")
                }
            } else if let heading = document.heading(at: block), !heading.title.isEmpty {
                // Limit scalar work before counting graphemes. A long run of
                // combining marks can otherwise get copied into every result.
                let needsLimit = heading.title.utf8.count > 1024
                let label = needsLimit ? heading.outlineLabel : heading.title
                if needsLimit && label == "…" {
                    let offset = document.blocks[heading.block].source.lowerBound
                    let line = document.source.lineBytes.floorIndex(offset) + 1
                    section = language.text("H\(heading.level) · 第 \(line) 行", "H\(heading.level) · Line \(line)")
                } else {
                    let title = label.prefix(48)
                    section = String(title) + (title.endIndex < label.endIndex ? "…" : "")
                }
            } else {
                section = language.text("正文", "Document")
            }
        }

        // Show a matching node or TeX instead of a list of identical labels.
        if !source, !query.isEmpty, !document.objects.isEmpty {
            let objects = document.objects
            let (range, content) = objects[objects.floorIndex(hit.location) { $0.0.location }]
            if range == hit, content.utf8.count <= 65536 {
                let body = content as NSString
                let found = body.range(of: query, options: exactCase ? [] : .caseInsensitive)
                if found.location != NSNotFound {
                    let label = range.length == 1 ? language.text("公式", "Equation") : language.text("Mermaid 图表", "Mermaid diagram")
                    return FindExcerpt(stream: body, range: found, section: section + " · " + label)
                }
            }
        }

        let start = hit.location
        let end = NSMaxRange(hit)
        func boundary(_ position: Int) -> Int {
            if position <= 0 || position >= text.length { return min(text.length, max(0, position)) }
            return text.rangeOfComposedCharacterSequence(at: position).location
        }
        func transcript(_ lower: Int, _ upper: Int) -> String {
            guard upper > lower else { return "" }
            let raw = NSRange(location: lower, length: upper - lower)
            if source || document.objects.isEmpty { return text.substring(with: raw) }
            // Expand only media slots in this window. The payloads and link
            // targets must never appear in a reading-mode result.
            let objects = document.objects
            var i = objects.floorIndex(lower) { $0.0.location }
            var cursor = lower
            var result = ""
            while i < objects.count, objects[i].0.location < upper {
                let r = objects[i].0
                i += 1
                guard NSMaxRange(r) > lower else { continue }
                if r.location > cursor {
                    result += text.substring(with: NSRange(location: cursor, length: r.location - cursor))
                }
                result +=
                    r.length == 1 ? language.text("公式", "Equation") : language.text("Mermaid 图表", "Mermaid diagram")
                cursor = NSMaxRange(r)
            }
            if cursor < upper {
                result += text.substring(with: NSRange(location: cursor, length: upper - cursor))
            }
            return result
        }
        let left = transcript(boundary(start - 26), start)
        let prefix = left.suffix(
            from: left.lastIndex(where: { $0.isNewline }).map { left.index(after: $0) } ?? left.startIndex)
        let leading = prefix.suffix(9)
        let clipped =
            leading.startIndex != prefix.startIndex || (start > 26 && prefix.startIndex == left.startIndex)
        var stop = min(end, start + 80)
        if stop < end { stop = max(start, boundary(stop)) }
        if stop == start { stop = min(end, NSMaxRange(text.rangeOfComposedCharacterSequence(at: start))) }
        let middle = transcript(start, stop)
        let right = stop < end ? "" : transcript(end, boundary(end + 80))
        let trailing = right.prefix(while: { !$0.isNewline }).prefix(52)
        func plain(_ s: String) -> String {
            s.replacingOccurrences(of: "\t", with: " · ")
                .replacingOccurrences(of: "\r\n", with: " ↵ ")
                .replacingOccurrences(of: "\n", with: " ↵ ")
                .replacingOccurrences(of: "\r", with: " ↵ ")
        }
        return FindExcerpt(
            section: section, before: (clipped ? "…" : "") + plain(String(leading)),
            match: plain(String(middle.prefix(52))) + (stop < end || middle.prefix(53).count > 52 ? "…" : ""),
            after: plain(String(trailing)))
    }
}

extension FindExcerpt {
    package init(stream text: NSString, range: NSRange, section: String) {
        self.section = section
        func part(_ start: Int, _ stop: Int) -> String {
            let lo = min(text.length, max(0, start))
            let hi = min(text.length, max(lo, stop))
            guard hi > lo else { return "" }
            let r = text.rangeOfComposedCharacterSequences(for: NSRange(location: lo, length: hi - lo))
            return text.substring(with: r).replacingOccurrences(of: "\n", with: " ")
        }
        before = part(range.location - 36, range.location)
        match = part(range.location, range.location + min(96, range.length))
        after = part(NSMaxRange(range), NSMaxRange(range) + 56)
    }
}
