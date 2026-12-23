import Foundation

/// Non-overlapping UTF-16 search ranges. Pages of 256 regular hits use a
/// stride. For irregular hits, store only the extra distance beyond the
/// minimum possible start, and lengths only when they actually vary.
public struct SearchHits: RandomAccessCollection, ExpressibleByArrayLiteral {
    struct Match {
        let start: UInt32
        let length: UInt32
        init(_ range: NSRange) {
            start = UInt32(range.location)
            length = UInt32(range.length)
        }
    }

    private struct Page {
        var first: Match
        var stride: UInt32 = 0
        var offset: UInt32 = .max
        var gapBits: UInt8 = 0
        var lengthBits: UInt8 = 0
        var perWord: UInt8 = 0

        func linear(_ slot: Int) -> NSRange {
            NSRange(location: Int(first.start) + slot * Int(stride), length: Int(first.length))
        }
    }

    private var pages = [Page]()
    // Avoid reallocating and copying the entire index for dense irregular
    // searches. A packed page lives entirely in one chunk. Its offset uses
    // the high bits for the chunk number and the low 14 for the word.
    private static let chunkSize = 1 << 14
    private var chunks = [[UInt64]]()
    private var words = [UInt64]()
    public let startIndex = 0
    public private(set) var endIndex = 0

    public init(arrayLiteral elements: NSRange...) {
        var pending = [Match]()
        for item in elements { append(item, scratch: &pending) }
        seal(&pending)
    }

    public subscript(position: Int) -> NSRange {
        precondition(indices.contains(position))
        let page = pages[position >> 8]
        let slot = position & 255
        if page.offset == .max { return page.linear(slot) }
        let count = Int(page.perWord)
        let bits = Int(page.gapBits) + Int(page.lengthBits)
        let address = Int(page.offset) + slot / count
        let chunk = address / Self.chunkSize
        let index = address % Self.chunkSize
        let raw = chunk == chunks.count ? words[index] : chunks[chunk][index]
        let word = raw >> ((slot % count) * bits)
        let gap = word & ((1 << page.gapBits) - 1)
        let length =
            page.lengthBits == 0
            ? Int(page.first.length)
            : Int((word >> page.gapBits) & ((1 << page.lengthBits) - 1))
        return NSRange(location: Int(page.first.start) + slot * Int(page.stride) + Int(gap), length: length)
    }

    public var storageBytes: Int {
        let capacity = chunks.reduce(words.capacity) { $0 + $1.capacity }
        return pages.capacity * MemoryLayout<Page>.stride + chunks.capacity * MemoryLayout<[UInt64]>.stride
            + capacity * MemoryLayout<UInt64>.stride
    }

    /// Fast path for runs of a repeated scalar, e.g. padding in a log.
    fileprivate mutating func appendFullPage(startingAt first: NSRange) {
        precondition(endIndex & 255 == 0 && first.length == 1)
        pages.append(Page(first: Match(first), stride: 1))
        endIndex += 256
    }

    mutating func append(_ range: NSRange, scratch: inout [Match]) {
        let slot = endIndex & 255
        let index = endIndex >> 8
        if slot == 0 {
            pages.append(Page(first: Match(range)))
        } else if !scratch.isEmpty {
            scratch.append(Match(range))
        } else {
            if slot == 1 {
                pages[index].stride = UInt32(clamping: range.location - Int(pages[index].first.start))
            }
            if pages[index].linear(slot) != range {
                scratch.reserveCapacity(256)
                for n in 0..<slot { scratch.append(Match(pages[index].linear(n))) }
                scratch.append(Match(range))
            }
        }
        endIndex += 1
        if slot == 255 { seal(&scratch) }
    }

