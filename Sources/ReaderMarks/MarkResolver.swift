import Foundation
import ReaderCore

/// Work is scoped to a revision. Never use the reader's approximate
/// scroll-progress fallback as evidence that a quote belongs to a mark.
package enum MarkResolver {
    private struct BlockKey: Hashable {
        let heading: String?
        let fingerprint: UInt64
    }

    package static func resolve(_ points: [MarkPoint], in doc: Snapshot, displayingSource: Bool,
                                changes: RevisionChanges? = nil, cancelled: () -> Bool = { false }) -> [MarkResolution] {
        var results = [MarkResolution](repeating: .missing, count: points.count)
        guard !points.isEmpty else { return results }
        let raw = doc.source.text as NSString
        let body = doc.body
        var pending = [Int]()
        var requested = Set<UInt64>()
        var keys = Set<BlockKey>()
        func finish(_ i: Int, _ hit: NSRange) {
            let point = points[i]
            if let a = point.anchor, !a.matchesRevision(of: doc.source) {
                let bodyPos = point.source ? doc.position(sourceOffset: hit.location) : hit.location
                if a.lostRepeatedNeighbor(at: bodyPos, in: doc) { return }
            }
            if displayingSource == point.source { results[i] = .found(hit); return }

            // Both endpoints must round trip. Hidden link destinations and
            // synthetic text can have the same spelling as the visible text.
            func project(_ p: Int, fromSource: Bool) -> Int {
                fromSource ? doc.position(sourceOffset: p) : doc.sourcePosition(p)
            }
            let start = project(hit.location, fromSource: point.source)
            let end = project(NSMaxRange(hit) - 1, fromSource: point.source)
            if end == start + hit.length - 1,
               project(start, fromSource: displayingSource) == hit.location,
               project(end, fromSource: displayingSource) == NSMaxRange(hit) - 1,
               let r = point.exact(displayingSource ? raw : body, start) {
                results[i] = .found(r)
            } else { results[i] = .otherMode }
        }

        for (i, point) in points.enumerated() {
            if cancelled() { return [] }
            guard point.page == nil else { continue }
            let text = point.source ? raw : body
            let a = point.anchor
            let same = a?.matchesRevision(of: doc.source) == true
            if same, let hit = point.exact(text, point.offset),
               point.source || (!doc.blocks.isEmpty && doc.blocks[doc.block(at: hit.location)].fingerprint == a?.fingerprint) {
                finish(i, hit)
                continue
            }
            if !same, let changes, let row = point.row, a?.lostMarkRow(row, in: doc, changes: changes) == true { continue }
            if let row = point.row, let column = point.column,
               let mapped = same ? row : changes.flatMap({ a?.markRow(row, in: doc, changes: $0) }),
               doc.source.lineOffsets.indices.contains(mapped), column >= 0,
               column <= raw.length - doc.source.lineOffsets[mapped] {
                let position = doc.source.lineOffsets[mapped] + column
                let p = point.source ? position : doc.position(sourceOffset: position)
                if (point.source || doc.sourcePosition(p) == position), let hit = point.exact(text, p),
                   (a?.headings.isEmpty == true || point.belongs(at: p, in: doc)) {
                    finish(i, hit)
                    continue
                }
            }
            pending.append(i)
            if let a {
                for fingerprint in [a.fingerprint, a.before, a.after].compactMap({ $0 }) {
                    requested.insert(fingerprint)
                    keys.insert(BlockKey(heading: a.headings.first, fingerprint: fingerprint))
                }
            }
        }
        guard !pending.isEmpty else { return results }

        // One pass over the block list, retaining only requested fingerprints.
        // A repeated block in the same chapter is not a unique match.
        var matches = [BlockKey: Int]()
        var chapter: String?
        var heading = 0
        if !requested.isEmpty {
            for i in doc.blocks.indices {
                if i.isMultiple(of: 512), cancelled() { return [] }
                if heading < doc.headings.count, doc.headings[heading].block == i {
                    chapter = doc.headings[heading].id
                    heading += 1
                }
                let fingerprint = doc.blocks[i].fingerprint
                if requested.contains(fingerprint) {
                    let key = BlockKey(heading: chapter, fingerprint: fingerprint)
                    if keys.contains(key) { matches[key] = matches[key] == nil ? i : -1 }
                }
            }
        }
        var fallback = [[Int](), [Int]()]
        for i in pending {
            if cancelled() { return [] }
            let point = points[i]
            func unique(_ fingerprint: UInt64?) -> Int? {
                guard let fingerprint, let b = matches[BlockKey(heading: point.anchor?.headings.first, fingerprint: fingerprint)],
                      b >= 0 else { return nil }
                return b
            }
            var blockIndex = unique(point.anchor?.fingerprint)
            if let a = point.anchor, let left = unique(a.before), let right = unique(a.after) {
                // If both unique neighbors survived and now touch, a
                // distant duplicate must not take over the deleted mark.
                if right == left + 1 { continue }
                if right == left + 2, doc.blocks[left + 1].fingerprint == a.fingerprint {
                    blockIndex = left + 1
                }
            }
            if let a = point.anchor, let b = blockIndex {
                let block = doc.blocks[b]
                let p = point.source ? point.rawBlockOffset.map { doc.source.utf16(block.source.lowerBound) + $0 }
                    : block.range.location + a.offset
                if let p, let r = point.exact(point.source ? raw : body, p),
                   !point.source || doc.block(at: doc.position(sourceOffset: p)) == b {
                    finish(i, r)
                    continue
                }
            }
            fallback[point.source ? 1 : 0].append(i)
        }
        for (mode, ids) in fallback.enumerated() where !ids.isEmpty {
            let text = mode == 0 ? body : raw
            let index = QuoteIndex(text, points: ids.map { points[$0] }, cancelled: cancelled)
            for i in ids {
                if cancelled() { return [] }
                let point = points[i]
                if let r = point.locate(in: text, unchanged: false, index: index,
                                        accepts: { point.belongs(at: $0, in: doc) }, cancelled: cancelled) {
                    finish(i, r)
                }
            }
        }
        return results
    }
}

