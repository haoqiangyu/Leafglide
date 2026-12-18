import AppKit
import ReaderCore
import os

/// A wide row may need wrapping in just one column. Keep adjacent short
/// cells together and measure the independent cells with their actual styles.
struct TableSegments {
    struct HeightKey: Hashable {
        let block, row: Int
        let width, size, spacing: CGFloat
    }

    let geometry: TableColumns
    let cells: [NSRange]
    let ranges: [Range<Int>]
    private(set) var mounted: Range<Int> = 0..<0

    init(_ reader: ReadingView, _ piece: Piece, _ cells: [NSRange], _ geometry: TableColumns) {
        self.geometry = geometry
        self.cells = cells
        var separate = IndexSet()
        for span in reader.doc.blocks[piece.block].visibleSpans(in: piece.range) {
            switch span.style {
            case .strong, .italic, .strike, .mono, .link: break
            default: separate.insert(cells.floorIndex(span.range.location) { $0.location })
            }
        }
        var groups = [Range<Int>]()
        var start = 0
        for (col, cell) in cells.enumerated() {
            let next = col + 1
            let fits = CGFloat(cell.length) * reader.style.size <= geometry.widths[col] - 24
            let independent =
                !fits || separate.contains(col)
                || !Tile.simpleSeparators(reader.model.text, cell, 1)
            if independent {
                if col > start { groups.append(start..<col) }
                groups.append(col..<next)
                start = next
            }
        }
        if start < cells.count { groups.append(start..<cells.count) }
        ranges = groups
    }

    private func window(at x: CGFloat, width: CGFloat) -> Range<Int> {
        // Sparse rows are cheaper to keep attached than to rebuild during a pan.
        if ranges.count <= 8 { return ranges.indices }
        let left = min(max(0, x), max(0, geometry.extent - width))
        let a = geometry.index(at: left)
        let b = geometry.index(at: left + width)
        let first = ranges.floorIndex(a) { $0.lowerBound }
        let last = ranges.floorIndex(b) { $0.lowerBound }
        if mounted.contains(first) && mounted.contains(last) { return mounted }
        return max(0, first - 1)..<min(ranges.count, last + 2)
    }

    private func bind(
        _ run: RunView, _ reader: ReadingView, _ piece: Piece,
        _ grid: Grid, group: Int
    ) {
        let cols = ranges[group]
        let start = cols.lowerBound
        let origin = geometry.origins[start]
        run.isVerticallyResizable = true
        if cols.count == 1 {
            run.configure(reader, piece, cells[start], geometry.widths[start] - 24, grid.align[start])
        } else {
            let last = cols.upperBound - 1
            let width = geometry.origins[last] + geometry.widths[last] - origin
            run.columns = Array(cells[cols])
            run.stops = geometry.stops[start..<last].map {
                NSTextTab(textAlignment: $0.alignment, location: $0.location - origin, options: [:])
            }
            run.firstIndent = 0
            run.configure(
                reader, piece, NSUnionRange(cells[start], cells[last]), width - 20, 0,
                keepColumns: true, groupStart: start)
        }
        run.setFrameOrigin(NSPoint(x: origin + 12, y: 7))
    }

    // Each worker owns its TextKit stack. Never share views, text storage or
    // layout managers across threads. Separate cells preserve end-of-paragraph
    // line spacing, even when one of the hidden columns is the tallest.
    private static func maximumCellHeight(
        _ values: [String], width: CGFloat, style: ReadingStyle, header: Bool
    ) -> CGFloat? {
        let font = NSFont.systemFont(ofSize: style.size * 0.91, weight: header ? .semibold : .regular)
        let spacing = max(1, (style.spacing - 1.25) * font.pointSize)
        let result = OSAllocatedUnfairLock(initialState: (CGFloat(0), 0))
        let workers = min(6, 1 + values.count / 10)
        DispatchQueue.concurrentPerform(iterations: workers) { worker in
            autoreleasepool {
                let paragraph = NSMutableParagraphStyle()
                paragraph.lineSpacing = spacing
                paragraph.lineBreakMode = .byWordWrapping
                paragraph.alignment = .left
                let content = NSTextContentStorage()
                let manager = NSTextLayoutManager()
                let container = NSTextContainer(size: NSSize(width: width, height: 10_000_000))
                container.lineFragmentPadding = 0
                manager.textContainer = container
                content.addTextLayoutManager(manager)
                var maximum = ceil(font.pointSize * 1.25)
                var count = 0
                for i in stride(from: worker, to: values.count, by: workers) {
                    content.textStorage = NSTextStorage(
                        string: values[i], attributes: [.font: font, .paragraphStyle: paragraph])
                    manager.enumerateTextLayoutFragments(
                        from: manager.documentRange.location, options: [.ensuresLayout]
                    ) { fragment in
                        count += 1
                        maximum = max(maximum, ceil(fragment.layoutFragmentFrame.maxY))
                        return true
                    }
                }
                result.withLock { [maximum, count] in $0 = (max($0.0, maximum), $0.1 + count) }
            }
        }
        return result.withLock { $0.1 == values.count ? $0.0 : nil }
    }

