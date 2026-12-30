import Foundation

/// A summary, not an edit script. Regions can include unchanged lines.
/// Only small, owned excerpts survive the read operation.
public struct RevisionChanges {
    public struct Region {
        public let before: Range<Int>
        public let after: Range<Int>
        // A newline that connects a newly appended paragraph to the former
        // last line belongs to the exact byte range but not the excerpt.
        public let displayedBefore: Range<Int>
        public let displayedAfter: Range<Int>
        public let oldText: String
        public let newText: String
        public let sourcePosition: Int
        public let endings: (String, String)?
    }
    let previousDigest: Data
    public let revision: UUID
    public let regions: [Region]
    public let bomChanged: Bool
    public let hasBOM: Bool

    public func compares(_ old: Source, _ new: Source) -> Bool {
        previousDigest == old.digest && revision == new.revision
    }

    public func unchangedRow(_ row: Int) -> Int? {
        var shift = 0
        for region in regions {
            if region.before.contains(row) { return nil }
            if region.before.lowerBound > row { break }
            shift += region.after.count - region.before.count
        }
        return row + shift
    }

    public func forRevision(_ id: UUID) -> Self {
        Self(previousDigest: previousDigest, revision: id, regions: regions, bomChanged: bomChanged, hasBOM: hasBOM)
    }

    public static func compare(_ old: Source, _ new: Source, cancelled: () -> Bool = { false }) throws -> Self? {
        guard old.url == new.url, old.digest != new.digest else { return nil }
        var a = old.text
        var b = new.text
        let changes = try a.withUTF8 { lhs in
            try b.withUTF8 { rhs in
                try ChangesScanner(left: Lines(old, lhs), right: Lines(new, rhs)).scan(cancelled)
            }
        }
        let bom = new.size != new.text.utf8.count
        return Self(
            previousDigest: old.digest, revision: new.revision, regions: changes,
            bomChanged: bom != (old.size != old.text.utf8.count), hasBOM: bom)
    }
}

// Temporary byte views must remain within the two withUTF8 closures.
private struct Lines {
    let source: Source
    let bytes: UnsafeBufferPointer<UInt8>
    let count: Int
    init(_ source: Source, _ bytes: UnsafeBufferPointer<UInt8>) {
        self.source = source
        self.bytes = bytes
        let starts = source.lineBytes
        count = starts.count - (starts.last == bytes.count ? 1 : 0)
    }
    func offset(_ row: Int) -> Int { row < count ? source.lineBytes[row] : bytes.count }
    func fullRows(before byte: Int) -> Int {
        byte == bytes.count ? count : source.lineBytes.floorIndex(byte)
    }
    func suffixRows(since byte: Int) -> Int {
        let row = fullRows(before: byte)
        return count - row - (offset(row) == byte ? 0 : 1)
    }
    func content(_ row: Int) -> (end: Int, ending: String) {
        let start = offset(row)
        var end = offset(row + 1)
        if end > start, bytes[end - 1] == 10 {
            end -= 1
            if end > start, bytes[end - 1] == 13 { return (end - 1, "CRLF") }
            return (end, "LF")
        }
        if end > start, bytes[end - 1] == 13 { return (end - 1, "CR") }
        return (end, "EOF")
    }
    // A byte mismatch can fall in the middle of a scalar or a composed
    // character. Walk only within the affected cluster.
    func boundary(_ n: Int) -> Int {
        let text = source.text
        var i = n
        while i > 0 && i < bytes.count {
            if bytes[i] & 0xc0 != 0x80 {
                let idx = text.utf8.index(text.utf8.startIndex, offsetBy: i)
                if String.Index(idx, within: text) != nil { break }
            }
            i -= 1
        }
        return i
    }
    func meaningfulStart(_ range: Range<Int>) -> Range<Int> {
        for row in range.prefix(8) where content(row).end > offset(row) {
            return row..<range.upperBound
        }
        return range
    }
    func excerpt(_ range: Range<Int>, _ common: Int) -> String {
        guard let row = range.first else { return "" }
        let start = offset(row)
        let end = content(row).end
        let focus = boundary(min(end, start + common))
        let low = boundary(max(start, focus - 36))
        var high = boundary(min(end, focus + 144))
        if high == focus && high < end {
            let text = source.text
            let idx = text.utf8.index(text.startIndex, offsetBy: focus)
            high = focus + text[idx...].prefix(1).utf8.count
        }
        let snippet = String(decoding: bytes[low..<high], as: UTF8.self)
        return (low > start ? "…" : "") + snippet + (high < end ? "…" : "")
    }
}

private struct ChangesScanner {
    let left: Lines
    let right: Lines

