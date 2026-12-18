import Foundation

/// Rendered text can contain millions of Unicode separators in a single
/// source line. Readers share this lazy directory, never their selection.
public final class BodyLineIndex {
    private struct Chunk {
        let before: UInt32
        let offset: UInt32
    }
    private let text: NSString
    private let length: Int
    private static let chunk = 8192
    private static let width = 128
    private static let sparseLimit = 256
    // NSAccessibility range callbacks are nonisolated. Protect the page and
    // directory together without using the reader or dispatching to the UI.
    private let lock = NSLock()
    private var chunks = [Chunk]()
    private var data = [UInt16]()
    private var current = -1
    private var breaks = SIMD2<UInt64>()

    init(_ text: NSString) {
        self.text = text
        length = text.length
    }

    static func estimatedCost(length: Int) -> Int {
        // Each chunk owns at most 256 offsets or 64 cumulative counts.
        1024 + ((length + chunk - 1) / chunk + 1) * (16 + sparseLimit * 4)
    }

    var byteCost: Int {
        lock.lock()
        defer { lock.unlock() }
        return chunks.capacity * MemoryLayout<Chunk>.stride + data.capacity * MemoryLayout<UInt16>.stride
    }
    var scanned: Int {
        lock.lock()
        defer { lock.unlock() }
        return covered
    }
    private var covered: Int { min(length, max(0, chunks.count - 1) * Self.chunk) }

    // A CRLF ends at the LF, including across chunk and page boundaries.
    // The caller supplies one lookahead code unit (a zero at EOF).
    @inline(__always)
    private static func ending(_ p: UnsafePointer<UInt16>, _ i: Int) -> Bool {
        let c = p[i]
        return c == 10 || c == 0x2028 || c == 0x2029 || (c == 13 && p[i + 1] != 10)
    }

    private func extend(position: Int = 0, row: Int = 0) {
        var start = covered
        var total = Int(chunks.last?.before ?? 0)
        guard start < length, start < position || total < row else { return }
        if chunks.isEmpty { chunks.append(Chunk(before: 0, offset: 0)) }
        let capacity = Self.chunk + 1 + Self.sparseLimit + Self.chunk / Self.width
        withUnsafeTemporaryAllocation(of: UInt16.self, capacity: capacity) { buffer in
            let p = buffer.baseAddress!
            let offsets = p + Self.chunk + 1
            let counts = offsets + Self.sparseLimit
            while start < length && (start < position || total < row) {
                let size = min(Self.chunk, length - start)
                p[size] = 0
                text.getCharacters(p, range: NSRange(location: start, length: min(size + 1, length - start)))
                var n = 0
                for i in stride(from: 0, to: size, by: Self.width) {
                    let end = min(i + Self.width, size)
                    if n < Self.sparseLimit {
                        for j in i..<end where Self.ending(p, j) {
                            if n < Self.sparseLimit { offsets[n] = UInt16(j + 1) }
                            n += 1
                        }
                    } else {
                        for j in i..<end where Self.ending(p, j) { n += 1 }
                    }
                    counts[i / Self.width] = UInt16(n)
                }
                if n <= Self.sparseLimit {
                    data.append(contentsOf: UnsafeBufferPointer(start: offsets, count: n))
                } else {
                    let pages = (size + Self.width - 1) / Self.width
                    data.append(contentsOf: UnsafeBufferPointer(start: counts, count: pages))
                }
                total += n
                chunks.append(Chunk(before: UInt32(total), offset: UInt32(data.count)))
                start += size
            }
        }
    }

    // Only dense chunks need to revisit the text. A pair of 64-bit masks
    // answers all positions and line ranges on the most recent page.
    private func page(at start: Int) -> SIMD2<UInt64> {
        if current != start {
            let n = min(Self.width, length - start)
            breaks = withUnsafeTemporaryAllocation(of: UInt16.self, capacity: Self.width + 1) { buffer in
                let p = buffer.baseAddress!
                p[n] = 0
                text.getCharacters(p, range: NSRange(location: start, length: min(n + 1, length - start)))
                var bits = SIMD2<UInt64>()
                for offset in stride(from: 0, to: n, by: 64) {
                    var word: UInt64 = 0
                    for i in offset..<min(offset + 64, n) where Self.ending(p, i) {
                        word |= 1 << (i - offset)
                    }
                    bits[offset >> 6] = word
                }
                return bits
            }
            current = start
        }
        return breaks
    }

    public func line(at index: Int) -> Int {
        guard index >= 0 && index <= length else { return NSNotFound }
        if index == 0 { return 0 }
        lock.lock()
        defer { lock.unlock() }
        extend(position: index)
        let k = index / Self.chunk
        let offset = index % Self.chunk
        let entry = chunks[k]
        var result = Int(entry.before)
        if offset == 0 { return result }
        let first = Int(entry.offset)
        if chunks[k + 1].before - entry.before <= Self.sparseLimit {
            return result + lowerBound(k, offset + 1) - first
        }
        let number = offset / Self.width
        let rest = offset % Self.width
        let previous = number == 0 ? 0 : Int(data[first + number - 1])
        result += previous
        if rest == 0 || data[first + number] == previous { return result }
        let bits = page(at: index - rest)
        if rest >= 64 { result += bits[0].nonzeroBitCount }
        return result + (bits[rest >> 6] & ((1 << (rest & 63)) - 1)).nonzeroBitCount
    }

    private func lowerBound(_ k: Int, _ value: Int) -> Int {
        var i = Int(chunks[k].offset)
        var end = Int(chunks[k + 1].offset)
        while i < end {
            let mid = (i + end) / 2
            if data[mid] < value { i = mid + 1 } else { end = mid }
        }
        return i
    }

    private func start(of row: Int, in k: Int) -> Int {
        let entry = chunks[k]
        let base = k * Self.chunk
        let first = Int(entry.offset)
        let local = row - Int(entry.before)
        if chunks[k + 1].before - entry.before <= Self.sparseLimit {
            return base + Int(data[first + local - 1])
        }
        let i = lowerBound(k, local)
        let start = base + (i - first) * Self.width
        let bits = page(at: start)
        var skip = local - 1 - (i == first ? 0 : Int(data[i - 1]))
        let left = bits[0].nonzeroBitCount
        let second = skip >= left
        if second { skip -= left }
        var word = second ? bits[1] : bits[0]
        for _ in 0..<skip { word &= word - 1 }
        return start + (second ? 64 : 0) + word.trailingZeroBitCount + 1
    }

    public func range(of row: Int) -> NSRange? {
        guard row >= 0 && row <= length else { return nil }
        lock.lock()
        defer { lock.unlock() }
        extend(row: row + 1)
        let total = Int(chunks.last?.before ?? 0)
        guard row <= total else { return nil }
        let k = row == 0 ? 0 : chunks.floorIndex(row - 1) { Int($0.before) }
        let a = row == 0 ? 0 : start(of: row, in: k)
        if row == total { return NSRange(location: a, length: length - a) }
        let next = chunks[k + 1].before > row ? k : chunks.floorIndex(row) { Int($0.before) }
        return NSRange(location: a, length: start(of: row + 1, in: next) - a)
    }
}