extension MarkPoint {
    fileprivate func belongs(at offset: Int, in doc: Snapshot) -> Bool {
        guard let anchor else { return true }
        guard !doc.blocks.isEmpty else { return false }
        let position = source ? doc.position(sourceOffset: offset) : offset
        return doc.heading(at: doc.block(at: position))?.id == anchor.headings.first
    }

    /// Compare literal UTF-16 and reject ambiguous matches. Evidence at the
    /// edges of a slice can be shorter than the saved context.
    package func locate(in text: NSString, unchanged: Bool, index: QuoteIndex? = nil,
                        accepts: (Int) -> Bool = { _ in true }, cancelled: () -> Bool = { false }) -> NSRange? {
        if unchanged, !cancelled(), let r = exact(text, offset), accepts(offset) { return r }
        return match(in: text, index: index, accepts: accepts, cancelled: cancelled).range
    }

    struct Candidate {
        var range: NSRange?
        var score = 0
        static var ambiguous: Self { Self(range: nil, score: 5) }
    }

    func match(in text: NSString, index: QuoteIndex?, allowMovedParagraph: Bool = false,
               accepts: (Int) -> Bool = { _ in true },
               cancelled: () -> Bool) -> Candidate {
        let length = range.length
        guard length > 0, length <= text.length, !cancelled() else { return Candidate() }
        let left = String(before.suffix(18)), right = String(after.prefix(18))
        let middleLeft = String(before.suffix(12)), middleRight = String(after.prefix(12))
        let closeLeft = String(before.suffix(8)), closeRight = String(after.prefix(8))
        func has(_ fragment: String, at p: Int) -> Bool {
            let n = fragment.utf16.count
            return n > 0 && p >= 0 && n <= text.length - p &&
                text.compare(fragment, options: .literal, range: NSRange(location: p, length: n)) == .orderedSame
        }
        var best: NSRange?
        var score = 0, tied = false
        func consider(_ p: Int) {
            guard let r = exact(text, p), accepts(p) else { return }
            let end = NSMaxRange(r)
            let l = has(left, at: p - left.utf16.count)
            let h = has(right, at: end)
            let rank: Int
            let nearLeft = l || has(closeLeft, at: p - closeLeft.utf16.count)
            let nearRight = h || has(closeRight, at: end)
            if l && h { rank = 5 }
            else if nearLeft && nearRight {
                rank = has(middleLeft, at: p - middleLeft.utf16.count) && has(middleRight, at: end) ? 4 : 3
            } else if (l && right.isEmpty) || (h && left.isEmpty) { rank = 2 }
            else if allowMovedParagraph && ((l && left.count == 18) || (h && right.count == 18)) { rank = 2 }
            else if nearLeft || nearRight { rank = 1 }
            else if left.isEmpty && right.isEmpty && text.length == length { rank = 1 }
            else if allowMovedParagraph && length >= 16 { rank = 1 }
            else { return }
            if rank > score { score = rank; tied = false; best = r }
            else if rank == score { tied = true }
        }
        if let candidates = index?.positions(for: self) {
            if candidates.exhausted { return .ambiguous }
            for p in candidates.offsets {
                if cancelled() { return Candidate() }
                consider(p)
            }
            // A saturated context can hide more one-sided matches. Only
            // a match with both contexts intact can outrank those.
            if candidates.incomplete && score < 3 { return Candidate(range: nil, score: 2) }
        } else {
            var cursor = 0, count = 0
            while cursor <= text.length - length {
                if cancelled() { return Candidate() }
                let match = text.range(of: quote, options: .literal,
                                       range: NSRange(location: cursor, length: text.length - cursor))
                if match.location == NSNotFound { break }
                count += 1
                if count > 4096 { return .ambiguous }
                consider(match.location)
                if tied && score == 5 { return .ambiguous }
                cursor = match.location + 1
            }
        }
        return Candidate(range: tied ? nil : best, score: score)
    }
}

