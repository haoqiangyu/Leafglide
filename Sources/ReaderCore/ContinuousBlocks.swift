import Foundation

extension Protection {
    enum Continuation {
        case blocks
        case items(start: UInt?, count: Int, groups: Int)
        case children(start: UInt?, count: Int, padding: Int, first: Bool)
        case prose(first: Bool, last: Bool)
    }

    // Some exports are a single list or paragraph with tens of thousands
    // of lines. Split the transient tree only. The builder still emits a
    // continuous list or a single paragraph, with absolute source ranges.
    func continuousBlocks(cancelled: () -> Bool = { false }) throws -> [Section]? {
        guard starts.count >= 4096, text.utf8.count >= 128 << 10,
            uncompressedLength == nil, notes.isEmpty, decodedLines.isEmpty else { return nil }
        var input = text
        return try input.withUTF8 { bytes in
            func line(_ row: Int) -> Range<Int> {
                let start = starts[row]
                let next = row + 1 < starts.count ? starts[row + 1] - 1 : bytes.count
                let end = next > start && bytes[next - 1] == 13 ? next - 1 : next
                return start..<end
            }

            var first = 0
            while first < starts.count {
                if first >= 256 { return nil }
                let range = line(first)
                if first & 1023 == 0, cancelled() { throw CancellationError() }
                if !range.isEmpty {
                    // Allow a title before the run, with or without a blank.
                    var i = range.lowerBound
                    guard bytes[i] == 35 else { break }
                    while i < range.upperBound && i - range.lowerBound < 6 && bytes[i] == 35 { i += 1 }
                    guard i < range.upperBound, bytes[i] == 32 else { return nil }
                }
                first += 1
            }
            guard starts.count - first >= 4096 else { return nil }
            var marker = Self.listMarker(bytes, line(first))
            var order = marker?.start
            var batchOrder = order
            var result = [Section]()
            var base = 0
            func cut(_ end: Int, _ continuation: Continuation) {
                let stop = end < starts.count ? starts[end] : bytes.count
                result.append(Section(bytes: starts[base]..<stop, lines: base..<end,
                                      fences: [], continuation: continuation))
                base = end
            }
            if first > 0 { cut(first, .blocks) }
            var items = 0, groups = 1, contentLines = 0, prior = 0
            var boundary = ProseBoundary()
            var gap = false
            var end = starts.count
            for row in first..<starts.count {
                if row & 511 == 0, cancelled() { throw CancellationError() }
                let range = line(row)
                if range.isEmpty {
                    gap = true
                    continue
                }
                // Also bounds cancellation latency inside the byte scanners.
                guard range.count <= 32768 else { return nil }
                if let previous = marker {
                    // Keep every indented child with its parent, including
                    // subsequent paragraphs and nested task lists. A top-level
                    // marker must start in column 1. Underindented lines can
                    // be lazy continuations, or a new list at another level.
                    if bytes[range.lowerBound] == 32 {
                        guard range.count > previous.padding,
                            bytes[range.prefix(previous.padding)].allSatisfy({ $0 == 32 }),
                            Self.safeItem(bytes, range) else { return nil }
                    } else if let current = Self.listMarker(bytes, range) {
                        guard Self.safeItem(bytes, range) else { return nil }
                        let changed = current.symbol != previous.symbol
                        if changed { order = current.start }
                        if contentLines >= 1536 || range.lowerBound - starts[base] >= 128 << 10 {
                            cut(row, .items(start: batchOrder, count: items, groups: groups))
                            prior += items
                            items = 0
                            groups = 1
                            contentLines = 0
                            batchOrder = order
                        } else if changed {
                            groups += 1
                        }
                        marker = current
                        order = order.map { $0 + 1 }
                        items += 1
                    } else {
                        guard gap, starts.count - row <= 256 else { return nil }
                        end = row
                        break
                    }
                    contentLines += 1
                } else {
                    // Never let a cut separate paired delimiters. A very
                    // long open span is not a bounded batching opportunity.
                    if gap {
                        guard boundary.closed, boundary.references, bytes[range.lowerBound] == 91,
                            starts.count - row <= 256 else { return nil }
                        end = row
                        break
                    }
                    if boundary.closed && (row - base >= 1536 || range.lowerBound - starts[base] >= 128 << 10) {
                        cut(row, .prose(first: base == first, last: false))
                        prior += 1
                    }
                    guard row - base < 3072, range.lowerBound - starts[base] < 256 << 10,
                        boundary.consume(bytes, range) else { return nil }
                }
                gap = false
            }
            if let marker {
                if prior > 0 {
                    cut(end, .items(start: batchOrder, count: items, groups: groups))
                } else {
                    // One parent can contain the entire document. Only split
                    // when every nonempty line is a direct child with the same
                    // marker. All indentation and reference checks ran above.
                    guard items == 1, contentLines > 1537,
                        end == starts.count || bytes[starts[end]] != 91 else { return nil }
                    var symbol: UInt8?
                    var start: UInt?
                    var children = 0
                    for row in (first + 1)..<end {
                        if row & 511 == 0, cancelled() { throw CancellationError() }
                        let range = line(row)
                        if range.isEmpty { continue }
                        let body = range.lowerBound + marker.padding
                        guard let child = Self.listMarker(bytes, body..<range.upperBound) else { return nil }
                        if let symbol {
                            guard symbol == child.symbol else { return nil }
                        } else {
                            symbol = child.symbol
                            start = child.start
                        }
                        if children >= 1536 || (children > 0 && body - starts[base] >= 128 << 10) {
                            cut(row, .children(start: start, count: children, padding: marker.padding, first: base == first))
                            start = start.map { $0 + UInt(children) }
                            children = 0
                        }
                        children += 1
                    }
                    guard base > first else { return nil }
                    cut(end, .children(start: start, count: children, padding: marker.padding, first: false))
                }
            } else {
                guard prior > 0, boundary.safeAtEOF, !boundary.references || end < starts.count else { return nil }
                cut(end, .prose(first: false, last: true))
            }
            // Preserve an isolated definition group and short postscript.
            // No item or paragraph is merged across that group.
            if end < starts.count {
                if bytes[starts[end]] == 91 {
                    var references = ReferenceGroups()
                    guard let after = references.collect(bytes, at: starts[end]),
                        try references.distribute(bytes, to: &result, cancelled: cancelled)
                    else { return nil }
                    while base < starts.count && (starts[base] < after || line(base).isEmpty) { base += 1 }
                }
                var tail = ProseBoundary()
                for row in base..<starts.count {
                    if row & 511 == 0, cancelled() { throw CancellationError() }
                    let range = line(row)
                    if range.isEmpty { continue }
                    guard range.count <= 32768, tail.consume(bytes, range), tail.closed, !tail.references
                    else { return nil }
                }
                if base < starts.count { cut(starts.count, .blocks) }
            }
            return result
        }
    }

