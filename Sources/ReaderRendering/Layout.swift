import AppKit
import ReaderCore

public struct ReadingStyle: Equatable {
    public var size: CGFloat = 16
    public var spacing: CGFloat = 1.6
    public var width: CGFloat = 800
    public var font = ""
    public var wrap = false
    public var dark = false
    public var language = ReaderLanguage.chinese
    public var chinese: Bool {
        get { language == .chinese }
        set { language = newValue ? .chinese : .english }
    }
    public var imagePolicy = RemoteImagePolicy()
    public var allowedImageSites = Set<RemoteImageSite>()
    public var remote: Bool {
        get { imagePolicy.mode == .allHTTPS }
        set { imagePolicy.mode = newValue ? .allHTTPS : .manual }
    }
    public func allowsImage(_ site: RemoteImageSite) -> Bool {
        imagePolicy.allows(site) || allowedImageSites.contains(site)
    }
    public init() {}
    var green: NSColor {
        dark
            ? NSColor(srgbRed: 0.39, green: 0.86, blue: 0.70, alpha: 1)
            : NSColor(srgbRed: 0.02, green: 0.42, blue: 0.33, alpha: 1)
    }
    var ink: NSColor {
        dark ? NSColor(white: 0.89, alpha: 1) : NSColor(srgbRed: 0.14, green: 0.16, blue: 0.18, alpha: 1)
    }
    var paper: NSColor { dark ? NSColor(white: 0.112, alpha: 1) : .white }
    var tint: NSColor {
        dark ? NSColor(white: 0.16, alpha: 1) : NSColor(srgbRed: 0.956, green: 0.966, blue: 0.97, alpha: 1)
    }
    var mono: NSFont { .monospacedSystemFont(ofSize: size * 0.88, weight: .regular) }
    var normal: NSFont { NSFont(name: font, size: size) ?? .systemFont(ofSize: size) }
    func footnoteLabel(_ n: Int, _ definition: Bool) -> String {
        definition
            ? label("返回脚注 \(n) 的引用处", "Return to reference \(n)")
            : label("跳到脚注 \(n)", "Go to footnote \(n)")
    }
    func label(_ zh: String, _ en: ReaderMessage) -> String { language.text(zh, en) }
}

// Read in bounded windows. Repeated backwards NSString searches are
// expensive for unbroken paragraphs, particularly on bridged strings.
// Only scan for literal ASCII separators. Grapheme boundaries still
// come from NSString on the complete string, never a truncated page.
private struct LayoutScanner {
    let text: NSString
    var blockEnd = 0
    private let page: UnsafeMutableBufferPointer<unichar>
    private var base = 0
    private var limit = 0

    init(_ text: NSString, page: UnsafeMutableBufferPointer<unichar>) {
        self.text = text
        self.page = page
    }

    private mutating func load(_ start: Int) {
        base = start
        limit = min(start + page.count, blockEnd)
        text.getCharacters(page.baseAddress!, range: NSRange(location: base, length: limit - base))
    }

    mutating func afterLast(_ unit: unichar, from start: Int, to end: Int) -> Int? {
        // A search covers at most 780 units (before cluster expansion).
        if start < base || end > limit { load(start) }
        var i = end - base
        while i > start - base {
            i -= 1
            if page[i] == unit { return base + i + 1 }
        }
        return nil
    }

    mutating func codeCounts(from start: Int, to end: Int, lineStart: inout Int) -> (lines: Int, bytes: Int) {
        var lines = 0
        var bytes = 0
        var cursor = start
        while cursor < end {
            if cursor < base || cursor >= limit { load(cursor) }
            let stop = min(end, limit)
            for i in (cursor - base)..<(stop - base) {
                let unit = page[i]
                if unit == 10 { lines += 1 }
                // Match CharacterSet.newlines, including Unicode separators.
                if (10...13).contains(unit) || unit == 0x85 || unit == 0x2028 || unit == 0x2029 {
                    lineStart = base + i + 1
                }
                // Valid UTF-16 from the parser. Each surrogate pair
                // contributes four UTF-8 bytes, even across two pages.
                if unit < 0x80 { bytes += 1 }
                else if unit < 0x800 || (0xD800...0xDFFF).contains(unit) { bytes += 2 }
                else { bytes += 3 }
            }
            cursor = stop
        }
        return (lines, bytes)
    }
}