    mutating func seal(_ scratch: inout [Match]) {
        guard !scratch.isEmpty else { return }
        let index = pages.count - 1
        var page = pages[index]
        var longest = page.first.length
        var step = page.first.length
        var previous = page.first.start
        var ordered = true
        var varying = false
        for hit in scratch.dropFirst() {
            if previous > hit.start {
                ordered = false
                step = 0
            } else {
                step = Swift.min(step, hit.start - previous)
            }
            if hit.length != page.first.length { varying = true }
            longest = Swift.max(longest, hit.length)
            previous = hit.start
        }
        // Array literals can also contain unordered ranges. In that case
        // store absolute locations instead of assuming that gaps increase.
        if !ordered { page.first = Match(NSRange(location: 0, length: Int(page.first.length))) }
        page.stride = step
        let base = page.first.start
        let maxGap =
            ordered
            ? scratch.last!.start - base - UInt32(scratch.count - 1) * step
            : scratch.map(\.start).max()!
        page.gapBits = UInt8(32 - maxGap.leadingZeroBitCount)
        page.lengthBits = varying ? UInt8(32 - longest.leadingZeroBitCount) : 0
        let bits = Swift.max(1, Int(page.gapBits) + Int(page.lengthBits))
        let count = 64 / bits
        page.perWord = UInt8(count)
        let required = (scratch.count + count - 1) / count
        if words.count + required > Self.chunkSize {
            chunks.append(words)
            words = []
            words.reserveCapacity(Self.chunkSize)
        }
        page.offset = UInt32(chunks.count * Self.chunkSize + words.count)
        var word: UInt64 = 0
        var slot = 0
        for (i, hit) in scratch.enumerated() {
            let gap = hit.start - base - UInt32(i) * step
            let value = UInt64(gap) | (varying ? UInt64(hit.length) << page.gapBits : 0)
            word |= value << (slot * bits)
            slot += 1
            if slot == count {
                words.append(word)
                slot = 0
                word = 0
            }
        }
        if slot != 0 { words.append(word) }
        pages[index] = page
        scratch.removeAll(keepingCapacity: true)
    }
}

public enum Search {
    public static func matches(
        in text: NSString, query: String, exactCase: Bool = false,
        first: ((NSRange) -> Void)? = nil, cancelled: () -> Bool = { false }
    ) -> SearchHits {
        guard !query.isEmpty, !cancelled() else { return [] }
        var results: SearchHits = []
        var scratch = [SearchHits.Match]()
        guard
            collect(
                in: text, within: 0..<text.length, plan: Plan(query, exactCase: exactCase),
                first: first, cancelled: cancelled, results: &results, scratch: &scratch)
        else { return [] }
        results.seal(&scratch)
        return cancelled() ? [] : results
    }

    /// One invocation may scan thousands of disjoint ranges (images without
    /// alt text are hard boundaries). Keep query work local to this invocation.
    final class Plan {
        let query: String
        let options: NSString.CompareOptions
        let canSkipToSeparator: Bool
        let length: Int
        var wide: WidePattern?
        lazy var plain = query.utf16.allSatisfy(Search.plainPattern)
        private var table: (pattern: [UInt16], prefix: [UInt16])?

        init(_ query: String, exactCase: Bool) {
            self.query = query
            length = query.utf16.count
            var flags: NSString.CompareOptions = exactCase ? [] : [.caseInsensitive]
            if query.unicodeScalars.allSatisfy({ $0.properties.isEmojiPresentation }) { flags.insert(.literal) }
            options = flags
            canSkipToSeparator = !query.utf8.contains { $0 == 32 || $0 == 10 || $0 == 9 || $0 == 13 }
        }

        func kmp(cancelled: () -> Bool) -> (pattern: [UInt16], prefix: [UInt16])? {
            if let table { return table }
            let exact = !options.contains(.caseInsensitive)
            let pattern = query.utf16.map { Search.fold($0, exact) }
            // Failure links are proper prefix lengths, strictly less than m.
            var prefix = [UInt16](repeating: 0, count: pattern.count)
            for i in 1..<pattern.count {
                if i & 8191 == 0 && cancelled() { return nil }
                var j = Int(prefix[i - 1])
                while j > 0 && pattern[i] != pattern[j] { j = Int(prefix[j - 1]) }
                if pattern[i] == pattern[j] { j += 1 }
                prefix[i] = UInt16(j)
            }
            table = (pattern, prefix)
            return table
        }
    }

