import Foundation

/// One original match per result. Offsets point into the immutable heading
/// titles. No attributed strings or document storage are kept in the index.
public struct HeadingHighlights {
    private struct LongHit {
        let row: UInt32
        let start: UInt32
        let end: UInt32
    }
    // Most matches have a constant byte length even at different positions.
    // Keep each column inline until its first change. A width-folded or
    // decomposed match may have a different length from the query.
    private struct Column {
        var first: UInt8 = 0
        var repeated = 0
        var tail = [UInt8]()
        var count: Int { repeated + tail.count }

        mutating func append(_ byte: UInt8) {
            if count == 0 { first = byte }
            if tail.isEmpty && first == byte { repeated += 1 } else { tail.append(byte) }
        }
        subscript(_ row: Int) -> UInt8 { row < repeated ? first : tail[row - repeated] }
    }
    private var long = [LongHit]()
    private var starts = Column()
    private var lengths = Column()
    public init() {}
    public var count: Int { starts.count }

    // Backing capacities only, excluding the fixed-size fields and array headers.
    var storageBytes: Int {
        starts.tail.capacity + lengths.tail.capacity + long.capacity * MemoryLayout<LongHit>.stride
    }

    public static func resolve(_ input: String, headings: [Heading], lines: Int?, exact: Bool = false, cancelled: () -> Bool = { false })
        throws -> (query: JumpQuery, highlights: Self)
    {
        var highlights = Self()
        let query = try JumpQuery.resolve(input, headings: headings, lines: lines, exact: exact, cancelled: cancelled) { title, range in
            let bytes = title.utf8
            let start = bytes.distance(from: bytes.startIndex, to: range.lowerBound)
            let end = bytes.distance(from: bytes.startIndex, to: range.upperBound)
            highlights.append(start, end)
        }
        return (query, highlights)
    }

    private mutating func append(_ start: Int, _ end: Int) {
        let length = end - start
        if start < 255 && (1...255).contains(length) {
            starts.append(UInt8(start))
            lengths.append(UInt8(length))
        } else {
            long.append(LongHit(row: UInt32(count), start: UInt32(start), end: UInt32(end)))
            starts.append(.max)
            lengths.append(0)
        }
    }

    public func preview(row: Int, heading: Heading) -> HeadingPreview? {
        guard row >= 0, row < count else { return nil }
        let start = starts[row]
        if start != .max {
            return HeadingPreview(heading.title, start: Int(start), end: Int(start) + Int(lengths[row]))
        }
        let hit = long[long.floorIndex(row) { Int($0.row) }]
        guard hit.row == row else { return nil }
        return HeadingPreview(heading.title, start: Int(hit.start), end: Int(hit.end))
    }
}

public struct HeadingPreview {
    public let before: String
    public let match: String
    public let after: String

    /// Copy a fixed amount of UTF-8 before inspecting character boundaries.
    /// A single composed character can otherwise span an entire document.
    init?(_ title: String, start: Int, end: Int) {
        let bytes = title.utf8
        guard start >= 0, end > start, end <= bytes.count else { return nil }
        func index(_ byte: Int) -> String.Index { bytes.index(bytes.startIndex, offsetBy: byte) }
        func boundary(_ i: Int) -> Bool { i == bytes.count || bytes[index(i)] & 0xc0 != 0x80 }
        guard boundary(start), boundary(end) else { return nil }
        func copy(_ lo: Int, _ hi: Int) -> String {
            String(decoding: bytes[index(lo)..<index(hi)], as: UTF8.self)
        }
        var lo = max(0, start - 192)
        while !boundary(lo) { lo += 1 }
        var left = copy(lo, start)
        if lo > 0 {
            // A sliced ZWJ sequence can re-segment as several characters.
            // Check the new boundary against the original. Skip an initial
            // run of regional indicators, whose pairing could depend on an
            // arbitrarily distant start outside the preview window.
            if !left.isEmpty { left.removeFirst() }
            while let scalar = left.unicodeScalars.first {
                if !(0x1f1e6...0x1f1ff).contains(scalar.value),
                    index(start - left.utf8.count).samePosition(in: title) != nil { break }
                left.removeFirst()
            }
            left = "…" + left
        }
        before = left
        var hi = min(start + 384, bytes.count)
        while !boundary(hi) { hi -= 1 }
        if end > hi {
            var clipped = copy(start, hi)
            if !clipped.isEmpty { clipped.removeLast() }
            match = clipped + "…"
            after = ""
        } else {
            match = copy(start, end)
            var right = copy(end, hi)
            if hi < bytes.count {
                if !right.isEmpty { right.removeLast() }
                right += "…"
            }
            after = right
        }
    }
}