struct Piece {
    // The parser limits all byte, character, row and block positions well
    // below 32 bits. Keep the hot layout index compact even for 600k lines.
    private let index: Int32
    private let start, length: UInt32
    private let number: UInt32
    private let cellNumber: UInt16
    var stackedColumn: Int? { cellNumber == .max ? nil : Int(cellNumber) }
    // A code slice contains at most 780 UTF-16 units. Its hard line
    // count and the estimate type fit in the two bytes beside cellNumber.
    enum Metric: UInt16 { case text, code, table, title, subtitle, rule, media, picture }
    // Bound initial work in photo galleries before dimensions arrive.
    // Do not turn a viewport of two photographs into dozens of text tiles.
    var pictureSpace: CGFloat { metric == .picture ? 220 : 0 }
    private let flags: UInt16
    private var metric: Metric { Metric(rawValue: (flags >> 3) & 7)! }
    private var hardLines: Int { Int(flags >> 6) }
    var first: Bool { flags & 1 != 0 }
    var last: Bool { flags & 2 != 0 }
    var softWrap: Bool { flags & 4 != 0 }
    var block: Int { Int(index) }
    var range: NSRange { NSRange(location: Int(start), length: Int(length)) }
    // Rendered code has no table or source row. Use that same word for
    // the start of the line entering this slice, including soft wraps.
    var codeLineStart: Int? { block >= 0 && metric == .code ? Int(number) : nil }
    var row: Int { codeLineStart == nil ? Int(number) : 0 }
    init(
        block: Int, range: NSRange, row: Int = 0, first: Bool = true, last: Bool = true,
        softWrap: Bool = false, stackedColumn: Int? = nil,
        metric: Metric = .text, lines: Int = 0, codeLineStart: Int? = nil
    ) {
        index = Int32(block)
        start = UInt32(range.location)
        length = UInt32(range.length)
        number = UInt32(codeLineStart ?? row)
        cellNumber = stackedColumn.map { UInt16($0) } ?? .max
        precondition(lines < 1024)
        let bits: UInt16 = (first ? 1 : 0) | (last ? 2 : 0) | (softWrap ? 4 : 0)
        flags = bits | (metric.rawValue << 3) | (UInt16(lines) << 6)
    }
    func estimate(_ style: ReadingStyle, line: CGFloat, columns: Int) -> CGFloat {
        switch metric {
        case .text: return line * CGFloat(max(1, (Int(length) + columns - 1) / columns)) + (last ? 12 : 0)
        case .table: return line + 12 + (first ? 34 : 0)
        case .title: return line * 2.2 + 16
        case .subtitle: return line * 1.5 + 16
        case .rule: return 26
        case .picture: return pictureSpace + line + 20
        case .media: return 90
        case .code:
            let lines = softWrap || style.wrap ? max(hardLines, (Int(length) + columns - 1) / columns) : hardLines
            return CGFloat(lines) * style.size * 1.4 + (first && block >= 0 ? 38 : 0) + (last ? 12 : 0)
        }
    }
}