    // Prove a positive match without recollating a multi-megabyte selection.
    // Only identical units and known one-to-one case pairs qualify. A failed
    // proof still allows canonical matches and expansions such as ss → ß.
    static func aligned(
        _ text: NSString, start: Int, query: String, exact: Bool, cancelled: () -> Bool
    ) throws -> Bool {
        let key = query as NSString
        let length = key.length
        guard start >= 0, length <= text.length - start else { return false }
        // Keep medium suffix checks on a 1 KiB scratch buffer. Longer
        // pastes amortize the setup of larger NSString range reads.
        let page = length >= 131072 ? 2048 : 256
        return try withUnsafeTemporaryAllocation(of: UInt16.self, capacity: page * 2) { buffer in
            let a = buffer.baseAddress!
            let b = a + page
            for offset in stride(from: 0, to: length, by: page) {
                if cancelled() { throw CancellationError() }
                let size = min(length - offset, page)
                text.getCharacters(a, range: NSRange(location: start + offset, length: size))
                key.getCharacters(b, range: NSRange(location: offset, length: size))
                if memcmp(a, b, size * MemoryLayout<UInt16>.size) == 0 { continue }
                if exact { return false }
                for i in 0..<size where a[i] != b[i] {
                    guard a[i] ^ b[i] == 0x20 else { return false }
                    switch a[i] | 0x20 {
                    case 0x61...0x7a, 0xe0...0xf6, 0xf8...0xfe: continue
                    default: return false
                    }
                }
            }
            return true
        }
    }

