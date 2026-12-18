import Foundation

/// Sparse polynomial fingerprints of *rendered UTF-16*. A bookmark can test
/// whether text to its left or right survived an edit, even inside a single
/// large code block. Used for positioning only, never as a file identity.
struct AnchorIndex {
    struct Section: Codable, Equatable {
        let offset: Int
        let hash: UInt64
    }

    struct Edges: Codable, Equatable {
        let length: Int
        let prefix: UInt64
        let suffix: UInt64
        var section: Section? = nil
    }

    private static let stride = 1024
    private static let base: UInt64 = 0x9E37_79B1_85EB_CA87
    private let checkpoints: [UInt64]
    private let whole: UInt64
    var byteCost: Int { checkpoints.capacity * MemoryLayout<UInt64>.stride }

    static func estimatedCost(upperBound: Int) -> Int {
        // Allow room for the array header and allocator rounding.
        128 + (upperBound / stride + 1) * MemoryLayout<UInt64>.stride * 2
    }

    init(_ text: NSString) {
        self.init(text, cancelled: { false })!
    }

    init?(_ text: NSString, cancelled: () -> Bool) {
        let n = text.length
        var points = [UInt64]()
        points.reserveCapacity(n / Self.stride + 1)
        var hash: UInt64 = 0
        points.append(hash)
        var start = 0
        while start < n {
            if start.isMultiple(of: 128 << 10), cancelled() { return nil }
            let count = min(Self.stride, n - start)
            hash = Self.extend(hash, text, start, count)
            if count == Self.stride { points.append(hash) }
            start += count
        }
        checkpoints = points
        whole = hash
    }

    private static func extend(_ initial: UInt64, _ text: NSString, _ start: Int, _ count: Int) -> UInt64 {
        guard count > 0 else { return initial }
        return withUnsafeTemporaryAllocation(of: unichar.self, capacity: stride) { units in
            text.getCharacters(units.baseAddress!, range: NSRange(location: start, length: count))
            var value = initial
            // Evaluate four terms at once to shorten the dependency chain.
            // This is exactly the same polynomial as the scalar tail.
            let square = base &* base
            let cube = square &* base
            let fourth = square &* square
            var i = 0
            while i + 4 <= count {
                let a = (UInt64(units[i]) + 1) &* cube
                let b = (UInt64(units[i + 1]) + 1) &* square
                let c = (UInt64(units[i + 2]) + 1) &* base
                let d = UInt64(units[i + 3]) + 1
                value = value &* fourth &+ ((a &+ b) &+ (c &+ d))
                i += 4
            }
            for i in i..<count {
                value = value &* base &+ (UInt64(units[i]) + 1)
            }
            return value
        }
    }

    private func prefix(_ text: NSString, through end: Int) -> UInt64 {
        if end == text.length { return whole }
        let i = end / Self.stride
        let start = i * Self.stride
        return Self.extend(checkpoints[i], text, start, end - start)
    }

    // H(A+B) = H(A) * base^length(B) + H(B) in wrapping arithmetic.
    private func removing(_ left: UInt64, from total: UInt64, count: Int) -> UInt64 {
        var n = count
        var factor = Self.base
        var shifted = left
        while n > 0 {
            if n & 1 == 1 { shifted = shifted &* factor }
            n >>= 1
            factor = factor &* factor
        }
        return total &- shifted
    }

    func edges(_ text: NSString, at p: Int, sectionStart: Int? = nil) -> Edges {
        let remaining = text.length - p
        let left = prefix(text, through: p)
        // Include text at the bookmark so an insertion exactly there does
        // not turn the empty prefix into a match.
        let ahead = min(32, remaining)
        let right = Self.extend(left, text, p, ahead)
        var result = Edges(
            length: text.length, prefix: right,
            suffix: removing(left, from: whole, count: remaining))
        if let start = sectionStart, start >= 0, start <= p {
            let hash = removing(prefix(text, through: start), from: right, count: p + ahead - start)
            result.section = Section(offset: p - start, hash: hash)
        }
        return result
    }

    // Verify the entire surviving section up to the bookmark, including
    // its lookahead. A repeated line alone is not enough evidence.
    func matchSection(_ saved: Edges, at p: Int, start: Int, in text: NSString) -> Int? {
        guard let section = saved.section, p >= 0, p <= saved.length,
            section.offset >= 0, section.offset <= p, start >= 0, start <= text.length,
            section.offset <= text.length - start else { return nil }
        let candidate = start + section.offset
        let ahead = min(32, saved.length - p)
        guard ahead <= text.length - candidate, section.offset + ahead > 0 else { return nil }
        let hash = removing(prefix(text, through: start), from: prefix(text, through: candidate + ahead),
                            count: section.offset + ahead)
        return hash == section.hash ? candidate : nil
    }

    func match(_ saved: Edges, at p: Int, in text: NSString) -> Int? {
        guard p >= 0, p <= saved.length else { return nil }
        let remaining = saved.length - p
        let ahead = min(32, remaining)
        if p <= text.length, ahead <= text.length - p, p + ahead > 0,
            prefix(text, through: p + ahead) == saved.prefix
        {
            return p
        }
        if remaining > 0, remaining <= text.length {
            let shifted = text.length - remaining
            if removing(prefix(text, through: shifted), from: whole, count: remaining) == saved.suffix {
                return shifted
            }
        }
        return nil
    }
}
