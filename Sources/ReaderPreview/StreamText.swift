import Foundation
import ReaderCore

/// Search and copy the preview's logical rows. Do not lay out offscreen
/// paragraphs, decode thumbnails, or include TextKit's synthetic breaks.
package struct StreamText {
    package let url: URL
    package let stamp: Stamp
    package let language: ReaderLanguage
    package let raw: Bool
    // Rendered formula and diagram labels are localized, so offsets can
    // change even when the on-disk bytes have not changed.
    package var markRevision: String { raw ? stamp.markRevision : stamp.markRevision + ":" + language.code }

    package init(url: URL, stamp: Stamp, language: ReaderLanguage, raw: Bool) {
        self.url = url
        self.stamp = stamp
        self.language = language
        self.raw = raw
    }

    static func parse(_ slice: PreviewSlice, url: URL, cancelled: @escaping () -> Bool) throws -> Snapshot {
        guard !slice.splitsLine else { throw Failure.complexity }
        let source = try Source(slice.bytes, url: url)
        guard source.lineOffsets.count <= 6000, source.lineLengthBound <= 16 << 10 else {
            throw Failure.complexity
        }
        return try MarkdownAdapter.preview(source, preserveBreaks: true, cancelled: cancelled)
    }

    static func row(_ b: Block, in doc: Snapshot, language: ReaderLanguage) -> String {
        switch b.kind {
        case .formula(let code): return "TeX · " + language.text("源码", "Source") + "\n$$" + code + "$$"
        case .diagram(let code): return "Mermaid · " + language.text("源码", "Source") + "\n" + code
        case .rule: return "──────────────────"
        default: return doc.body.substring(with: b.range)
        }
    }

    package func text(_ slice: PreviewSlice, op: BlockOperation) throws -> String {
        if raw { return slice.raw }
        let doc: Snapshot
        do {
            doc = try Self.parse(slice, url: url, cancelled: { op.isCancelled })
        } catch Failure.complexity { return slice.raw }
        var result = ""
        for b in doc.blocks {
            if op.isCancelled { throw CancellationError() }
            let str = Self.row(b, in: doc, language: language)
            var edited: NSMutableString?
            for span in b.spans.reversed() {
                guard case .math(let code) = span.style else { continue }
                if case .formula = b.kind { continue }
                let r = NSRange(location: span.range.location - b.range.location, length: span.range.length)
                if edited == nil { edited = NSMutableString(string: str) }
                if let edited, r.location >= 0, NSMaxRange(r) <= edited.length {
                    edited.replaceCharacters(in: r, with: "$" + code + "$")
                }
            }
            result += edited.map { $0 as String } ?? str
            result += "\n"
        }
        return result
    }

    package func write(op: BlockOperation, progress: (Int) -> Void, output: (Data) throws -> Void) throws {
        var percent = -1
        try PreviewSlice.scan(url, matching: stamp, cancelled: { op.isCancelled }) { slice in
            try output(Data(try text(slice, op: op).utf8))
            let next = Int(100 * Double(slice.range.upperBound) / Double(slice.totalBytes))
            if next != percent { percent = next; progress(next) }
        }
    }

    package func search(_ query: String, exact: Bool, op: BlockOperation,
                        deliver: (StreamMatches.Batch, Int) -> Void) throws {
        guard !query.isEmpty else { return }
        // Keep the undecided suffix, including whole composed sequences. If
        // a confirmed hit crosses the cut, resume after it (non-overlap).
        let overlap = max(32, query.utf16.count * 4)
        var tail = ""
        var base = 0
        var total = 0
        var count = 0
        var batch = StreamMatches.Batch()
        var last = 0.0
        try PreviewSlice.scan(url, matching: stamp, cancelled: { op.isCancelled }) { slice in
            let value = try text(slice, op: op)
            batch.starts.append(total)
            total += value.utf16.count
            let window = (tail + value) as NSString
            let final = slice.index + 1 == slice.count
            var cut = window.length
            if !final {
                cut = cut > overlap ? window.rangeOfComposedCharacterSequence(at: cut - overlap).location : 0
            }
            if cut > 0 {
                let found = Search.matches(in: window, query: query, exactCase: exact, cancelled: { op.isCancelled })
                var used = found.count
                if let last = found.last, last.location >= cut {
                    used = found.floorIndex(cut - 1) { $0.location }
                    if found[used].location < cut { used += 1 }
                }
                if used > 0 {
                    batch.windows.append(.init(first: count, base: base, hits: found))
                    count += used
                    cut = max(cut, NSMaxRange(found[used - 1]))
                }
            }
            tail = window.substring(from: cut)
            base += cut
            let now = ProcessInfo.processInfo.systemUptime
            if final || (now - last >= 0.15 && (count > 0 || slice.index > 0)) {
                batch.count = count
                batch.end = total
                deliver(batch, Int(100 * Double(slice.range.upperBound) / Double(slice.totalBytes)))
                batch = StreamMatches.Batch()
                last = now
            }
        }
    }

    package func excerpt(_ target: StreamMatches.Target, section: String, op: BlockOperation) throws -> FindExcerpt {
        let slice = try PreviewSlice.read(url, index: target.page, matching: stamp, cancelled: { op.isCancelled })
        var value = try text(slice, op: op)
        if NSMaxRange(target.range) > value.utf16.count && target.page + 1 < slice.count {
            let next = try PreviewSlice.read(url, index: target.page + 1, matching: stamp, cancelled: { op.isCancelled })
            value += try text(next, op: op)
        }
        return FindExcerpt(stream: value as NSString, range: target.range, section: section)
    }
}