    // Append directly into the same packed result pages on both sides of a
    // non-searchable object. Do not copy a long run to rebase its coordinates.
    static func collect(
        in text: NSString, within bounds: Range<Int>, plan: Plan,
        first: ((NSRange) -> Void)?, cancelled: () -> Bool,
        results: inout SearchHits, scratch: inout [SearchHits.Match]
    ) -> Bool {
        var p = bounds.lowerBound
        let query = plan.query
        let options = plan.options
        let exactCase = !options.contains(.caseInsensitive)
        let length = bounds.upperBound
        let firstSpan = max(2048, min(query.utf8.count, length) + 128)
        let canSkipToSeparator = plan.canSkipToSeparator
        func record(_ range: NSRange) {
            if results.isEmpty { first?(range) }
            results.append(range, scratch: &scratch)
        }
        // A long paste often covers an entire interval verbatim. Let the
        // native matcher confirm such hits (including ß → ss) before building
        // tables or normalizing either side. Partial hits use the normal path.
        if plan.length >= 256 && plan.length > bounds.count * 8 { return !cancelled() }
        if plan.length == bounds.count && plan.length > 16384 {
            do {
                if try aligned(text, start: p, query: query, exact: exactCase, cancelled: cancelled) {
                    record(NSRange(bounds))
                    return true
                }
            } catch { return false }
        }
        if (128...4096).contains(bounds.count), plan.length >= bounds.count, plan.length <= bounds.count * 4,
            text.range(of: query, options: options.union(.anchored), range: NSRange(bounds)) == NSRange(bounds)
        {
            record(NSRange(bounds))
            return true
        }
        // Scan only ranges whose code units compare one-to-one. Non-ASCII
        // case expansions, composed sequences and matches crossing into a
        // different run use Foundation on the original UTF-16 string.
        let units = query.utf16
        if bounds.count > 4096 || (bounds.count >= 128 && plan.length >= 32),
            units.first != 10, units.last != 13, plan.plain
        {
            if plan.length > bounds.count {
                // A longer query can still match a shorter interval (ss vs ß).
                // Only skip when *both* sides are known to compare one-to-one.
                // Never allocate a pattern-sized buffer just to test a short gap.
                var cursor = Cursor(text: text)
                for i in bounds {
                    if i & 4095 == 0 && cancelled() { return false }
                    if !plainPattern(cursor.read(i)) { return scan(until: length, through: length) }
                }
                return true
            }
            if plan.length > 65536 {
                // A different script elsewhere in the document need not
                // disqualify a long plain run. Only cut at separators absent
                // from the query. Keep ambiguous regions on native collation.
                let needle = query as NSString
                let lineBreak = !units.contains(10)
                let tab = !units.contains(9)
                let space = !units.contains(32)
                var plain = p
                var seam = p
                var mixed = false
                func flushPlain(_ end: Int) -> Bool {
                    guard end - plain >= needle.length else { return true }
                    if p < plain && !scan(until: plain, through: plain) { return false }
                    guard largeMatches(
                        text, within: plain..<end, pattern: needle, exact: exactCase,
                        cancelled: cancelled, record: record)
                    else { return false }
                    p = end
                    return true
                }
                var block = [UInt16](repeating: 0, count: 8192)
                for base in stride(from: p, to: length, by: block.count) {
                    if cancelled() { return false }
                    let n = min(block.count, length - base)
                    text.getCharacters(&block, range: NSRange(location: base, length: n))
                    for i in 0..<n {
                        let c = block[i]
                        if (c == 10 && lineBreak) || (c == 9 && tab) || (c == 32 && space) {
                            seam = base + i + 1
                            if mixed {
                                plain = seam
                                mixed = false
                            }
                        } else if !mixed && !simple(c) {
                            if !flushPlain(seam) { return false }
                            mixed = true
                        }
                    }
                }
                if !mixed && !flushPlain(length) { return false }
                return p >= length || scan(until: length, through: length)
            }
            guard let (pattern, prefix) = plan.kmp(cancelled: cancelled) else { return false }
            let m = pattern.count
            let digit = m == 1 && (48...57).contains(pattern[0])
            // Each full window must advance by at least the lookahead.
            let page = max(8192, m + 16)
            var buffer = [UInt16](repeating: 0, count: min(bounds.count, page + m))
            for base in stride(from: bounds.lowerBound, to: length, by: page) {
                if cancelled() { return false }
                let count = min(buffer.count, length - base)
                text.getCharacters(&buffer, range: NSRange(location: base, length: count))
                // Log IDs, times and counters often sit between very short
                // runs of mixed scripts. An ASCII digit has no case variants.
                // Only take this path if every occurrence in the window is
                // isolated from combining marks, keycaps and joiners.
                let width = min(page, count)
                // Foundation has different short-tail handling for
                // compatibility digits. Let the last window use the
                // regular scanner, including its Unicode lookahead.
                if digit, p == base, length - base > page + 64 {
                    let needle = pattern[0]
                    var isolated = true
                    for k in 0..<width where buffer[k] == needle {
                        if (k == 0 ? base != 0 && !simple(text.character(at: base - 1)) : !simple(buffer[k - 1]))
                            || (k + 1 < count && !simple(buffer[k + 1]))
                        {
                            isolated = false
                            break
                        }
                    }
                    if isolated {
                        for k in 0..<width where buffer[k] == needle {
                            record(NSRange(location: base + k, length: 1))
                        }
                        p = base + width
                        continue
                    }
                }
                var i = 0
                while i < count {
                    while i < count && !simple(buffer[i]) { i += 1 }
                    let start = i
                    while i < count && simple(buffer[i]) { i += 1 }
                    guard i - start >= m + 16 else { continue }

                    // Keep one plain unit on either side of a seam. Foundation
                    // looks ahead for a full match but only accepts starts before lo.
                    let lo = base + start + (p < base + start ? 1 : 0)
                    if p < lo && !scan(until: lo, through: lo + m) { return false }
                    let end = i - (base + i == length ? 0 : 1)
                    guard p < base + end else { continue }
                    if m == 1 {
                        let needle = pattern[0]
                        let other = !exactCase && (97...122).contains(needle) ? needle - 32 : needle
                        var start = p - base
                        if results.count & 255 == 0 {
                            while start + 256 <= end,
                                buffer[start..<(start + 256)].allSatisfy({ $0 == needle || $0 == other })
                            {
                                let range = NSRange(location: base + start, length: 1)
                                if results.isEmpty { first?(range) }
                                results.appendFullPage(startingAt: range)
                                start += 256
                            }
                        }
                        for k in start..<end where buffer[k] == needle || buffer[k] == other {
                            record(NSRange(location: base + k, length: 1))
                        }
                        p = base + end
                    } else {
                        // KMP avoids quadratic comparisons on long repeated
                        // prefixes. A completed hit consumes its whole range.
                        var j = 0
                        for k in (p - base)..<end {
                            let c = fold(buffer[k], exactCase)
                            while j > 0 && c != pattern[j] { j = Int(prefix[j - 1]) }
                            if c == pattern[j] { j += 1 }
                            if j == m {
                                record(NSRange(location: base + k + 1 - m, length: m))
                                j = 0
                            }
                        }
                        // A partial prefix may finish in the next window.
                        p = base + end == length ? length : base + end - j
                    }
                }
            }
        }
        return p >= length || scan(until: length, through: length)

        func scan(until limit: Int, through end: Int) -> Bool {
            // A plain query can also reach this path, e.g. repeated "ss"
            // matching a document made of sharp S. Do not consume lookahead
            // reserved by a following plain-text window.
            if limit == length, length - p > 4096 || (length - p >= 256 && plan.length >= 64),
                query.utf8.count >= 8, plan.length >= 8,
                plan.length <= (length - p) * 8,
                plan.length >= 64 || (!options.contains(.literal) && !plan.plain),
                let result = canonicalMatches(
                    text, within: p..<length, query: query, options: options, wide: &plan.wide,
                    cancelled: cancelled, record: record)
            {
                return result
            }
            nextWindow: while p < limit {
                if results.count % 256 == 0 && cancelled() { return false }
                // On macOS, the short-range path (≤64 UTF-16 units) can
                // treat keycaps, prepend marks and ZWJ differently from the
                // full-string search. Only consume matches before the seam.
                let span = min(length - p, max(65, end - p))
                // Unicode collation can copy its whole search range when
                // the backing string is mapped UTF-16. Starting with the
                // remaining document for every hit then costs quadratic
                // time. Grow from the same cursor on misses and edge hits,
                // so neither a combining sequence nor a match gets split.
                var width = min(firstSpan, span)
                var r: NSRange
                while true {
                    r = text.range(of: query, options: options, range: NSRange(location: p, length: width))
                    if width == span || (r.location != NSNotFound && NSMaxRange(r) <= p + width - 64) { break }
                    if cancelled() { return false }
                    if canSkipToSeparator, r.location == NSNotFound {
                        // A word cannot cross a literal white-space separator.
                        // Continue past a verified break instead of repeatedly
                        // collating the entire prefix as the search grows.
                        let stop = min(limit, p + width - 65)
                        let lower = max(p + width / 2, stop - 128)
                        if lower < stop {
                            for i in stride(from: stop - 1, through: lower, by: -1) {
                                switch text.character(at: i) {
                                case 9, 10, 13, 32:
                                    p = i + 1
                                    continue nextWindow
                                default: break
                                }
                            }
                        }
                    }
                    width = min(span, width * 2)
                }
                if r.location == NSNotFound || r.location >= limit || r.length == 0 {
                    p = limit
                    break
                }
                var cluster = text.rangeOfComposedCharacterSequences(for: r)
                if cluster.location < bounds.lowerBound || NSMaxRange(cluster) > bounds.upperBound {
                    cluster = NSIntersectionRange(cluster, NSRange(bounds))
                }
                record(cluster)
                p = NSMaxRange(cluster)
            }
            return true
        }
    }

