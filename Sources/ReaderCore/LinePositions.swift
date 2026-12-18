// Coordinates of line starts. One page holds 256 monotonic positions.
// Most deltas fit in 16 bits. If a very long line overflows a page, only
// the remaining suffix of that page needs absolute 32-bit coordinates.
public struct LinePositions: RandomAccessCollection, Equatable {
    private struct Page: Equatable {
        let base: UInt32
        var adjustment: Int32 = 0
    }

    private var pages = [Page]()
    private var deltas = [UInt16]()
    private var wide = [UInt32]()

    public var startIndex: Int { 0 }
    public var endIndex: Int { deltas.count }
    public subscript(index: Int) -> Int {
        let delta = deltas[index]
        let page = pages[index >> 8]
        if delta == .max { return Int(wide[index + Int(page.adjustment)]) }
        return Int(page.base) + Int(delta)
    }

    var byteCost: Int {
        pages.capacity * MemoryLayout<Page>.stride + deltas.capacity * MemoryLayout<UInt16>.stride
            + wide.capacity * MemoryLayout<UInt32>.stride
    }

    mutating func append(_ value: Int) {
        let index = deltas.count
        // Avoid doubling the largest allocation just below the source limit.
        if index > Source.lineLimit / 2 && index == deltas.capacity {
            deltas.reserveCapacity(Source.lineLimit)
        }
        if index & 255 == 0 {
            pages.append(Page(base: UInt32(value)))
            deltas.append(0)
            return
        }
        let page = index >> 8
        let distance = value - Int(pages[page].base)
        if distance < Int(UInt16.max) {
            deltas.append(UInt16(distance))
        } else {
            if deltas[index - 1] != .max {
                pages[page].adjustment = Int32(wide.count - index)
            }
            deltas.append(.max)
            wide.append(UInt32(value))
        }
    }

    mutating func reserveCapacity(_ count: Int) {
        deltas.reserveCapacity(count)
        pages.reserveCapacity((count + 255) >> 8)
    }

    mutating func append(contentsOf values: Slice<Self>) {
        for i in values.indices { append(values[i]) }
    }

    public func floorIndex(_ value: Int) -> Int {
        guard !pages.isEmpty, value >= Int(pages[0].base) else { return 0 }
        // Search only the small page directory first. All comparisons in
        // the common second stage then use the stored deltas directly.
        var page = 0
        var stop = pages.count
        while page + 1 < stop {
            let mid = (page + stop) >> 1
            if Int(pages[mid].base) <= value { page = mid } else { stop = mid }
        }
        var left = page << 8
        var right = Swift.min(left + 256, deltas.count)
        let needle = value - Int(pages[page].base)
        if needle < Int(UInt16.max) {
            while left + 1 < right {
                let mid = (left + right) >> 1
                if Int(deltas[mid]) <= needle { left = mid } else { right = mid }
            }
        } else {
            let adjustment = Int(pages[page].adjustment)
            while left + 1 < right {
                let mid = (left + right) >> 1
                if deltas[mid] != .max || Int(wide[mid + adjustment]) <= value {
                    left = mid
                } else { right = mid }
            }
        }
        return left
    }
}

extension LinePositions {
    // Only LF, CR or CRLF can occupy a completely empty physical line.
    // A one-byte line followed by LF can also match, so the parser still
    // confirms the actual bytes. Avoid walking a whole file with no gaps.
    var mayHaveEmptyLine: Bool {
        guard count > 1 else { return false }
        var previous = self[0]
        for i in 1..<count {
            let next = self[i]
            if next - previous <= 2 { return true }
            previous = next
        }
        return false
    }

    // Traverse the compressed offsets here so the hot subscript remains
    // visible to the optimizer across module boundaries.
    public func forEachLine(longerThan limit: Int, endingAt end: Int, _ visit: (Int, Int, Int) -> Void) {
        guard !isEmpty else { return }
        var start = self[0]
        for row in indices {
            let next = row + 1 == count ? end : self[row + 1]
            if next - start > limit { visit(row, start, next) }
            start = next
        }
    }
}
