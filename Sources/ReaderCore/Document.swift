import CryptoKit
import Foundation
import os

public let trace = OSLog(subsystem: "app.leafglide.reader", category: .pointsOfInterest)
public enum Failure: Error {
    case encoding, tooLarge, complexity, unstable, missing, permission, unreadable, parser
}
// Foundation may consume another BOM after the file marker has already
// been handled. U+FEFF in the content is significant, including at a field start.
func strictUTF8(_ bytes: UnsafeRawBufferPointer) -> String? {
    if #available(macOS 15, *) { return String(validating: bytes, as: UTF8.self) }
    return compatibleUTF8(bytes)
}
func compatibleUTF8(_ bytes: UnsafeRawBufferPointer) -> String? {
    let value = String(decoding: bytes, as: UTF8.self)
    return value.utf8.elementsEqual(bytes) ? value : nil
}
// Single-byte gates for parser features. Scan native UTF-8 storage without
// creating a UTF-16 bridge or iterating a generic Sequence for each probe.
extension String {
    func containsByte(_ byte: UInt8) -> Bool {
        var text = self
        return text.withUTF8 { buffer in
            guard let start = buffer.baseAddress else { return false }
            return memchr(start, Int32(byte), buffer.count) != nil
        }
    }
}

public struct Source {
    public let url: URL
    public let revision = UUID()
    public let text: String
    public let digest: Data
    public let size: Int
    /// A small file can still allocate a large Markdown tree. Choose the
    /// worker during the existing byte scan, before building that tree.
    public let prefersWorker: Bool
    /// Upper bound including each line break. UTF-16 never exceeds the
    /// original UTF-8 byte count, even for supplementary scalars.
    public let lineLengthBound: Int
    static let lineLimit = 600_000

    /// CommonMark counts a CRLF pair once, at the LF. Keep the original
    /// bytes so that byte offsets, source selections and copies stay exact.
    @inline(__always)
    static func isLineEnd(_ bytes: UnsafeBufferPointer<UInt8>, at i: Int) -> Bool {
        bytes[i] == 10 || (bytes[i] == 13 && (i + 1 == bytes.count || bytes[i + 1] != 10))
    }

