import Foundation

extension Search {
    /// Original UTF-16 coordinates survive decomposition and case expansion.
    struct CanonicalUnit {
        // Put the widest field first so a 512-mark buffer needs 8 KiB.
        let position: Int
        let value: UInt32
        let order: UInt8
        // A folded Latin expansion such as ß → ss or ﬃ → ffi cannot
        // match half a source character, even in a very long run.
        let canStart: Bool
        let canEnd: Bool

        init(value: UInt32, order: UInt8, position: Int, canStart: Bool = true, canEnd: Bool = true) {
            self.position = position
            self.value = value
            self.order = order
            self.canStart = canStart
            self.canEnd = canEnd
        }
    }

    /// Iterates one scalar at a time. Only the combining marks after a single
    /// starter can need sorting across input and decomposition boundaries.
    struct CanonicalStream {
        private struct Entry {
            var key: UInt32 = .max
            var single: UInt32 = .max
            var values = [UInt32]()
        }
        // Both cursors normalize the same scalars with the same options.
        // Share only immutable expansions within this scan. Each cursor
        // retains its own current expansion if a cache slot is replaced.
        private final class Cache {
            var entries = [Entry](repeating: Entry(), count: 128)
        }
        private let cache: Cache
        private var reader: Cursor
        private let end: Int
        private var position: Int
        private var checkpoint: Int
        private let folding: NSString.CompareOptions
        private let allowScalarShortcut: Bool
        private let exact: Bool
        private var expansion = [UInt32]()
        private var skipInOrigin = 0
        private var latinExpansion = false
        private var part = 0
        private var origin = 0
        private var marks = [CanonicalUnit]()
        private var emitted = 0
        private var nextStarter: CanonicalUnit?
        private var replay: Replay?
        private let maxMarks: Int

        // One run of non-starters can span a whole file. Keep the common
        // case in a small stable sort. For longer runs, remember the original
        // cursor and visit only the classes present in ascending order.
        private final class Replay {
            let start: Int
            let skip: Int
            var classes = [Bool](repeating: false, count: 256)
            var count = 0
            var order = 0
            var remaining = 0

            init(start: Int, skip: Int) {
                self.start = start
                self.skip = skip
            }
        }

        init(
            _ string: NSString, _ range: Range<Int>, options: NSString.CompareOptions,
            maxMarks: Int = .max, sharingWith other: CanonicalStream? = nil,
            allowScalarShortcut: Bool = true
        ) {
            self.allowScalarShortcut = allowScalarShortcut
            self.maxMarks = maxMarks
            let flags = options.intersection([.caseInsensitive, .widthInsensitive])
            if let other, other.folding == flags { cache = other.cache } else { cache = Cache() }
            reader = Cursor(text: string, capacity: 512)
            end = range.upperBound
            position = range.lowerBound
            checkpoint = position
            folding = flags
            exact = !options.contains(.caseInsensitive)
        }

        // A scalar needs 21 bits. Store its canonical combining class
        // in the spare high byte and bypass arrays for single-scalar folds.
        @inline(never)
        private func fill(_ raw: UInt32, at slot: Int) {
            func pack(_ unit: Unicode.Scalar) -> UInt32 {
                unit.value | (UInt32(unit.properties.canonicalCombiningClass.rawValue) << 24)
            }
            let scalar = Unicode.Scalar(raw) ?? "\u{fffd}"
            // Foundation can lowercase even when Unicode case folding
            // would preserve the scalar (e.g. uppercase Cherokee).
            if allowScalarShortcut, !folding.contains(.widthInsensitive),
                exact || (!scalar.properties.changesWhenCaseFolded && !scalar.properties.changesWhenLowercased),
                !CharacterSet.decomposables.contains(scalar)
            {
                cache.entries[slot] = Entry(key: raw, single: pack(scalar))
                return
            }
            let string = String(scalar)
            let folded = folding.isEmpty ? string : string.folding(options: folding, locale: nil)
            let units = folded.decomposedStringWithCanonicalMapping.unicodeScalars
            if let first = units.first, units.index(after: units.startIndex) == units.endIndex {
                cache.entries[slot] = Entry(key: raw, single: pack(first))
            } else {
                cache.entries[slot] = Entry(key: raw, values: units.map(pack))
            }
        }