// Prefix heights support local remeasurement without moving all later rows.
struct Layout {
    static func columnWidth(_ style: ReadingStyle, _ w: CGFloat, source: Bool) -> CGFloat {
        // Source already has a fixed line-number gutter. Reading width
        // limits belong to the rendered document only.
        if source { return max(140, w - 32) }
        return max(140, min(style.width == 0 ? w : style.width, w - 64))
    }
    private var revision: UUID?
    private var folds = Set<Int>()
    var pieces = LayoutPieces()
    private var rawHeights = SourceHeights()
    var indexBytes: Int {
        pieces.byteCost + rawHeights.byteCost + sums.capacity * MemoryLayout<CGFloat>.stride
    }
    var sums = [CGFloat]()
    var text: NSString = ""
    var width: CGFloat = 0
    var source = false
    // Reuse the visibility pass so reaching the end never scans folded sections.
    private(set) var lastHeadingBlock: Int?
    private(set) var hasTables = false
    private(set) var plainCode = Set<Int>()
    var full: CGFloat { top(pieces.count) + 60 }
    func top(_ i: Int) -> CGFloat {
        if source { return 24 + rawHeights.top(i) }
        var n = i
        var y: CGFloat = 24
        while n > 0 {
            y += sums[n]
            n -= n & -n
        }
        return y
    }
    func at(_ y: CGFloat) -> Int {
        if !source, sums.count > 1 {
            // Descend the Fenwick tree once. A binary search calling
            // top() at every probe would walk the same subtrees again.
            let count = sums.count - 1
            var step = 1 << (Int.bitWidth - count.leadingZeroBitCount - 1)
            var offset = 0
            var prefix: CGFloat = 24
            while step > 0 {
                let next = offset + step
                if next <= count, prefix + sums[next] <= y {
                    prefix += sums[next]
                    offset = next
                }
                step >>= 1
            }
            return min(offset, count - 1)
        }
        var l = 0
        var r = pieces.count
        while l < r {
            let m = (l + r) / 2
            if top(m + 1) <= y { l = m + 1 } else { r = m }
        }
        return min(l, max(0, pieces.count - 1))
    }
    func index(_ pos: Int) -> Int { pieces.pieceIndex(at: pos) }
    mutating func measure(_ i: Int, _ h: CGFloat) {
        if source { rawHeights.measure(i, height: h); return }
        // The Fenwick node holds the height plus preceding subtrees.
        // Remove those subtrees to recover a point in one step on
        // average, without a second height array for every visible tab.
        var n = i + 1
        var previous = sums[n]
        let stop = n & (n - 1)
        var cursor = i
        while cursor > stop {
            previous -= sums[cursor]
            cursor &= cursor - 1
        }
        let delta = ceil(h) - previous
        if delta == 0 { return }
        while n < sums.count {
            sums[n] += delta
            n += n & -n
        }
    }
    mutating func build(
        _ doc: Snapshot, _ style: ReadingStyle, _ w: CGFloat, _ raw: Bool, _ expanded: Set<Int>,
        rawText: NSString? = nil
    ) {
        // Reflow must not rescan a multi-megabyte string, traverse the
        // parser's block list or repeat Unicode boundary detection.
        if doc.revision == revision, raw == source, raw || text === doc.body, folds == expanded {
            width = Self.columnWidth(style, w, source: raw)
            estimateHeights(style)
            return
        }
        self = Layout()
        revision = doc.revision
        folds = expanded
        width = Self.columnWidth(style, w, source: raw)
        source = raw
        text = raw ? (rawText ?? doc.source.text as NSString) : doc.body
        if raw {
            lastHeadingBlock = doc.headings.last?.block
            pieces.useSource(doc.source, text: text)
            estimateHeights(style)
            return
        }
        // One bounded, uninitialized scratch window shared by all blocks.
        // Its lifetime ends before allocating the height index.
        withUnsafeTemporaryAllocation(of: unichar.self, capacity: 4096) { page in
            buildPieces(doc, expanded, page)
        }
        estimateHeights(style)
    }