    public let lineBytes: LinePositions
    public let lineOffsets: LinePositions
    private let checkpoints: [(byte: Int, utf16: Int)]
    // Only the immutable coordinates survive. The file is read again on
    // activation and decoding uses the bytes from that coordinated read.
    struct ValidatedIndex {
        let digest: Data
        let size: Int
        let prefersWorker: Bool
        let lineLengthBound: Int
        let bytes, offsets: LinePositions
        let checkpoints: [(byte: Int, utf16: Int)]
        var cost: Int {
            // UTF-8 bytes and UTF-16 units diverge monotonically. Equal last
            // line positions mean these arrays share the same storage.
            let offsetCost = bytes.last == offsets.last ? 0 : offsets.byteCost
            return bytes.byteCost + offsetCost + checkpoints.capacity * MemoryLayout<(Int, Int)>.stride
        }
    }
    var index: ValidatedIndex {
        ValidatedIndex(
            digest: digest, size: size, prefersWorker: prefersWorker, lineLengthBound: lineLengthBound,
            bytes: lineBytes, offsets: lineOffsets, checkpoints: checkpoints)
    }
    fileprivate init(sharing source: Source, url: URL) {
        self.url = url
        text = source.text
        digest = source.digest
        size = source.size
        prefersWorker = source.prefersWorker
        lineLengthBound = source.lineLengthBound
        lineBytes = source.lineBytes
        lineOffsets = source.lineOffsets
        checkpoints = source.checkpoints
    }
    public init(_ data: Data, url: URL) throws {
        guard data.count <= FileReader.snapshotBudget else { throw Failure.tooLarge }
        try self.init(data, url: url, digest: Data(SHA256.hash(data: data)))
    }
    init(
        _ data: Data, url: URL, digest: Data, reuse: ValidatedIndex? = nil, cancelled: () -> Bool = { false }
    ) throws {
        guard data.count <= FileReader.snapshotBudget else { throw Failure.tooLarge }
        if cancelled() { throw CancellationError() }
        let raw = data.dropFirst(data.starts(with: [239, 187, 191]) ? 3 : 0)
        guard let str = raw.withUnsafeBytes(strictUTF8), !str.containsByte(0) else { throw Failure.encoding }
        try self.init(validated: str, byteCount: data.count, url: url, digest: digest, reuse: reuse, cancelled: cancelled)
    }
    // Retain immutable UTF-8 without the parse tree or coordinate arrays.
    // Rebuild indexes on the parser queue only if the disk is still unreadable.
    public struct RecoveryText {
        let url: URL
        let text: String
        let size: Int
        let digest: Data
        public let revision: UUID
        init(_ source: Source) {
            url = source.url
            text = source.text
            size = source.size
            digest = source.digest
            revision = source.revision
        }
        public func restore(cancelled: () -> Bool) throws -> Source {
            try Source(validated: text, byteCount: size, url: url, digest: digest, reuse: nil, cancelled: cancelled)
        }
    }
    private init(
        validated str: String, byteCount: Int, url: URL, digest: Data, reuse: ValidatedIndex?, cancelled: () -> Bool
    ) throws {
        if cancelled() { throw CancellationError() }
        self.url = url
        size = byteCount
        self.digest = digest
        text = str
        if let reuse, reuse.size == byteCount, reuse.digest == digest {
            lineBytes = reuse.bytes
            lineOffsets = reuse.offsets
            checkpoints = reuse.checkpoints
            prefersWorker = reuse.prefersWorker
            lineLengthBound = reuse.lineLengthBound
            return
        }
        var bytes = LinePositions()
        var offsets = LinePositions()
        bytes.append(0)
        var lineStart = 0
        var u = 0
        var syntax = 0
        var shortLines = 0
        var inlineMarkers = 0
        var longest = 0
        var expected = [UInt8]()
        var points = [(byte: Int, utf16: Int)]()
        var nextPoint = 2048
        var chain = 0
        var separators = 0
        var lastASCII = -1
        var checkUnicode = false
        var utf8 = str
        try utf8.withUTF8 { input in
            // strictUTF8 already checked all continuation bytes. Only scalar
            // starts can be checkpoints, syntax markers or line boundaries.
            var i = 0
            var nextPoll = 128 << 10
            while i < input.count {
                if i >= nextPoll {
                    if cancelled() { throw CancellationError() }
                    nextPoll = i + (128 << 10)
                }
                let c = input[i]
                if i >= nextPoint {
                    points.append((i, u))
                    nextPoint = i + 2048
                }
                if c >= 128 {
                    i += c < 224 ? 2 : (c < 240 ? 3 : 4)
                    u += c >= 240 ? 2 : 1
                    if i - 1 - lastASCII >= 256 { checkUnicode = true }
                    chain = 0
                    continue
                }
                lastASCII = i
                u += 1
                switch c {
                case 10, 13:
                    guard Self.isLineEnd(input, at: i) else { break }
                    let width = i - lineStart
                    if width <= 1 { shortLines += 1 }
                    longest = max(longest, width)
                    lineStart = i + 1
                    if lineStart != u {
                        if offsets.isEmpty { offsets = bytes }
                        offsets.append(u)
                    }
                    bytes.append(lineStart)
                    expected.removeAll(keepingCapacity: true)
                    nextPoint = i + 2049
                    separators = 0
                    if bytes.count > Self.lineLimit { throw Failure.complexity }
                case 93, 41, 125:
                    if expected.last == c { expected.removeLast() }
                case 91, 40, 123:
                    // Count open delimiters, not the number of links in a paragraph.
                    expected.append(c == 40 ? 41 : c + 2)
                    if expected.count > 4096 { throw Failure.complexity }
                    fallthrough
                case 62, 42, 95, 124, 96, 60, 35, 45, 126:
                    if c == 124 {
                        separators += 1
                        if separators > 1024 { throw Failure.complexity }
                    }
                    if c == 42 || c == 91 || c == 96 || c == 126 || c == 60 { inlineMarkers += 1 }
                    syntax += 1
                default: break
                }
                if c == 62 || c == 91 { chain += 1 } else if c != 32 { chain = 0 }
                if chain > 96 || syntax > 1_600_000 { throw Failure.complexity }
                i += 1
            }
        }
        if checkUnicode { try Self.checkClusters(str as NSString, cancelled: cancelled) }
        lineLengthBound = max(longest + 1, str.utf8.count - lineStart)
        longest = max(longest, str.utf8.count - lineStart)
        prefersWorker =
            byteCount >= ParserService.threshold
            || (byteCount >= 512 << 10 && (shortLines >= 24_576 || inlineMarkers >= 65_536))
            || (byteCount >= 2 << 20 && longest >= 32 << 10)
        checkpoints = points
        lineBytes = bytes
        lineOffsets = offsets.isEmpty ? bytes : offsets
    }
    // Every range longer than 512 UTF-16 units contains a 512-unit
    // checkpoint. Do not pass an indivisible, unbounded glyph to TextKit.
    static func checkClusters(_ text: NSString, cancelled: () -> Bool = { false }) throws {
        for i in stride(from: 512, to: text.length, by: 512) {
            if i.isMultiple(of: 128 << 10), cancelled() { throw CancellationError() }
            if text.character(at: i) < 128 && text.character(at: i - 1) < 128 { continue }
            if text.rangeOfComposedCharacterSequence(at: i).length > 512 { throw Failure.complexity }
        }
    }
    // Inverse of utf16(_:). The source scanner only records scalar starts.
    // Walk at most one checkpoint interval (about 2 KiB), even on a long line.
    // A caller can choose how to handle a selection bisecting a surrogate.
    func boundary(_ target: Int, in bytes: UnsafeBufferPointer<UInt8>) -> (byte: Int, split: Bool) {
        let row = lineOffsets.floorIndex(target)
        var i = lineBytes[row]
        var units = lineOffsets[row]
        if !checkpoints.isEmpty {
            let point = checkpoints[checkpoints.floorIndex(target) { $0.utf16 }]
            if point.utf16 > units && point.utf16 <= target {
                i = point.byte
                units = point.utf16
            }
        }
        while units < target, i < bytes.count {
            let first = bytes[i]
            if first >= 240, target - units == 1 { return (i, true) }
            units += first >= 240 ? 2 : 1
            i += first < 128 ? 1 : (first < 224 ? 2 : (first < 240 ? 3 : 4))
        }
        return (i, false)
    }
    public func utf16(_ byte: Int) -> Int {
        let off = min(max(0, byte), text.utf8.count)
        let row = lineBytes.floorIndex(off)
        var origin = lineBytes[row]
        var position = lineOffsets[row]
        if off == origin { return position }
        if off - origin >= 2048, !checkpoints.isEmpty {
            let point = checkpoints[checkpoints.floorIndex(off) { $0.byte }]
            if point.byte > origin && point.byte <= off {
                origin = point.byte
                position = point.utf16
            }
        }
        let start = text.utf8.index(text.utf8.startIndex, offsetBy: origin)
        let end = text.utf8.index(start, offsetBy: off - origin)
        return position + String(decoding: text.utf8[start..<end], as: UTF8.self).utf16.count
    }
}
extension RandomAccessCollection where Index == Int {
    public func floorIndex(_ value: Int, key: (Element) -> Int) -> Int {
        var l = startIndex
        var r = endIndex
        while l < r {
            let m = (l + r) / 2
            if key(self[m]) <= value { l = m + 1 } else { r = m }
        }
        return Swift.max(startIndex, l - 1)
    }
}
extension Array where Element == Int {
    public func floorIndex(_ value: Int) -> Int { floorIndex(value) { $0 } }
}
// All byte and UTF-16 positions are bounded by the source and work limits.
// Store a flat cell buffer. A row only becomes native ranges when it is on screen.
public struct GridRows: RandomAccessCollection, Equatable {
    private struct Cell: Equatable {
        let start, length: UInt32
        var range: NSRange { NSRange(location: Int(start), length: Int(length)) }
    }
    private var cells = [Cell]()
    private var starts: [UInt32] = [0]
    public var startIndex: Int { 0 }
    public var endIndex: Int { starts.count - 1 }
    public var byteCost: Int { cells.capacity * MemoryLayout<Cell>.stride + starts.capacity * 4 }
    mutating func reserve(rows: Int, columns: Int) {
        starts.reserveCapacity(rows + 1)
        cells.reserveCapacity(Swift.min(rows * columns, 1_000_000))
    }
    mutating func appendCell(_ location: Int, _ length: Int) {
        cells.append(Cell(start: UInt32(location), length: UInt32(length)))
    }
    mutating func endRow() { starts.append(UInt32(cells.count)) }
    // Keyboard and accessibility navigation only need one cell. Avoid
    // expanding a whole wide row into an array on every key repeat.
    public func cell(row: Int, column: Int) -> NSRange? {
        guard indices.contains(row), column >= 0, column < Int(starts[row + 1] - starts[row]) else { return nil }
        return cells[Int(starts[row]) + column].range
    }
    public func column(row: Int, at offset: Int) -> Int? {
        guard indices.contains(row) else { return nil }
        let first = Int(starts[row])
        var low = first, high = Int(starts[row + 1])
        while low < high {
            let middle = (low + high) / 2
            if cells[middle].start <= offset { low = middle + 1 } else { high = middle }
        }
        guard low > first else { return nil }
        let range = cells[low - 1].range
        guard NSLocationInRange(offset, range) || (range.length == 0 && offset == range.location) else { return nil }
        return low - first - 1
    }
    public func bounds(of row: Int) -> NSRange? {
        let a = Int(starts[row])
        let b = Int(starts[row + 1])
        guard b > a else { return nil }
        return NSUnionRange(cells[a].range, cells[b - 1].range)
    }
    public subscript(index: Int) -> [NSRange] {
        cells[Int(starts[index])..<Int(starts[index + 1])].map { $0.range }
    }
}
public final class Grid {
    public let rows: GridRows
    public let align: [Int]
    public let widths: [Int]
    private let source: String
    private let bytes: Range<Int>
    init(rows: GridRows, align: [Int], widths: [Int], source: String, bytes: Range<Int>) {
        self.rows = rows
        self.align = align
        self.widths = widths
        self.source = source
        self.bytes = bytes
    }
    public var byteCount: Int { bytes.count }
    public func markdownUTF8(cancelled: () -> Bool = { false }) -> Data? {
        guard !cancelled() else { return nil }
        var text = source
        return text.withUTF8 { CopyBuffer.bytes($0, in: bytes, cancelled: cancelled) }
    }
    public var markdown: String {
        let data = source.utf8
        let start = data.index(data.startIndex, offsetBy: bytes.lowerBound)
        return String(decoding: data[start..<data.index(start, offsetBy: bytes.count)], as: UTF8.self)
    }
}
public enum Kind {
    case paragraph
    case heading(Int)
    case rule
    case code(String)
    case table(Grid)
    case quote(String)
    case summary(Int)
    case diagram(String)
    case formula(String)
    case raw
    case list(Int)
}
public enum Style {
    case strong, italic, strike, mono
    case link(String)
    case footnote(Int, definition: Bool)
    case superscript, subscriptText
    case math(String)
    case image(String)
    case marker
}
public struct Span {
    public let range: NSRange
    public let style: Style
}
public struct Mapping {
    private let from, to, start, length: UInt32
    init(bytes: Range<Int>, logical: NSRange, replay: Bool = false) {
        from = UInt32(bytes.lowerBound) | (replay ? 0x8000_0000 : 0)
        to = UInt32(bytes.upperBound)
        start = UInt32(logical.location)
        length = UInt32(logical.length)
    }
    var needsReplay: Bool { from & 0x8000_0000 != 0 }
    public var bytes: Range<Int> { Int(from & 0x7fff_ffff)..<Int(to) }
    public var logical: NSRange { NSRange(location: Int(start), length: Int(length)) }
}
public struct Block {
    public let range: NSRange
    public let source: Range<Int>  // UTF-8 byte offsets
    public let kind: Kind
    public let spans: [Span]
    public let folds: [Int]
    public let mappings: [Mapping]
    public let fingerprint: UInt64
    let spanGroups: [NSRange]
    public func visibleSpans(in range: NSRange) -> [Span] {
        if spanGroups.isEmpty { return spans.filter { NSIntersectionRange($0.range, range).length > 0 } }
        var result = [Span]()
        for (group, bounds) in spanGroups.enumerated() where NSIntersectionRange(bounds, range).length > 0 {
            let start = group * 128
            for span in spans[start..<min(spans.count, start + 128)]
            where NSIntersectionRange(span.range, range).length > 0 {
                result.append(span)
            }
        }
        return result
    }
    static func spanGroups(_ spans: [Span]) -> [NSRange] {
        guard spans.count > 512 else { return [] }
        return stride(from: 0, to: spans.count, by: 128).map { start in
            spans[start..<min(spans.count, start + 128)].reduce(spans[start].range) { NSUnionRange($0, $1.range) }
        }
    }
}
public struct Heading: Identifiable {
    public let id: String
    public let title: String
    public let level: Int
    public let block: Int
}
public struct Anchor: Codable, Equatable {
    public var headings: [String]
    public var fingerprint: UInt64
    public var offset: Int
    public var context: String
    public var before: UInt64?
    public var after: UInt64?
    public var progress: Double
    public var y: Double
    // Absent in earlier session archives and for ordinary scrolling.
    public var navigation: Bool? = nil
    // A cache hit can skip matching, but the same bytes rendered with a
    // different soft-break policy still have to match the anchored block.
    var digest: Data? = nil
    var position: Int? = nil
    var edges: AnchorIndex.Edges? = nil
    // The logical position alone cannot distinguish hidden link destinations or YAML.
    var rawPosition: Int? = nil
    var rawEdges: AnchorIndex.Edges? = nil
    // A save may edit both immediate neighbors of a repeated paragraph.
    var earlier: UInt64? = nil
    var later: UInt64? = nil
    var blockRegion: RegionalAnchor? = nil
    var bodyRegion: RegionalAnchor? = nil
    var rawRegion: RegionalAnchor? = nil
    var rawBlockOffset: Int? = nil