        @inline(__always)
        private mutating func read(_ cancelled: () -> Bool) throws -> CanonicalUnit? {
            while part == expansion.count {
                guard position < end else { return nil }
                if position >= checkpoint {
                    if cancelled() { throw CancellationError() }
                    checkpoint = position + 4096
                }
                origin = position
                let u = reader.read(position)
                position += 1
                if u < 128 || (0x3400...0x9fff).contains(u) {
                    return CanonicalUnit(value: UInt32(fold(u, exact)), order: 0, position: origin)
                }
                var raw = UInt32(u)
                if (0xd800...0xdbff).contains(u), position < end {
                    let second = reader.read(position)
                    if (0xdc00...0xdfff).contains(second) {
                        raw = 0x10000 + (UInt32(u - 0xd800) << 10) + UInt32(second - 0xdc00)
                        position += 1
                    }
                }
                let slot = Int((raw &* 2654435761) >> 25)
                if cache.entries[slot].key != raw { fill(raw, at: slot) }
                let single = cache.entries[slot].single
                if single != .max {
                    skipInOrigin = 0
                    return CanonicalUnit(value: single & 0x1FFFFF, order: UInt8(single >> 24), position: origin)
                }
                expansion = cache.entries[slot].values
                latinExpansion = !exact && (raw == 0xdf || raw == 0x1e9e || (0xfb00...0xfb06).contains(raw))
                part = 0
            }
            skipInOrigin = part
            let scalar = expansion[part]
            part += 1
            return CanonicalUnit(
                value: scalar & 0x1FFFFF, order: UInt8(scalar >> 24), position: origin,
                canStart: !latinExpansion || part == 1, canEnd: !latinExpansion || part == expansion.count)
        }

        private mutating func replayMark(_ run: Replay, _ cancelled: () -> Bool) throws -> CanonicalUnit? {
            while true {
                if run.remaining == 0 {
                    repeat { run.order += 1 } while run.order < 256 && !run.classes[run.order]
                    if run.order == 256 {
                        // The last pass stopped just before the next starter,
                        // including when it is inside a scalar expansion.
                        replay = nil
                        return nil
                    }
                    position = run.start
                    checkpoint = position
                    part = expansion.count
                    for _ in 0..<run.skip { _ = try read(cancelled) }
                    run.remaining = run.count
                }
                guard let unit = try read(cancelled) else { preconditionFailure("Incomplete canonical run") }
                run.remaining -= 1
                if Int(unit.order) == run.order { return unit }
            }
        }

        // Every supported pattern starts with a starter. A run longer
        // than its longest mark sequence can only participate at the end
        // of a hit. Retain that many lowest classes (stable ties), then
        // break the window with a value outside the Unicode scalar range.
        private mutating func prefixOfLongRun(
            next: CanonicalUnit, cancelled: () -> Bool
        ) throws -> CanonicalUnit {
            marks.sort { $0.order < $1.order }
            marks.removeLast(marks.count - maxMarks)
            var mark = next
            while true {
                if let highest = marks.last, mark.order < highest.order {
                    marks.removeLast()
                    var i = marks.count
                    while i > 0 && marks[i - 1].order > mark.order { i -= 1 }
                    marks.insert(mark, at: i)
                }
                guard let item = try read(cancelled) else {
                    nextStarter = nil
                    break
                }
                if item.order == 0 {
                    nextStarter = item
                    break
                }
                mark = item
            }
            marks.append(CanonicalUnit(value: .max, order: .max, position: mark.position, canStart: false, canEnd: false))
            emitted = 1
            return marks[0]
        }