/// Batch candidate lookup for changed paragraphs. An eight-unit window
/// filters positions only: each hit is verified against the full original.
/// Cap storage for common prefixes rather than keeping per-byte indexes.
package struct QuoteIndex {
    private static let width = 8, limit = 192
    private struct Seed {
        let key: UInt64
        let delta: Int
    }
    private var buckets = [UInt64: [Int]]()
    private static func seeds(_ point: MarkPoint) -> [Seed] {
        let q = point.quote.utf16
        let prefix = Array(point.before.utf16.suffix(width))
        let suffix = Array(point.after.utf16.prefix(width))
        var result = [Seed]()
        func seed(_ units: [UInt16], _ delta: Int) {
            guard units.count == width else { return }
            let key = units.reduce(UInt64(0)) { ($0 << 8) | UInt64($1 & 255) }
            result.append(Seed(key: key, delta: delta))
        }
        if q.count >= width {
            seed(Array(q.prefix(width)), 0)
            seed(Array(q.suffix(width)), q.count - width)
        }
        if !prefix.isEmpty {
            seed(prefix + Array(q.prefix(width - prefix.count)), -prefix.count)
        }
        if !suffix.isEmpty {
            seed(Array(q.suffix(width - suffix.count)) + suffix, q.count + suffix.count - width)
        }
        return result
    }
    package init?(_ text: NSString, points: [MarkPoint], cancelled: () -> Bool) {
        guard points.count > 4, text.length > 512 else { return nil }
        for point in points {
            for seed in Self.seeds(point) { buckets[seed.key] = [] }
        }
        guard !buckets.isEmpty else { return nil }
        var key: UInt64 = 0
        var buffer = [unichar](repeating: 0, count: 8192)
        for base in stride(from: 0, to: text.length, by: buffer.count) {
            if cancelled() { return nil }
            let size = min(buffer.count, text.length - base)
            text.getCharacters(&buffer, range: NSRange(location: base, length: size))
            for i in 0..<size {
                key = (key << 8) | UInt64(buffer[i] & 255)
                guard base + i + 1 >= Self.width, let count = buckets[key]?.count else { continue }
                if count == Self.limit {
                    buckets.removeValue(forKey: key)
                } else { buckets[key]?.append(base + i + 1 - Self.width) }
            }
            if buckets.isEmpty { break }
        }
    }
    fileprivate func positions(for point: MarkPoint) -> (offsets: [Int], incomplete: Bool, exhausted: Bool)? {
        let seeds = Self.seeds(point)
        let length = point.range.length
        if length >= Self.width, let best = seeds.prefix(2).compactMap({ seed -> (Int, [Int])? in
            guard let offsets = buckets[seed.key] else { return nil }
            return (seed.delta, offsets)
        }).min(by: { $0.1.count < $1.1.count }) {
            return (best.1.map { $0 - best.0 }, false, false)
        }
        let sides = seeds.dropFirst(length >= Self.width ? 2 : 0)
        let expected = (point.before.isEmpty ? 0 : 1) + (point.after.isEmpty ? 0 : 1)
        if sides.isEmpty || sides.count < expected { return nil }
        var positions = Set<Int>()
        var missing = 0
        for seed in sides {
            guard let offsets = buckets[seed.key] else { missing += 1; continue }
            for offset in offsets { positions.insert(offset - seed.delta) }
        }
        return (Array(positions), missing > 0, missing == sides.count)
    }
}