    public static func streamed(progress: Double) -> Anchor {
        Anchor(headings: [], fingerprint: 0, offset: 0, context: "", before: nil, after: nil,
               progress: progress, y: 0)
    }

    public func matchesRevision(of source: Source) -> Bool { digest == source.digest }
}
public struct Snapshot {
    #if LEAF_BENCH
        // Weak probes must track the snapshot, not a short NSString which
        // can also be held by AppKit or represented by a tagged pointer.
        public let lifetime = NSObject()
    #endif
    public private(set) var source: Source
    // Use the requesting window's security-scoped URL and a fresh identity for
    // resource callbacks. The immutable body and indexes remain shared.
    public func independentRevision(at url: URL, matching digest: Data) -> Snapshot? {
        guard source.url == url, source.digest == digest else { return nil }
        var copy = self
        copy.source = Source(sharing: source, url: url)
        return copy
    }
    public let body: NSString
    public let bodyLines: BodyLineIndex
    public let blocks: BlockList
    public let headings: [Heading]
    public let metadata: String?
    let primaryTargets: [String: Int]
    let namedAnchors: NamedAnchors
    public var targetCount: Int { primaryTargets.count + namedAnchors.count }
    // Retain the full dictionary for callers inspecting a snapshot. Navigation,
    // cache admission and the packet encoder never need to materialize it.
    public var targets: [String: Int] {
        guard namedAnchors.count > 0 else { return primaryTargets }
        var result = primaryTargets
        result.reserveCapacity(targetCount)
        namedAnchors.forEach { result[$0] = $1 }
        return result
    }
    public func headingPosition(_ id: String) -> Int? { primaryTargets[id] }
    let objects: [(NSRange, String)]
    // File names shown and copied for images without alt text are not prose.
    let imageFallbacks: [NSRange]
    public func isImageFilename(_ range: NSRange) -> Bool {
        guard !imageFallbacks.isEmpty, range.length > 0 else { return false }
        let item = imageFallbacks[imageFallbacks.floorIndex(range.location) { $0.location }]
        return NSIntersectionRange(item, range) == range
    }
    private let parents: [Int32]
    private let anchorIndex: AnchorIndex?
    // Copies for other windows share immutable source offsets and hashes.
    // Do not keep a bridged NSString or a view alive just for the index.
    let sourceIndex = OSAllocatedUnfairLock(initialState: AnchorIndex?.none)
    private(set) var inactiveCost: Int?
    init(
        source: Source, body: NSString, blocks: BlockList, headings: [Heading], metadata: String?,
        targets: [String: Int], objects: [(NSRange, String)], imageFallbacks: [NSRange] = [],
        indexAnchors: Bool = true, namedAnchors: NamedAnchors = NamedAnchors()
    ) {
        self.source = source
        self.body = body
        self.bodyLines = BodyLineIndex(body)
        self.anchorIndex = indexAnchors ? AnchorIndex(body) : nil
        self.blocks = blocks
        self.headings = headings
        self.metadata = metadata
        self.primaryTargets = targets
        self.namedAnchors = namedAnchors
        self.objects = objects
        self.imageFallbacks = imageFallbacks
        var current = [Int]()
        var parents = [Int32]()
        parents.reserveCapacity(headings.count)
        for (index, h) in headings.enumerated() {
            while let last = current.last, headings[last].level >= h.level { current.removeLast() }
            parents.append(Int32(current.last ?? -1))
            current.append(index)
        }
        self.parents = parents
        // Calculate admission while constructing the model off the UI thread.
        // Parser helpers and Quick Look do not cache inactive documents.
        if indexAnchors && source.size <= 2 << 20 {
            inactiveCost = cacheEstimate()
        }
    }