    /// Walk common bytes in chunks, including for a single multi-MiB line.
    func common(_ a: Range<Int>, _ b: Range<Int>, reverse: Bool = false, _ cancelled: () -> Bool) throws -> Int {
        let n = min(a.count, b.count)
        var i = 0
        while i < n {
            if cancelled() { throw CancellationError() }
            let size = min(16_384, n - i)
            let x = reverse ? a.upperBound - i - size : a.lowerBound + i
            let y = reverse ? b.upperBound - i - size : b.lowerBound + i
            if memcmp(left.bytes.baseAddress! + x, right.bytes.baseAddress! + y, size) != 0 {
                for j in 0..<size {
                    let offset = reverse ? size - 1 - j : j
                    if left.bytes[x + offset] != right.bytes[y + offset] { return i + j }
                }
            }
            i += size
        }
        return i
    }

    /// Prefer a nearby identical line, ignoring ambiguous blank anchors. Bound both the number of
    /// candidates and the bytes compared. Fall back to a single broad region.
    func anchor(_ a: Range<Int>, _ b: Range<Int>) -> (Int, Int)? {
        // Equally spaced paragraph breaks can hide a whole inserted or
        // deleted section. Prefer matching its actual text, even farther out.
        var blank: (Int, Int)?
        for distance in 1...16 {
            for di in 0...distance {
                let i = a.lowerBound + di
                let j = b.lowerBound + distance - di
                guard i < a.upperBound, j < b.upperBound else { continue }
                let x = left.offset(i)
                let y = right.offset(j)
                let length = left.offset(i + 1) - x
                guard length <= 4096, length == right.offset(j + 1) - y,
                    left.content(i).end > x || di * 2 == distance
                else { continue }
                if memcmp(left.bytes.baseAddress! + x, right.bytes.baseAddress! + y, length) == 0 {
                    if left.content(i).end > x { return (i, j) }
                    if blank == nil { blank = (i, j) }
                }
            }
        }
        return blank
    }

    func scan(_ cancelled: () -> Bool) throws -> [RevisionChanges.Region] {
        if cancelled() { throw CancellationError() }
        var regions = [RevisionChanges.Region]()
        var a = 0
        var b = 0
        var endA = left.count
        var endB = right.count
        while a < endA || b < endB {
            let x = left.offset(a)
            let y = right.offset(b)
            let prefix = try common(x..<left.offset(endA), y..<right.offset(endB), cancelled)
            let same = min(left.fullRows(before: x + prefix) - a, right.fullRows(before: y + prefix) - b)
            a += same
            b += same
            if a == endA && b == endB { break }
            if regions.isEmpty {
                let suffix = try common(
                    left.offset(a)..<left.bytes.count, right.offset(b)..<right.bytes.count,
                    reverse: true, cancelled)
                let shared = min(
                    left.suffixRows(since: left.bytes.count - suffix),
                    right.suffixRows(since: right.bytes.count - suffix))
                endA -= shared
                endB -= shared
            }
            if cancelled() { throw CancellationError() }
            let next = regions.count < 11 ? anchor(a..<endA, b..<endB) : nil
            let before = a..<(next?.0 ?? endA)
            let after = b..<(next?.1 ?? endB)
            let both = !before.isEmpty && !after.isEmpty
            // Removing a variation selector or combining mark can put the
            // mismatch *after* the new glyph but inside the old glyph.
            let available = both ? max(0, x + prefix - left.offset(a)) : 0
            let shared = left.boundary(left.offset(a) + available) - left.offset(a)
            let oldEnd = left.content(a)
            let newEnd = right.content(b)
            let joinsLastLine =
                both && oldEnd.end == left.offset(a) + available
                && newEnd.end == right.offset(b) + available
                && (oldEnd.ending == "EOF" || newEnd.ending == "EOF")
                && (before.count > 1 || after.count > 1)
            let shownA = joinsLastLine ? (a + 1)..<before.upperBound : before
            let shownB = joinsLastLine ? (b + 1)..<after.upperBound : after
            let previewA = shownB.isEmpty ? left.meaningfulStart(shownA) : shownA
            let previewB = shownA.isEmpty ? right.meaningfulStart(shownB) : shownB
            let common = joinsLastLine ? 0 : shared
            let position = right.boundary(
                min(
                    right.content(previewB.lowerBound).end,
                    right.offset(previewB.lowerBound) + common))
            regions.append(
                .init(
                    before: before, after: after, displayedBefore: shownA, displayedAfter: shownB,
                    oldText: left.excerpt(previewA, common), newText: right.excerpt(previewB, common),
                    sourcePosition: right.source.utf16(position),
                    endings: both && !joinsLastLine && oldEnd.ending != newEnd.ending
                        ? (oldEnd.ending, newEnd.ending) : nil))
            a = before.upperBound
            b = after.upperBound
        }
        return regions
    }
}
