import Foundation

/// A temporary input for the extension regexes only. The Markdown parser
/// still receives one complete document, including all omitted lines.
struct ExtensionScan {
    let text: String
    let start: Int
    private let runs: [(location: Int, delta: Int)]

    init(_ source: Source, start: Int, compact: Bool) {
        var text = source.text
        if compact, text.utf8.count >= 128 * 1024, source.lineBytes.count > 8,
            let sparse = text.withUTF8({ Self.sparse($0, source, start) })
        {
            self = sparse
        } else {
            self.text = text
            self.start = start
            self.runs = []
        }
    }

    private init(_ text: String, _ runs: [(location: Int, delta: Int)]) {
        self.text = text
        self.start = 0
        self.runs = runs
    }

    func original(_ match: NSRange) -> NSRange {
        guard !runs.isEmpty else { return match }
        let i = runs.floorIndex(match.location) { $0.location }
        return NSRange(location: match.location + runs[i].delta, length: match.length)
    }

    private static func sparse(_ bytes: UnsafeBufferPointer<UInt8>, _ source: Source, _ start: Int) -> Self? {
        let lines = source.lineBytes
        let offsets = source.lineOffsets
        let first = offsets.floorIndex(start)
        guard offsets[first] == start else { return nil }
        var selected = [Int]()
        var opening: Int?
        var closing = -1
        var candidate = false
        for row in first..<lines.count {
            let end = row + 1 < lines.count ? lines[row + 1] : bytes.count
            var keep = false
            for i in lines[row]..<end {
                let c = bytes[i]
                switch c {
                case 36:  // A pair can span any number of lines.
                    keep = true
                    candidate = true
                    if i + 1 < end, bytes[i + 1] == 36 {
                        opening = opening ?? row
                        closing = row
                    }
                case 92 where i + 1 < end:
                    let next = bytes[i + 1]
                    if next == 91 {
                        opening = opening ?? row
                        candidate = true
                        keep = true
                    } else if next == 93 {
                        closing = row
                        keep = true
                    } else if next == 40 {
                        candidate = true
                        keep = true
                    }
                case 42 where i + 2 < end && bytes[i + 1] == 42 && bytes[i + 2] >= 128:
                    keep = true
                    candidate = true
                case 94 where i > lines[row] && bytes[i - 1] == 91:
                    keep = true
                    candidate = true
                case 96, 126:
                    // Include every possible fence. The same grammar as
                    // the full scan decides whether it opens or closes.
                    if i + 2 < end, bytes[i + 1] == c, bytes[i + 2] == c { keep = true }
                default: break
                }
            }
            if keep {
                selected.append(row)
                if selected.count > 16384 { return nil }
            }
        }
        guard candidate else { return Self("", []) }
        // Only display math may span lines. Retain one continuous interval
        // covering *all* possible opener/closer pairs, including escaped
        // or fenced occurrences. Every gap then sits between whole tokens.
        var intervals = [Range<Int>]()
        var volume = 0
        for row in selected {
            if let last = intervals.last, row < last.upperBound { continue }
            let end = row == opening ? max(row, closing) + 1 : row + 1
            volume += (end < lines.count ? lines[end] : bytes.count) - lines[row]
            if volume > bytes.count / 2 { return nil }
            if let last = intervals.last, row == last.upperBound {
                intervals[intervals.count - 1] = last.lowerBound..<end
            } else {
                intervals.append(row..<end)
            }
        }
        var collected = [UInt8]()
        collected.reserveCapacity(volume)
        var runs = [(Int, Int)]()
        runs.reserveCapacity(intervals.count)
        var cursor = 0
        for interval in intervals {
            let lower = interval.lowerBound
            let upper = interval.upperBound
            let end = upper < lines.count ? lines[upper] : bytes.count
            runs.append((cursor, offsets[lower] - cursor))
            collected.append(contentsOf: bytes[lines[lower]..<end])
            if upper < offsets.count { cursor += offsets[upper] - offsets[lower] }
        }
        return Self(String(decoding: collected, as: UTF8.self), runs)
    }
}