    @inline(__always) static func fold(_ unit: UInt16, _ exact: Bool) -> UInt16 {
        !exact && (65...90).contains(unit) ? unit + 32 : unit
    }

    // Fullwidth punctuation is common in copied Chinese paragraphs. Leave
    // fullwidth letters to Foundation because they have their own case pairs.
    @inline(__always) static func plainPattern(_ unit: UInt16) -> Bool {
        switch unit {
        case 9, 10, 13, 32...126, 0x3400...0x4dbf, 0x4e00...0x9fff, 0x3000...0x301f,
            0x2010...0x2027, 0xff01...0xff20, 0xff3b...0xff40, 0xff5b...0xff60:
            return true
        default: return false
        }
    }

    @inline(__always) private static func simple(_ unit: UInt16) -> Bool {
        switch unit {
        case 0..<128, 0x4e00...0x9fff, 0x3400...0x4dbf, 0xff01...0xff60, 0x3000...0x3029,
            0x2300...0x23ff, 0x2600...0x26ff, 0x2010...0x2027:
            return true
        default: return false
        }
    }

    // Read UTF-16 in fixed pages. Separate left and right pattern cursors
    // so comparing a long suffix with a distant prefix never thrashes.
    struct Cursor {
        let text: NSString
        var start: Int
        var units: [UInt16]

