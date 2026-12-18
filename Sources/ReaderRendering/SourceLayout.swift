import Foundation
import ReaderCore

/// Rendered pieces have distinct kinds and metrics. In source mode one
/// piece per line is implicit. Store only the extra starts for long lines.
struct LayoutPieces: RandomAccessCollection {
    private struct Split {
        let index: UInt32
        let location: UInt32
    }
    private var rendered = [Piece]()
    private var rows: LinePositions?
    private var length = 0
    private var bound = 0
    private var splits = [Split]()
    var startIndex: Int { 0 }
    var endIndex: Int { rows.map { $0.count + splits.count } ?? rendered.count }
    var byteCost: Int {
        rendered.capacity * MemoryLayout<Piece>.stride + splits.capacity * MemoryLayout<Split>.stride
    }
    mutating func reserveCapacity(_ count: Int) { rendered.reserveCapacity(count) }
    mutating func append(_ piece: Piece) { rendered.append(piece) }

    mutating func useSource(_ source: Source, text: NSString) {
        rows = source.lineOffsets
        length = text.length
        bound = source.lineLengthBound
        guard bound > 780 else { return }
        source.lineOffsets.forEachLine(longerThan: 780, endingAt: length) { row, start, end in
            var p = start
            while end - p > 780 {
                p = NSMaxRange(text.rangeOfComposedCharacterSequence(at: p + 779))
                guard p < end else { break }
                splits.append(Split(index: UInt32(row + splits.count + 1), location: UInt32(p)))
            }
        }
    }

    func pieceIndex(at position: Int) -> Int {
        guard let rows else { return rendered.floorIndex(position) { $0.range.location } }
        var left = 0
        var right = splits.count
        while left < right {
            let mid = (left + right) / 2
            if splits[mid].location <= position { left = mid + 1 } else { right = mid }
        }
        return rows.floorIndex(position) + left
    }

    subscript(_ i: Int) -> Piece {
        guard let rows else { return rendered[i] }
        var left = 0
        var right = splits.count
        while left < right {
            let mid = (left + right) / 2
            if splits[mid].index <= i { left = mid + 1 } else { right = mid }
        }
        let row = i - left
        let first = left == 0 || splits[left - 1].index != i
        let last = left == splits.count || splits[left].index != i + 1
        let start = first ? rows[row] : Int(splits[left - 1].location)
        let end = last ? (row + 1 < rows.count ? rows[row + 1] : length) : Int(splits[left].location)
        return Piece(
            block: -1, range: NSRange(location: start, length: end - start), row: row, first: first, last: last,
            softWrap: !first || !last || end - start > 640, metric: .code, lines: 1)
    }

    // Visit only rows whose estimate can differ from a normal single line.
    // Even without wrapping, lines longer than 640 use a constrained width.
    func exceptions(columns: Int, wrap: Bool, _ visit: (Int, Int, Bool) -> Void) {
        let limit = wrap ? Swift.min(640, columns) : 640
        guard let rows, bound > limit else { return }
        var extra = 0
        rows.forEachLine(longerThan: limit, endingAt: length) { row, start, end in
            var p = start
            while extra < splits.count, splits[extra].index == row + extra + 1 {
                let next = Int(splits[extra].location)
                visit(row + extra, next - p, false)
                p = next
                extra += 1
            }
            visit(row + extra, end - p, true)
        }
    }
}

/// A uniform page has no per-line allocation. Other pages keep 64 local
/// prefix sums. A Fenwick tree stores the total deviations across pages.
struct SourceHeights {
    private static let span = 64
    private var baseline: CGFloat = 0
    private var pages = [[CGFloat]]()
    private var sums = [CGFloat]()
    var byteCost: Int {
        (sums.capacity + pages.reduce(0) { $0 + $1.capacity }) * MemoryLayout<CGFloat>.stride
            + pages.capacity * MemoryLayout<[CGFloat]>.stride
    }

    mutating func reset(_ pieces: LayoutPieces, size: CGFloat, columns: Int, wrap: Bool) {
        let count = (pieces.count + Self.span - 1) / Self.span
        baseline = ceil(size * 1.4 + 12)
        pages = Array(repeating: [], count: count)
        sums = Array(repeating: 0, count: count + 1)
        pieces.exceptions(columns: columns, wrap: wrap) { index, length, last in
            let lines = max(1, (length + columns - 1) / columns)
            let delta = ceil(CGFloat(lines) * size * 1.4 + (last ? 12 : 0)) - baseline
            guard delta != 0 else { return }
            let page = index / Self.span
            if pages[page].isEmpty { pages[page] = Array(repeating: 0, count: Self.span) }
            pages[page][index % Self.span] = delta
        }
        for page in pages.indices {
            if !pages[page].isEmpty {
                var total: CGFloat = 0
                pages[page].withUnsafeMutableBufferPointer { slots in
                    for i in slots.indices {
                        total += slots[i]
                        slots[i] = total
                    }
                }
                sums[page + 1] += total
            }
            let i = page + 1
            let parent = i + (i & -i)
            if parent < sums.count { sums[parent] += sums[i] }
        }
    }

    func top(_ index: Int) -> CGFloat {
        var page = index / Self.span
        let slot = index % Self.span
        var result = CGFloat(index) * baseline
        if slot > 0, !pages[page].isEmpty { result += pages[page][slot - 1] }
        while page > 0 {
            result += sums[page]
            page -= page & -page
        }
        return result
    }

    mutating func measure(_ index: Int, height: CGFloat) {
        let page = index / Self.span
        let slot = index % Self.span
        var delta = ceil(height) - baseline
        if !pages[page].isEmpty {
            delta -= pages[page][slot] - (slot == 0 ? 0 : pages[page][slot - 1])
        }
        guard delta != 0 else { return }
        if pages[page].isEmpty { pages[page] = Array(repeating: 0, count: Self.span) }
        pages[page].withUnsafeMutableBufferPointer { slots in
            for i in slot..<slots.count { slots[i] += delta }
        }
        var n = page + 1
        while n < sums.count {
            sums[n] += delta
            n += n & -n
        }
    }
}
