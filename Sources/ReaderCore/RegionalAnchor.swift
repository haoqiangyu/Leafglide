import Foundation

/// When both ends of a revision change, a short piece of unchanged source
/// can locate even blocks whose *rendered* text is identical. No source
/// strings are added to session archives. Hashes only guide positioning.
struct RegionalAnchor: Codable, Equatable {
    private static let radius = 65_536
    private static let width = 1024
    private static let base: UInt64 = 0x9E37_79B1_85EB_CA87
    private static let power = (0..<width).reduce(UInt64(1)) { value, _ in value &* base }
    let position: Int
    private let leading: Int
    private let hash: UInt64
    private var byteCount: Int? = nil

    private static func digest<T: FixedWidthInteger>(_ units: UnsafeBufferPointer<T>, _ start: Int) -> UInt64 {
        var value: UInt64 = 0
        for i in start..<(start + width) { value = value &* base &+ UInt64(units[i]) }
        return value
    }

    private init?<T: FixedWidthInteger>(_ units: UnsafeBufferPointer<T>, at p: Int) {
        guard p >= 0, p <= units.count, units.count >= Self.width else { return nil }
        let start = min(max(0, p - Self.width / 2), units.count - Self.width)
        position = p
        leading = p - start
        hash = Self.digest(units, start)
        byteCount = units.count
    }

    static func block(_ source: Source, at byte: Int) -> Self? {
        source.text.utf8.withContiguousStorageIfAvailable { Self($0, at: byte) } ?? nil
    }

    /// For a changed block we can still match local UTF-16 directly. This
    /// also preserves source positions with no equivalent displayed glyph.
    static func local(_ text: NSString, at p: Int) -> Self? {
        guard text.length >= width, (0...text.length).contains(p) else { return nil }
        let start = min(max(0, p - width / 2), text.length - width)
        return withUnsafeTemporaryAllocation(of: unichar.self, capacity: width) { units in
            text.getCharacters(units.baseAddress!, range: NSRange(location: start, length: width))
            return Self(position: p, leading: p - start, hash: digest(UnsafeBufferPointer(units), 0))
        }
    }

    private init(position: Int, leading: Int, hash: UInt64) {
        self.position = position
        self.leading = leading
        self.hash = hash
    }

    // A large insertion above and a small edit below move a bookmark
    // outside the first window. Also look the same distance from the end.
    // Never count an overlapping start twice, or accept a second match.
    private func locate(
        _ length: Int, original: Int?, search: (ClosedRange<Int>, inout Int?) -> Bool
    ) -> Int? {
        guard (0...Self.width).contains(leading), position >= leading, position <= 32 << 20,
            length >= Self.width else { return nil }
        let center = position - leading
        let first = max(0, center - Self.radius)
        let last = min(length - Self.width, center + Self.radius)
        var result: Int?
        if first <= last && !search(first...last, &result) { return nil }
        guard let original, original >= center + Self.width, original <= 32 << 20,
            abs(length - original) > Self.radius else { return result }
        let shifted = length - (original - center)
        var lower = max(0, shifted - Self.radius)
        var upper = min(length - Self.width, shifted + Self.radius)
        if shifted > center { lower = max(lower, last + 1) }
        else { upper = min(upper, first - 1) }
        if lower <= upper && !search(lower...upper, &result) { return nil }
        return result
    }

    /// Multiple matches are inconclusive. Let the normal neighborhood and
    /// heading rules decide instead of jumping to the first duplicate.
    private func find<T: FixedWidthInteger>(
        _ units: UnsafeBufferPointer<T>, starts: ClosedRange<Int>, base: Int, result: inout Int?
    ) -> Bool {
        let first = starts.lowerBound
        var value = Self.digest(units, first)
        if value == hash {
            if result != nil { return false }
            result = base + first + leading
        }
        let factor = Self.power
        for i in first..<starts.upperBound {
            value = value &* Self.base &+ UInt64(units[i + Self.width]) &- UInt64(units[i]) &* factor
            if value == hash {
                if result != nil { return false }
                result = base + i + 1 + leading
            }
        }
        return true
    }

    func blockByte(in source: Source) -> Int? {
        source.text.utf8.withContiguousStorageIfAvailable { bytes in
            locate(bytes.count, original: byteCount) { starts, result in
                find(bytes, starts: starts, base: 0, result: &result)
            }
        } ?? nil
    }

    func matches(_ text: NSString, at p: Int) -> Bool {
        guard (0...Self.width).contains(leading), p >= leading,
            p - leading <= text.length - Self.width else { return false }
        return withUnsafeTemporaryAllocation(of: unichar.self, capacity: Self.width) { units in
            text.getCharacters(units.baseAddress!, range: NSRange(location: p - leading, length: Self.width))
            return Self.digest(UnsafeBufferPointer(units), 0) == hash
        }
    }

    func localPosition(in text: NSString, original: Int? = nil) -> Int? {
        locate(text.length, original: original) { starts, result in
            let distance = starts.upperBound - starts.lowerBound
            let range = NSRange(location: starts.lowerBound, length: distance + Self.width)
            let buffer = UnsafeMutableBufferPointer<unichar>.allocate(capacity: range.length)
            defer { buffer.deallocate() }
            text.getCharacters(buffer.baseAddress!, range: range)
            return find(UnsafeBufferPointer(buffer), starts: 0...distance, base: starts.lowerBound, result: &result)
        }
    }
}