        init(text: NSString, capacity: Int = 8192) {
            self.text = text
            start = -capacity
            units = [UInt16](repeating: 0, count: capacity)
        }

        @inline(__always) mutating func read(_ i: Int) -> UInt16 {
            if i < start || i >= start + units.count {
                let capacity = units.count
                start = i / capacity * capacity
                text.getCharacters(&units, range: NSRange(location: start, length: min(capacity, text.length - start)))
            }
            return units[i - start]
        }
    }

    // Two-way substring search for pastes too large for the UInt16 failure
    // table. No document-sized array or per-character prefix table. The two
    // opposite lexical orders find a critical cut and the right half's period.
    static func largeMatches(
        _ text: NSString, within bounds: Range<Int>, pattern: NSString, exact: Bool,
        cancelled: () -> Bool, record: (NSRange) -> Void
    ) -> Bool {
        let m = pattern.length
        guard m > 0, bounds.count >= m else { return true }
        var leftPage = Cursor(text: pattern)
        var rightPage = Cursor(text: pattern)
        var input = Cursor(text: text)
        @inline(__always) func unit(_ i: Int) -> UInt16 { fold(leftPage.read(i), exact) }
        @inline(__always) func rightUnit(_ i: Int) -> UInt16 { fold(rightPage.read(i), exact) }
        func suffix(_ reverse: Bool) -> (cut: Int, period: Int)? {
            var left = -1
            var right = 0
            var offset = 1
            var period = 1
            var work = 0
            while right + offset < m {
                work += 1
                if work & 8191 == 0 && cancelled() { return nil }
                let a = unit(left + offset)
                let b = rightUnit(right + offset)
                if a == b {
                    if offset == period {
                        right += period
                        offset = 1
                    } else {
                        offset += 1
                    }
                } else if (a > b) != reverse {
                    right += offset
                    offset = 1
                    period = right - left
                } else {
                    left = right
                    right += 1
                    offset = 1
                    period = 1
                }
            }
            return (left + 1, period)
        }
        guard let a = suffix(false), let b = suffix(true) else { return false }
        let (cut, period) = a.cut > b.cut ? a : b
        var periodic = period + cut <= m
        if periodic {
            for i in 0..<cut {
                if i & 8191 == 0 && cancelled() { return false }
                if unit(i) != rightUnit(period + i) {
                    periodic = false
                    break
                }
            }
        }
        let shift = periodic ? period : max(cut, m - cut + 1)
        let overlap = periodic ? m - period : 0
        var known = 0
        var start = bounds.lowerBound
        var work = 0
        while start <= bounds.upperBound - m {
            var i = max(cut, known)
            while i < m {
                work += 1
                if work & 8191 == 0 && cancelled() { return false }
                if unit(i) != fold(input.read(start + i), exact) { break }
                i += 1
            }
            if i < m {
                start += i - cut + 1
                known = 0
                continue
            }
            i = cut
            while i > known {
                work += 1
                if work & 8191 == 0 && cancelled() { return false }
                if unit(i - 1) != fold(input.read(start + i - 1), exact) { break }
                i -= 1
            }
            if i <= known {
                record(NSRange(location: start, length: m))
                if cancelled() { return false }
                start += m
                known = 0
            } else {
                start += shift
                known = overlap
            }
        }
        return true
    }