    private func cacheEstimate() -> Int? {
        func storage<T>(_ array: [T]) -> Int {
            array.isEmpty && array.capacity == 0 ? 0 : 48 + array.capacity * MemoryLayout<T>.stride
        }
        func string(_ s: String) -> Int {
            let bytes = s.utf8.count
            return bytes <= 15 ? 0 : bytes + 48
        }
        // Charge shared strings conservatively. This is a cache accounting
        // estimate, separate from the process's measured physical footprint.
        let limit = 24 << 20
        var cost = 1024 + source.size * 2 + source.index.cost + body.length * 2
        cost += blocks.byteCost + (anchorIndex?.byteCost ?? 0)
        cost += BodyLineIndex.estimatedCost(length: body.length)
        cost += AnchorIndex.estimatedCost(upperBound: source.size)
        cost += storage(headings) + storage(parents) + storage(objects) + storage(imageFallbacks)
        cost += primaryTargets.capacity * 40 + namedAnchors.byteCost + (metadata.map(string) ?? 0)
        guard cost <= limit else { return nil }
        for heading in headings { cost += string(heading.id) + string(heading.title) }
        for key in primaryTargets.keys { cost += string(key) }
        for (_, value) in objects { cost += string(value) }
        guard cost <= limit else { return nil }
        for block in blocks {
            cost += storage(block.mappings) + storage(block.spans) + storage(block.folds) + storage(block.spanGroups)
            switch block.kind {
            case .table(let grid):
                cost += 192 + grid.rows.byteCost + storage(grid.align) + storage(grid.widths)
            case .diagram(let text), .formula(let text), .code(let text), .quote(let text):
                cost += string(text)
            default: break
            }
            for span in block.spans {
                switch span.style {
                case .link(let value), .image(let value), .math(let value): cost += string(value)
                default: break
                }
            }
            guard cost <= limit else { return nil }
        }
        return cost
    }
    public var revision: UUID { source.revision }
    public func block(at pos: Int) -> Int { blocks.floorIndex(pos) { $0.range.location } }
    public func headingParentIndex(_ index: Int) -> Int? {
        guard headings.indices.contains(index), parents[index] >= 0 else { return nil }
        return Int(parents[index])
    }
    public func headingParent(_ index: Int) -> Heading? {
        headingParentIndex(index).map { headings[$0] }
    }
    public func heading(at i: Int) -> Heading? {
        guard let first = headings.first, first.block <= i else { return nil }
        return headings[headings.floorIndex(i) { $0.block }]
    }
    public func position(sourceOffset: Int) -> Int {
        guard !blocks.isEmpty else { return 0 }
        // Translate the query once. Each index already stores byte offsets.
        // Repeatedly decoding prefixes during both binary searches makes
        // dense paragraphs and large tables expensive to navigate.
        var text = source.text
        let byte = text.withUTF8 { source.boundary(sourceOffset, in: $0).byte }
        let b = blocks[blocks.floorIndex(byte) { $0.source.lowerBound }]
        if !b.mappings.isEmpty {
            let index = b.mappings.floorIndex(byte) { $0.bytes.lowerBound }
            let mapping = b.mappings[index]
            let start = source.utf16(mapping.bytes.lowerBound)
            let end = source.utf16(mapping.bytes.upperBound)
            if mapping.needsReplay, sourceOffset >= start && sourceOffset <= end {
                return mapping.logical.location + replay(mapping, kind: b.kind, offset: sourceOffset - start, fromRaw: true)
            }
            if sourceOffset <= end || index == b.mappings.count - 1 {
                return mapping.logical.location + min(mapping.logical.length, max(0, sourceOffset - start))
            }
        }
        return b.range.location + min(b.range.length, max(0, sourceOffset - source.utf16(b.source.lowerBound)))
    }
    public func sourcePosition(_ logical: Int) -> Int {
        guard !blocks.isEmpty else { return 0 }
        let b = blocks[block(at: logical)]
        if !b.mappings.isEmpty {
            let m = b.mappings[b.mappings.floorIndex(logical) { $0.logical.location }]
            if logical >= m.logical.location && logical <= NSMaxRange(m.logical) {
                if m.needsReplay {
                    return source.utf16(m.bytes.lowerBound)
                        + replay(m, kind: b.kind, offset: logical - m.logical.location, fromRaw: false)
                }
                return min(
                    source.utf16(m.bytes.upperBound),
                    source.utf16(m.bytes.lowerBound) + logical - m.logical.location)
            }
        }
        return min(
            source.utf16(b.source.upperBound),
            source.utf16(b.source.lowerBound) + max(0, logical - b.range.location))
    }
    public func anchor(_ pos: Int, y: Double = 0) -> Anchor? {
        guard !blocks.isEmpty else { return nil }
        let requested = min(max(0, pos), body.length)
        let range = body.rangeOfComposedCharacterSequences(
            for: NSRange(location: requested, length: min(42, body.length - requested)))
        let start = range.location
        let index = block(at: start)
        let b = blocks[index]
        var path = [String]()
        var sectionStart: Int?
        if let first = headings.first, first.block <= index {
            var h = headings.floorIndex(index) { $0.block }
            sectionStart = blocks[headings[h].block].range.location
            while h >= 0 {
                path.append(headings[h].id)
                h = Int(parents[h])
            }
        }
        return Anchor(
            headings: path, fingerprint: b.fingerprint, offset: start - b.range.location,
            context: body.substring(with: range),
            before: index > 0 ? blocks[index - 1].fingerprint : nil,
            after: index + 1 < blocks.count ? blocks[index + 1].fingerprint : nil,
            progress: Double(start) / Double(max(1, body.length)), y: y, digest: source.digest, position: start,
            edges: anchorIndex?.edges(body, at: start, sectionStart: sectionStart),
            earlier: index >= 2 ? blocks[index - 2].fingerprint : nil,
            later: index + 2 < blocks.count ? blocks[index + 2].fingerprint : nil,
            blockRegion: anchorIndex == nil ? nil : RegionalAnchor.block(source, at: b.source.lowerBound),
            bodyRegion: anchorIndex != nil && b.range.length >= 1024 ? RegionalAnchor.local(body, at: start) : nil)
    }
    public func restore(_ a: Anchor?) -> Int {
        guard let a, !blocks.isEmpty else { return 0 }
        let p = resolve(a)
        guard p > 0, p < body.length else { return p }
        return body.rangeOfComposedCharacterSequence(at: p).location
    }
    func relocatedBlock(_ a: Anchor) -> Block? {
        guard !blocks.isEmpty, a.blockRegion != nil else { return nil }
        // Few blocks, even in very large files, is common for long listings.
        // A single unchanged block needs no regional scan.
        if blocks.count <= 512 {
            var matches = blocks.lazy.filter { $0.fingerprint == a.fingerprint }.makeIterator()
            guard let first = matches.next() else { return nil }
            if matches.next() == nil, (0...first.range.length).contains(a.offset) { return first }
        }
        guard let byte = a.blockRegion?.blockByte(in: source) else { return nil }
        let b = blocks[blocks.floorIndex(byte) { $0.source.lowerBound }]
        guard b.source.lowerBound == byte, b.fingerprint == a.fingerprint,
            (0...b.range.length).contains(a.offset) else { return nil }
        return b
    }
    // Use the same nearest-heading semantics as heading(at:). Resolve
    // the ID once instead of doing a binary search for each repeated row.
    func sectionBlocks(_ a: Anchor) -> Range<Int>? {
        guard let id = a.headings.first, let position = primaryTargets[id], !headings.isEmpty else { return nil }
        let h = headings.floorIndex(block(at: position)) { $0.block }
        guard headings[h].id == id else { return nil }
        let end = h + 1 < headings.count ? headings[h + 1].block : blocks.count
        return headings[h].block..<end
    }