    private mutating func buildPieces(
        _ doc: Snapshot, _ expanded: Set<Int>, _ page: UnsafeMutableBufferPointer<unichar>
    ) {
        let estimate = doc.blocks.reduce(0) { count, block in
            if case .table(let grid) = block.kind { return count + grid.rows.count }
            return count + 1
        }
        pieces.reserveCapacity(estimate)
        var scanner = LayoutScanner(text, page: page)
        func slice(
            _ range: NSRange, _ index: Int, code: Bool, row: Int = 0, column: Int? = nil,
            maxLength: Int? = nil
        ) {
            // Hundreds of one-character image labels can fit into a single
            // ordinary text slice. Bound the number of live image requests
            // independently of the character limit. Image spans are emitted
            // in source order, even inside a surrounding link or emphasis.
            var images = [Int]()
            // A formula occupies one UTF-16 slot but can span a full line.
            // Account for its typesetting work, even in a short paragraph.
            var equations = [(offset: Int, weight: Int)]()
            if !code, column == nil, doc.blocks[index].spans.count > 1 {
                for span in doc.blocks[index].spans {
                    switch span.style {
                    case .image: images.append(span.range.location)
                    case .math(let tex):
                        equations.append((span.range.location, min(120, max(6, tex.utf8.count))))
                    default: break
                    }
                }
            }
            var image = 0
            var equation = 0
            var start = range.location
            // A long paragraph may be followed by thousands of unrelated
            // cells. Do not copy them into the scanner's lookahead.
            scanner.blockEnd = NSMaxRange(range)
            let firstPiece = pieces.count
            var codeBytes = 0
            var lineStart = range.location
            var breaks = 0
            repeat {
                // Bound TextKit backing surfaces during simultaneous scroll,
                // source switching and distant jumps. Prefer a word boundary
                // within the final few words without changing the logical text.
                let maximum = maxLength ?? (code ? 780 : 520)
                var end = min(NSMaxRange(range), start + maximum)
                // Keep short lines of a large code block in smaller batches.
                // Never insert an extra wrap into a long line.
                if code, range.length >= 4096, end - start > 320,
                    let split = scanner.afterLast(10, from: start, to: start + 320)
                {
                    end = split
                } else if end < NSMaxRange(range) {
                    if let newline = scanner.afterLast(10, from: start, to: end) {
                        end = newline
                    } else {
                        if !code, let space = scanner.afterLast(32, from: end - 48, to: end) {
                            end = space
                        }
                        if code && end - start > 480 {
                            // A continued line is already visually wrapped. Bound
                            // its shaped glyphs even when every field is colored.
                            end = start + 480
                        }
                        end = NSMaxRange(text.rangeOfComposedCharacterSequence(at: end - 1))
                        // Never divide a reference into two independent buttons.
                        // Only inspect the span index near a possible “[123]” split.
                        if !code, end < NSMaxRange(range), !doc.blocks[index].spans.isEmpty {
                            let before = text.character(at: end - 1)
                            let after = text.character(at: end)
                            if before == 91 || (48...57).contains(before),
                                after == 93 || (48...57).contains(after)
                            {
                                let probe = NSRange(location: end, length: 1)
                                for span in doc.blocks[index].visibleSpans(in: probe) {
                                    if case .footnote = span.style, span.range.location < end,
                                        span.range.location > start
                                    {
                                        end = span.range.location
                                        break
                                    }
                                }
                            }
                        }
                    }
                }
                var cost = 0
                var next = equation
                while equations.count > 2, next < equations.count, equations[next].offset < end {
                    let (offset, weight) = equations[next]
                    if cost > 0 && cost + weight > 120 {
                        end = min(end, NSMaxRange(text.rangeOfComposedCharacterSequence(at: offset - 1)))
                        break
                    }
                    cost += weight
                    next += 1
                }
                let picture = images.count > 1 && image < images.count && images[image] < end
                if picture {
                    if image + 1 < images.count, images[image + 1] < end {
                        // A combining mark can start the next label. Keep
                        // the entire grapheme together, including both spans.
                        let last = images[image + 1] - 1
                        end = min(end, NSMaxRange(text.rangeOfComposedCharacterSequence(at: last)))
                    }
                    while image < images.count && images[image] < end { image += 1 }
                }
                while equation < equations.count && equations[equation].offset < end { equation += 1 }
                let r = NSRange(location: start, length: end - start)
                let first = start == range.location
                let last = end >= NSMaxRange(range)
                var lines = 0
                var softWrap = false
                let enteringLine = lineStart
                if code {
                    lines = 1
                    if r.length > 0 {
                        let counts = scanner.codeCounts(from: start, to: end, lineStart: &lineStart)
                        lines = max(1, counts.lines)
                        codeBytes += counts.bytes
                        breaks += counts.lines
                        if last {
                            let total = breaks + (text.character(at: end - 1) == 10 ? 0 : 1)
                            if codeBytes > 256 << 10 || total > 10000 { plainCode.insert(index) }
                        }
                    }
                    let continued = !first && text.character(at: start - 1) != 10
                    let continues = !last && text.character(at: end - 1) != 10
                    softWrap = continued || continues || (r.length > 640 && lines == 1)
                }
                pieces.append(
                    Piece(
                        block: index, range: r, row: row, first: first, last: last,
                        softWrap: softWrap, stackedColumn: column,
                        metric: code ? .code : (picture ? .picture : .text), lines: lines,
                        codeLineStart: code ? enteringLine : nil))
                // A single giant block can dwarf the entire block count.
                // Estimate from the first 32 real slices (including wraps).
                // Cap speculation when the prefix is unusually dense.
                if range.length >= 262144, pieces.count - firstPiece == 32 {
                    let units = max(240, (end - range.location) / 32)
                    let forecast = range.length / units
                    pieces.reserveCapacity(firstPiece + forecast + forecast / 16)
                }
                start = end
            } while start < NSMaxRange(range)
        }
        for (i, b) in doc.blocks.enumerated() where b.folds.allSatisfy(expanded.contains) {
            switch b.kind {
            case .table(let grid):
                hasTables = true
                for n in grid.rows.indices {
                    guard let row = grid.rows.bounds(of: n) else { continue }
                    // Preserve source order and monotone lookup positions. An unusually
                    // tall row is read one cell at a time, in virtualized fragments.
                    if row.length > 2048 && grid.rows[n].contains(where: { $0.length > 2048 }) {
                        for (col, cell) in grid.rows[n].enumerated() {
                            slice(cell, i, code: false, row: n, column: col)
                        }
                        continue
                    }
                    pieces.append(
                        Piece(
                            block: i, range: row, row: n, first: n == 0,
                            last: n == grid.rows.count - 1, metric: .table))
                }
            case .code: slice(b.range, i, code: true)
            case .heading(let level):
                lastHeadingBlock = i
                if b.range.length > 520
                    || b.spans.contains(where: {
                        switch $0.style {
                        case .image, .math: return true
                        default: return false
                        }
                    })
                {
                    slice(b.range, i, code: false, maxLength: 240)
                } else {
                    pieces.append(Piece(block: i, range: b.range, metric: level < 3 ? .title : .subtitle))
                }
            case .rule: pieces.append(Piece(block: i, range: b.range, metric: .rule))
            case .diagram, .formula: pieces.append(Piece(block: i, range: b.range, metric: .media))
            case .paragraph:
                if b.range.length <= 520, let first = b.spans.first,
                    case .image = first.style, first.range == b.range
                {
                    pieces.append(Piece(block: i, range: b.range, metric: .picture))
                } else if b.range.length <= 520, b.spans.count <= 1 {
                    // A single short run has no inter-image or equation
                    // boundary to resolve. Avoid setting up a slice loop.
                    pieces.append(Piece(block: i, range: b.range))
                } else {
                    // Frequent supplementary characters (emoji and rare
                    // ideographs) often require many font fallback runs.
                    var limit: Int?
                    if b.range.length >= 65536, b.spans.isEmpty {
                        let sample = text.substring(with: NSRange(location: b.range.location, length: 512))
                        if sample.utf16.lazy.filter({ (0xD800...0xDBFF).contains($0) }).prefix(12).count == 12
                        {
                            limit = 360
                        }
                    }
                    if b.range.length > 520, b.spans.count >= 24 {
                        // Sample a bounded prefix once. Very dense references and
                        // repeated font fallback make each newly exposed line expensive.
                        var notes = 0
                        var near = 0
                        for span in b.spans.prefix(64) {
                            if case .footnote = span.style {
                                notes += 1
                                if span.range.location - b.range.location < 400 { near += 1 }
                            }
                        }
                        if notes >= 12 {
                            let sample = NSRange(location: b.range.location, length: 400)
                            let dense =
                                near >= 48
                                || (near >= 6
                                    && text.substring(with: sample).utf16
                                        .lazy.filter { (0xD800...0xDBFF).contains($0) }.prefix(12).count == 12)
                            limit = dense ? 200 : 400
                        }
                    }
                    slice(b.range, i, code: false, maxLength: limit)
                }
            default: slice(b.range, i, code: false)
            }
        }
    }

    private mutating func estimateHeights(_ style: ReadingStyle) {
        let line = style.size * style.spacing
        let columns = max(10, Int(width / (style.size * 0.65)))
        if source {
            rawHeights.reset(pieces, size: style.size, columns: columns, wrap: style.wrap)
            return
        }
        if sums.count != pieces.count + 1 { sums = [CGFloat](repeating: 0, count: pieces.count + 1) }
        for n in pieces.indices {
            let h = ceil(pieces[n].estimate(style, line: line, columns: columns))
            sums[n + 1] = h
        }
        for i in sums.indices.dropFirst() {
            let parent = i + (i & -i)
            if parent < sums.count { sums[parent] += sums[i] }
        }
    }
}