    static func headingContains(_ title: String, query: String, cancelled: () -> Bool) throws -> Bool {
        var wide: WidePattern?
        return try headingMatch(
            title, query: query, simple: query.utf16.allSatisfy(plainPattern), wide: &wide, cancelled: cancelled) != nil
    }

    // Return the original character range for display. Do not search a long
    // heading a second time on the UI thread to reconstruct the match.
    static func headingMatch(
        _ title: String, query: String, simple: Bool, wide: inout WidePattern?, exact: Bool = false, cancelled: () -> Bool
    ) throws -> Range<String.Index>? {
        let options: NSString.CompareOptions = exact ? .widthInsensitive : [.caseInsensitive, .widthInsensitive]
        guard title.utf8.count >= 65536 || (title.utf8.count >= 256 && query.utf8.count >= 16) else {
            return title.range(of: query, options: options)
        }
        let text = title as NSString
        let range = 0..<text.length
        var found: NSRange?
        func originalRange() -> Range<String.Index>? {
            guard let found else { return nil }
            let start = String.Index(utf16Offset: found.location, in: title)
            let end = String.Index(utf16Offset: NSMaxRange(found), in: title)
            return start..<end
        }
        if text.length > 16384, query.utf16.count == text.length,
            try aligned(text, start: 0, query: query, exact: exact, cancelled: cancelled)
        { return title.startIndex..<title.endIndex }
        if simple, query.utf16.count > 65536, title.utf16.allSatisfy(plainPattern) {
            // Normalize fullwidth punctuation before using the bounded
            // two-way search. Here case and width compare one unit at a time.
            let half = title.folding(options: .widthInsensitive, locale: nil) as NSString
            let key = query.folding(options: .widthInsensitive, locale: nil) as NSString
            let completed = largeMatches(
                half, within: 0..<half.length, pattern: key, exact: exact,
                cancelled: { found != nil || cancelled() }, record: { if found == nil { found = $0 } })
            if !completed && found == nil { throw CancellationError() }
            return originalRange()
        }
        if let completed = canonicalMatches(
            text, within: range, query: query, options: options, heading: title, wide: &wide,
            cancelled: cancelled, record: { found = $0 })
        {
            if !completed && found == nil { throw CancellationError() }
            return originalRange()
        }
        if cancelled() { throw CancellationError() }
        return title.range(of: query, options: options)
    }