    // Styled cells still use the normal rendering path on one detached view.
    @MainActor mutating func layout(
        _ reader: ReadingView, _ piece: Piece, _ grid: Grid,
        texts: inout [RunView], parent: NSView?
    ) -> CGFloat {
        let visible = window(at: reader.horizontal[piece.block] ?? 0, width: reader.model.width)
        var probe: RunView?
        var height: CGFloat = 28
        var measured = IndexSet()
        let key = HeightKey(
            block: piece.block, row: piece.row, width: reader.model.width,
            size: reader.style.size, spacing: reader.style.spacing)
        let spans = reader.doc.blocks[piece.block].visibleSpans(in: piece.range)
        let cacheable = ranges.count > 8 && spans.isEmpty && LayoutBudget.shared.reserve(reader, .rows)
        if cacheable, let previous = reader.measuredRows[key] {
            height = previous
            measured.insert(integersIn: ranges.indices)
            measured.remove(integersIn: visible)
        } else if ranges.count > 8 {
            var batches = [CGFloat: [Int]]()
            for i in ranges.indices where !visible.contains(i) && ranges[i].count == 1 {
                let col = ranges[i].lowerBound
                if cells[col].length > 0,
                    spans.isEmpty || reader.doc.blocks[piece.block].visibleSpans(in: cells[col]).isEmpty
                {
                    batches[geometry.widths[col] - 24, default: []].append(i)
                }
            }
            for (width, indices) in batches where indices.count > 4 {
                let values = indices.map { reader.model.text.substring(with: cells[ranges[$0].lowerBound]) }
                guard values.allSatisfy({ $0.rangeOfCharacter(from: .newlines) == nil }) else { continue }
                if let h = Self.maximumCellHeight(
                    values, width: width, style: reader.style, header: piece.row == 0)
                {
                    height = max(height, h + 14)
                    for i in indices { measured.insert(i) }
                }
            }
        }
        for i in ranges.indices where !measured.contains(i) {
            let run: RunView
            if visible.contains(i) {
                let n = i - visible.lowerBound
                if texts.count <= n { texts.append(RunView.acquire()) }
                run = texts[n]
            } else {
                if probe == nil { probe = RunView.acquire() }
                run = probe!
            }
            bind(run, reader, piece, grid, group: i)
            if visible.contains(i), let parent, run.superview !== parent { parent.addSubview(run) }
            height = max(height, run.frame.height + 14)
        }
        probe?.recycle()
        while texts.count > visible.count { texts.removeLast().recycle() }
        mounted = visible
        if cacheable {
            // Cache numbers only. Switching documents drops every entry.
            if reader.measuredRows.count >= 512 { reader.measuredRows.removeAll(keepingCapacity: true) }
            reader.measuredRows[key] = height
        }
        return height
    }

    mutating func pan(
        _ reader: ReadingView, _ piece: Piece, _ grid: Grid, rect: NSRect,
        texts: inout [RunView], parent: NSView
    ) {
        let next = window(at: rect.minX, width: rect.width)
        guard next != mounted else { return }
        var spares = [RunView]()
        for i in mounted where !next.contains(i) { spares.append(texts[i - mounted.lowerBound]) }
        var updated = [RunView]()
        for i in next {
            if mounted.contains(i) {
                updated.append(texts[i - mounted.lowerBound])
            } else {
                let run = spares.popLast() ?? RunView.acquire()
                bind(run, reader, piece, grid, group: i)
                if run.superview !== parent { parent.addSubview(run) }
                updated.append(run)
            }
        }
        for run in spares { run.recycle() }
        texts = updated
        mounted = next
    }

    func center(for position: Int) -> CGFloat {
        let col = cells.floorIndex(position) { $0.location }
        return geometry.origins[col] + geometry.widths[col] * 0.5
    }
}
