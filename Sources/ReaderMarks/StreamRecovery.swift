import Foundation
import ReaderCore

extension StreamMarkResolver {
    /// Second pass for changed files only. A full-file tie cannot be
    /// decided until the final slice. Never return results from a partial
    /// or cancelled scan, or keep a rendered page across iterations.
    package static func recover(_ points: [MarkPoint], url: URL, stamp: Stamp,
                                cancelled: () -> Bool, beforeSlice: () throws -> Void = {},
                                render: (PreviewSlice) throws -> NSString) throws -> [StreamLocation] {
        guard !points.isEmpty else { return [] }
        var results = [StreamLocation](repeating: StreamLocation(), count: points.count)
        let filter = StreamQuoteFilter(points)
        try PreviewSlice.scan(url, matching: stamp, cancelled: cancelled) { slice in
            try beforeSlice()
            let ids = filter.candidates(in: slice)
            guard !ids.isEmpty else { return }
            let text = try render(slice)
            let index = QuoteIndex(text, points: ids.map { points[$0] }, cancelled: cancelled)
            for i in ids {
                if cancelled() { throw CancellationError() }
                let point = points[i]
                let hit = point.match(in: text, index: index, allowMovedParagraph: true, cancelled: cancelled)
                // A single common word and one short neighbor are not enough
                // evidence to move a note to a distant part of the file.
                guard hit.score >= 2 || point.range.length >= 8 else { continue }
                results[i].consider(hit, on: slice.index)
            }
        }
        return results
    }
}

/// Slice candidate filter only. UTF-8 probes avoid invoking the Markdown
/// parser for every page of a multi-gigabyte document. Final positions
/// always come from the exact text representation displayed in the reader.
private struct StreamQuoteFilter {
    private var probes = [Data: [Int]]()
    private var keys = [UInt32: [Data]]()
    private var short = [Data]()
    private var rendered = false

    private let targetCount: Int

    init(_ points: [MarkPoint]) {
        targetCount = points.count
        for (i, point) in points.enumerated() {
            let quote = point.quote
            if point.source {
                probes[Data(quote.utf8), default: []].append(i)
                continue
            }
            // Markdown formatting can interrupt the selected phrase. Use
            // individual words so "a **marked** phrase" still qualifies.
            rendered = true
            let words = quote.split { !$0.isLetter && !$0.isNumber }
            let tokens = words.sorted { $0.utf8.count > $1.utf8.count }.prefix(2)
            if tokens.isEmpty {
                probes[Data(quote.utf8.prefix(8)), default: []].append(i)
            } else {
                for token in tokens where token.utf8.count >= 4 || token == tokens.first {
                    probes[Data(token.utf8.prefix(12)), default: []].append(i)
                }
            }
        }
        for probe in probes.keys {
            if probe.count < 4 { short.append(probe) }
            else {
                let key = probe.prefix(4).reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
                keys[key, default: []].append(probe)
            }
        }
    }

    func candidates(in slice: PreviewSlice) -> [Int] {
        var found = Set<Int>()
        collect(in: slice.bytes, into: &found)
        // In scripts without spaces, a single word may span emphasis or
        // inline code. Strip delimiters only for this cheap candidate pass.
        if rendered, found.count < targetCount, slice.bytes.contains(where: Self.isDelimiter) {
            collect(in: Data(slice.bytes.filter { !Self.isDelimiter($0) }), into: &found)
        }
        return Array(found)
    }

    private static func isDelimiter(_ byte: UInt8) -> Bool {
        byte == 42 || byte == 95 || byte == 96 || byte == 126 || byte == 92
    }

    private func collect(in bytes: Data, into found: inout Set<Int>) {
        func check(_ probe: Data) {
            if bytes.range(of: probe) != nil, let ids = probes[probe] { found.formUnion(ids) }
        }
        if probes.count <= 6 {
            for probe in probes.keys { check(probe) }
        } else {
            for probe in short { check(probe) }
            var seen = Set<UInt32>()
            bytes.withUnsafeBytes { buffer in
                var key: UInt32 = 0
                for byte in buffer.bindMemory(to: UInt8.self) {
                    key = (key << 8) | UInt32(byte)
                    if let matches = keys[key], seen.insert(key).inserted {
                        for probe in matches { check(probe) }
                    }
                }
            }
        }
    }
}