    // Search a stream of canonical scalars, retaining only enough source
    // positions for one possible match. Always confirm in the original
    // NSString: a match inside a case expansion isn't necessarily valid.
    private static func canonicalMatches(
        _ text: NSString, within bounds: Range<Int>, query: String,
        options: NSString.CompareOptions, heading: String? = nil, wide: inout WidePattern?,
        cancelled: () -> Bool, record: (NSRange) -> Void
    ) -> Bool? {
        var accepted = bounds.lowerBound
        let anchored = options.union(.anchored)
        func confirm(_ start: Int, _ position: Int) -> Int? {
            if let heading {
                // Swift and NSString differ for width-insensitive matches of
                // halfwidth kana with a voiced mark. Verify with the original
                // heading API, starting at the candidate's UTF-16 position.
                let index = String.Index(utf16Offset: start, in: heading)
                // Slicing a title at the laptop inside 👩🏽‍💻 would give the
                // anchored comparison a new, artificial character boundary.
                guard index.samePosition(in: heading) != nil else { return nil }
                if let range = heading.range(of: query, options: anchored, range: index..<heading.endIndex) {
                    record(NSRange(range, in: heading))
                    return bounds.upperBound
                }
                return nil
            }
            let end = min(bounds.upperBound, position + 1024)
            let hit = text.range(of: query, options: anchored, range: NSRange(location: start, length: end - start))
            guard hit.location == start, hit.length > 0 else { return nil }
            let r = NSIntersectionRange(text.rangeOfComposedCharacterSequences(for: hit), NSRange(bounds))
            guard r.location >= accepted else { return nil }
            record(r)
            return NSMaxRange(r)
        }
        // A single unit can decompose into four scalars. Switch before
        // the 16-bit failure table or the origin buffer grows too large.
        // A long directory query is reused across many independent
        // titles. Normalize it once instead of building a KMP table
        // and offset array for every candidate heading.
        if query.utf16.count > 16384 || (heading != nil && query.utf8.count >= 256) {
            do {
                if wide == nil { wide = try WidePattern(query, options: options, cancelled: cancelled) }
                guard let wide, wide.supported else { return nil }
                let length = query.utf16.count
                return try wide.scan(text, within: bounds, options: options, cancelled: cancelled) { start, last in
                    // A pasted suffix often occupies the entire remainder of
                    // the document. Preserve the cluster at its original start.
                    if heading == nil, start > bounds.lowerBound, bounds.upperBound - start == length,
                        text.rangeOfComposedCharacterSequence(at: start).location == start,
                        try aligned(text, start: start, query: query, exact: !options.contains(.caseInsensitive),
                                    cancelled: cancelled)
                    {
                        let hit = NSRange(start..<bounds.upperBound)
                        let range = NSIntersectionRange(text.rangeOfComposedCharacterSequences(for: hit), NSRange(bounds))
                        if range.location >= accepted {
                            record(range)
                            accepted = bounds.upperBound
                            return accepted
                        }
                    }
                    if let end = confirm(start, last) {
                        accepted = end
                        return end
                    }
                    return nil
                }
            } catch { return false }
        }
        let ignoreCase = options.contains(.caseInsensitive)
        let folding = options.intersection([.caseInsensitive, .widthInsensitive])
        func normalize(_ string: String) -> String {
            let folded = folding.isEmpty ? string : string.folding(options: folding, locale: nil)
            return folded.decomposedStringWithCanonicalMapping
        }
        let key = normalize(query)
        guard let first = key.unicodeScalars.first, first.properties.canonicalCombiningClass.rawValue == 0,
            key.unicodeScalars.count <= 65536 else { return nil }
        // Combining Greek ypogegrammeni becomes a spacing iota during
        // folding. With adjacent marks, folding and canonical reordering
        // need not commute. Let Foundation resolve that query directly.
        if ignoreCase, key.unicodeScalars.contains("\u{03b9}"),
            key.unicodeScalars.contains(where: { $0.properties.canonicalCombiningClass.rawValue != 0 })
        { return nil }
        var marks = 0
        var maxMarks = 0
        let pattern = key.unicodeScalars.map { unit -> UInt32 in
            if unit.properties.canonicalCombiningClass.rawValue != 0 {
                marks += 1
                maxMarks = max(maxMarks, marks)
            } else {
                marks = 0
            }
            return unit.value
        }
        let m = pattern.count
        var failure = [UInt16](repeating: 0, count: m)
        for i in 1..<m {
            if i & 8191 == 0 && cancelled() { return false }
            var j = Int(failure[i - 1])
            while j > 0 && pattern[i] != pattern[j] { j = Int(failure[j - 1]) }
            if pattern[i] == pattern[j] { j += 1 }
            failure[i] = UInt16(j)
        }
        var origins = [Int](repeating: 0, count: m)
        var slot = 0
        var matched = 0
        func feed(_ unit: CanonicalUnit) {
            if unit.position < accepted { return }
            let value = unit.value
            origins[slot] = unit.canStart ? unit.position : -1
            slot += 1
            if slot == m { slot = 0 }
            while matched > 0 && value != pattern[matched] { matched = Int(failure[matched - 1]) }
            if value == pattern[matched] { matched += 1 }
            guard matched == m else { return }
            matched = Int(failure[m - 1])
            let start = origins[slot]
            if start >= 0, unit.canEnd, let end = confirm(start, unit.position) {
                accepted = end
                matched = 0
            }
        }

        // The short pattern has already initialized Foundation normalization.
        // Avoid also loading the decomposition set for the single scan.
        var stream = CanonicalStream(
            text, bounds, options: options, maxMarks: maxMarks, allowScalarShortcut: false)
        do {
            while let unit = try stream.next(cancelled) {
                feed(unit)
                if accepted == bounds.upperBound { return true }
            }
        } catch { return false }
        return !cancelled()
    }
}