        private mutating func longRun(
            skip: Int, next: CanonicalUnit, cancelled: () -> Bool
        ) throws -> CanonicalUnit? {
            if maxMarks < 512 { return try prefixOfLongRun(next: next, cancelled: cancelled) }
            let run = Replay(start: marks[0].position, skip: skip)
            for mark in marks { run.classes[Int(mark.order)] = true }
            run.count = marks.count + 1
            run.classes[Int(next.order)] = true
            marks.removeAll(keepingCapacity: true)
            while let mark = try read(cancelled), mark.order != 0 {
                run.classes[Int(mark.order)] = true
                run.count += 1
            }
            replay = run
            return try replayMark(run, cancelled)
        }

        @inline(__always)
        mutating func next(_ cancelled: () -> Bool) throws -> CanonicalUnit? {
            if let replay, let mark = try replayMark(replay, cancelled) { return mark }
            if !marks.isEmpty {
                if emitted < marks.count {
                    emitted += 1
                    return marks[emitted - 1]
                }
                marks.removeAll(keepingCapacity: true)
                return nextStarter
            }
            guard let first = try read(cancelled) else { return nil }
            if first.order == 0 { return first }
            let skip = skipInOrigin
            marks.append(first)
            var unsorted = false
            while true {
                guard let mark = try read(cancelled) else {
                    nextStarter = nil
                    break
                }
                if mark.order == 0 {
                    nextStarter = mark
                    break
                }
                // For a bounded pattern, further marks can only replace a
                // member of the sorted prefix. Avoid growing to 512 first.
                if marks.count == min(512, max(1, maxMarks)) {
                    return try longRun(skip: skip, next: mark, cancelled: cancelled)
                }
                if marks.last!.order > mark.order { unsorted = true }
                marks.append(mark)
            }
            if unsorted { marks.sort { $0.order < $1.order } }
            emitted = 1
            return marks[0]
        }
    }

    /// For long pastes use two independent cursors instead of a prefix table
    /// and an array of offsets as large as the paste. The rolling value is
    /// only a filter. A collision always goes through native verification.
    struct WidePattern {
        private static let base: UInt64 = 0x9e3779b185ebca87
        private var hash: UInt64 = 0
        private var leading: UInt64 = 1
        private var length = 0
        private var maxMarks = 0
        private(set) var supported = true

        init(_ query: String, options: NSString.CompareOptions, cancelled: () -> Bool) throws {
            let string = query as NSString
            var stream = CanonicalStream(string, 0..<string.length, options: options)
            var iota = false
            var marks = 0
            while let unit = try stream.next(cancelled) {
                if length == 0 && unit.order != 0 {
                    supported = false
                    return
                }
                if unit.value == 0x3b9 { iota = true }
                if unit.order != 0 {
                    marks += 1
                    maxMarks = max(maxMarks, marks)
                } else {
                    marks = 0
                }
                if length > 0 { leading &*= Self.base }
                hash = hash &* Self.base &+ UInt64(unit.value)
                length += 1
            }
            supported = length != 0 && !(iota && maxMarks > 0 && options.contains(.caseInsensitive))
        }

        func scan(
            _ text: NSString, within bounds: Range<Int>, options: NSString.CompareOptions,
            cancelled: () -> Bool, confirm: (Int, Int) throws -> Int?
        ) throws -> Bool {
            var front = CanonicalStream(text, bounds, options: options, maxMarks: maxMarks)
            var back = CanonicalStream(text, bounds, options: options, maxMarks: maxMarks, sharingWith: front)
            var window: UInt64 = 0
            var count = 0
            var accepted = bounds.lowerBound
            while let unit = try front.next(cancelled) {
                window = window &* Self.base &+ UInt64(unit.value)
                count += 1
                guard count >= length else { continue }
                guard let start = try back.next(cancelled) else { preconditionFailure("Canonical cursors diverged") }
                if window == hash, start.position >= accepted, start.order == 0, start.canStart, unit.canEnd {
                    if cancelled() { throw CancellationError() }
                    if let end = try confirm(start.position, unit.position) {
                        accepted = end
                        if end == bounds.upperBound { return true }
                    }
                }
                window &-= leading &* UInt64(start.value)
            }
            return !cancelled()
        }
    }
}