    private func resolve(_ a: Anchor) -> Int {
        if let p = a.position, p >= 0, p <= body.length, a.digest == source.digest,
            a.edges == nil || a.edges?.length == body.length
        {
            let b = blocks[block(at: p)]
            if b.fingerprint == a.fingerprint && p - b.range.location == a.offset { return p }
        }
        if let edges = a.edges, let p = a.position,
            let matched = anchorIndex?.match(edges, at: p, in: body)
        {
            return matched
        }
        if let b = relocatedBlock(a) { return b.range.location + a.offset }
        if let match = a.bodyRegion?.localPosition(in: body, original: a.edges?.length) { return match }
        let section = sectionBlocks(a) ?? 0..<0
        if !section.isEmpty, let edges = a.edges, let p = a.position,
            let candidate = anchorIndex?.matchSection(
                edges, at: p, start: blocks[section.lowerBound].range.location, in: body)
        {
            return candidate
        }
        return blocks.withBlocks { fallback(a, in: $0, section: section) }
    }

    private func fallback(_ a: Anchor, in blocks: UnsafeBufferPointer<Block>, section: Range<Int>) -> Int {
        let near = Int(min(1, max(0, a.progress)) * Double(body.length))
        let scale = body.length + 1
        var best: Int?
        var bestScore = Int.min
        var replacement: Int?
        var neighbor: Int?
        var neighborScore = Int.min
        for i in blocks.indices {
            let previous = i > 0 && blocks[i - 1].fingerprint == a.before
            let next = i + 1 < blocks.count && blocks[i + 1].fingerprint == a.after
            if blocks[i].fingerprint == a.fingerprint {
                let delta = abs(blocks[i].range.location + min(max(0, a.offset), blocks[i].range.length) - near)
                let sameSection = section.contains(i)
                let earlier = i >= 2 && blocks[i - 2].fingerprint == a.earlier
                let later = i + 2 < blocks.count && blocks[i + 2].fingerprint == a.later
                let immediate = (previous ? 1 : 0) + (next ? 1 : 0)
                let outside = (earlier ? 1 : 0) + (later ? 1 : 0)
                let weight = immediate + outside + (earlier && later ? 1 : 0) + (sameSection ? 2 : 0)
                let score = weight * scale - delta
                if score > bestScore {
                    bestScore = score
                    best = i
                }
            } else if previous && next {
                if replacement == nil
                    || abs(blocks[i].range.location - near) < abs(blocks[replacement!].range.location - near)
                {
                    replacement = i
                }
            }
            if blocks[i].fingerprint == a.before || blocks[i].fingerprint == a.after {
                let successor = blocks[i].fingerprint == a.after
                let paired = successor && previous
                let sameSection = section.contains(i)
                let weight = (paired ? 4 : 0) + (sameSection ? 2 : 0) + (successor ? 1 : 0)
                let score = weight * scale - abs(blocks[i].range.location - near)
                if score > neighborScore {
                    neighbor = blocks[i].range.location
                    neighborScore = score
                }
            }
        }
        if let best {
            let r = blocks[best].range
            return r.location + min(max(0, a.offset), r.length)
        }
        // A changed paragraph between surviving neighbors is stronger
        // evidence than boilerplate repeated elsewhere in the document.
        if let replacement {
            let r = blocks[replacement].range
            if !a.context.isEmpty {
                let extent = min(body.length - r.location, r.length + a.context.utf16.count)
                let match = body.range(
                    of: a.context, options: .literal, range: NSRange(location: r.location, length: extent))
                if match.location < NSMaxRange(r) { return match.location }
            }
            return r.location
        }
        if let neighbor, neighborScore >= 4 * (body.length + 1) { return neighbor }
        if !a.context.isEmpty {
            let match = body.range(of: a.context, options: .literal)
            if match.location != NSNotFound { return match.location }
        }
        if let neighbor { return neighbor }
        for h in a.headings { if let p = primaryTargets[h] { return p } }
        return min(near, body.length)
    }
    // Bound synchronous extraction before allocating a string. A single
    // selected placeholder can expand to megabytes of TeX or Mermaid.
    public func needsBackgroundCopy(_ range: NSRange, sourceMode: Bool) -> Bool {
        let budget = 256 * 1024
        // At most three UTF-8 bytes per UTF-16 code unit, including surrogate pairs.
        if range.length > budget / 3 { return true }
        guard !sourceMode, range.length > 0, !objects.isEmpty else { return false }
        var remaining = budget - range.length * 3
        let first = objects.floorIndex(range.location) { $0.0.location }
        for i in first..<objects.count {
            let (object, text) = objects[i]
            if object.location >= NSMaxRange(range) { break }
            if NSMaxRange(object) <= range.location { continue }
            if i - first >= 64 { return true }
            remaining -= text.utf8.count
            if remaining < 0 { return true }
        }
        return false
    }
    public func copy(_ selection: NSRange? = nil) -> String {
        let r = NSIntersectionRange(
            selection ?? NSRange(location: 0, length: body.length), NSRange(location: 0, length: body.length))
        guard r.length > 0 else { return "" }
        var p = r.location
        var result = ""
        let first = objects.floorIndex(r.location) { $0.0.location }
        for (obj, text) in objects.dropFirst(first) {
            if obj.location >= NSMaxRange(r) { break }
            if NSMaxRange(obj) <= r.location { continue }
            if obj.location > p { result += body.substring(with: NSRange(location: p, length: obj.location - p)) }
            result += text
            p = NSMaxRange(obj)
        }
        if p < NSMaxRange(r) { result += body.substring(with: NSRange(location: p, length: NSMaxRange(r) - p)) }
        return result
    }
}