    // No reference definitions or HTML blocks may span items.
    private static func safeItem(_ bytes: UnsafeBufferPointer<UInt8>, _ range: Range<Int>) -> Bool {
        var previous: UInt8 = 0
        for c in bytes[range] {
            if c == 60 || (previous == 93 && c == 58) { return false }
            previous = c
        }
        return true
    }

    // Changing the delimiter or bullet starts another list. Changing the
    // numeral alone does not. Keep the actual width for indented children.
    private static func listMarker(_ bytes: UnsafeBufferPointer<UInt8>, _ range: Range<Int>)
        -> (symbol: UInt8, start: UInt?, padding: Int)?
    {
        var i = range.lowerBound
        var start: UInt?
        switch bytes[i] {
        case 48...57:
            var value: UInt = 0
            while i < range.upperBound && (48...57).contains(bytes[i]) {
                if i - range.lowerBound >= 9 { return nil }
                value = value * 10 + UInt(bytes[i] - 48)
                i += 1
            }
            guard i < range.upperBound, bytes[i] == 46 || bytes[i] == 41 else { return nil }
            start = value
        case 42, 43, 45: break
        default: return nil
        }
        guard i + 2 < range.upperBound, bytes[i + 1] == 32 else { return nil }
        switch bytes[i + 2] {
        case 65...90, 97...122, 128...255, 33, 91, 95, 48...57, 42:
            return (bytes[i], start, i + 2 - range.lowerBound)
        default: return nil
        }
    }
}