/// Append-only on the UI thread. The packed SearchHits offsets are local to
/// small windows, so neither file offsets nor result counts are limited to 4 GiB.
package final class StreamMatches {
    package struct Target {
        package let page: Int
        package let range: NSRange
    }
    fileprivate struct Window {
        let first, base: Int
        let hits: SearchHits
    }
    package struct Batch {
        fileprivate var starts = [Int]()
        fileprivate var windows = [Window]()
        fileprivate var count = 0
        fileprivate var end = 0
    }
    private var starts = [Int]()
    private var windows = [Window]()
    private var end = 0
    package private(set) var count = 0
    package init() {}
    package func append(_ batch: Batch) {
        starts += batch.starts
        windows += batch.windows
        count = batch.count
        end = batch.end
    }
    package subscript(index: Int) -> Target {
        let window = windows[windows.floorIndex(index) { $0.first }]
        let hit = window.hits[index - window.first]
        let position = window.base + hit.location
        let page = starts.floorIndex(position)
        return Target(page: page, range: NSRange(location: position - starts[page], length: hit.length))
    }

    package func nearest(page: Int, offset: Int) -> Int? {
        guard count > 0, starts.indices.contains(page) else { return nil }
        let position = starts[page] + offset
        func start(_ index: Int) -> Int {
            let hit = self[index]
            return starts[hit.page] + hit.range.location
        }
        let left = (0..<count).floorIndex(position, key: start)
        if left + 1 < count, start(left + 1) - position < position - start(left) { return left + 1 }
        return left
    }

    func highlight(_ index: Int, on page: Int) -> NSRange? {
        guard index >= 0, index < count, starts.indices.contains(page) else { return nil }
        let hit = self[index]
        let start = starts[hit.page] + hit.range.location
        let stop = min(start + hit.range.length, page + 1 < starts.count ? starts[page + 1] : end)
        let lower = max(start, starts[page])
        guard lower < stop else { return nil }
        return NSRange(location: lower - starts[page], length: stop - lower)
    }
}

extension StreamText {
    /// Publish only after a successful, revision-checked scan. Keep a failed
    /// export or a cancelled operation from truncating an existing file.
    package func save(to url: URL, op: BlockOperation, progress: (Int) -> Void) throws {
        guard !Paths.same(self.url, url), Stamp(url) != stamp else { throw Failure.unstable }
        let manager = FileManager.default
        let directory = try manager.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                        appropriateFor: url, create: true)
        defer { try? manager.removeItem(at: directory) }
        let temporary = directory.appendingPathComponent("export")
        try Data().write(to: temporary, options: .withoutOverwriting)
        let handle = try FileHandle(forWritingTo: temporary)
        do {
            try write(op: op, progress: progress) { try handle.write(contentsOf: $0) }
            try handle.close()
        } catch {
            try? handle.close()
            throw error
        }
        if op.isCancelled { throw CancellationError() }
        if manager.fileExists(atPath: url.path) {
            _ = try manager.replaceItemAt(url, withItemAt: temporary)
        } else { try manager.moveItem(at: temporary, to: url) }
    }
}
