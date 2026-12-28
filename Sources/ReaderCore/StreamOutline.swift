import Foundation
import Markdown

/// The block of a streaming heading is its absolute source byte. Store the
/// actual slice as well: cuts can move backwards to a paragraph boundary.
package struct StreamOutline {
    package private(set) var headings = [Heading]()
    package private(set) var pages = [Int]()
    package init() {}

    package mutating func append(_ batch: Self) {
        headings += batch.headings
        pages += batch.pages
    }

    package static func scan(_ url: URL, stamp: Stamp, cache: URL? = nil, cancelled: () -> Bool,
                             deliver: (StreamOutline) -> Void) throws {
        if cancelled() { throw CancellationError() }
        guard Stamp(url) == stamp else { throw Failure.unstable }
        if let cache, let restored = try? restore(url, stamp: stamp, cache: cache, cancelled: cancelled) {
            deliver(restored)
            return
        }
        var scanner = Scanner()
        var positions = [Position]()
        var last = 0.0
        try PreviewSlice.scan(url, matching: stamp, cancelled: cancelled) { slice in
            if slice.index == 0 && slice.raw.hasPrefix("---") {
                // Use the ordinary reader's YAML validation. A leading rule
                // without a valid closing delimiter must not hide headings.
                var prefix = slice.raw
                var i = 1
                while i < slice.count && prefix.utf16.count <= 65536 {
                    prefix += try PreviewSlice.read(url, index: i, matching: stamp, cancelled: cancelled).raw
                    i += 1
                }
                if let source = try? Source(Data(prefix.utf8), url: url),
                   let header = Protection.frontMatter(source, length: prefix.utf16.count) {
                    scanner.skipUntil = slice.bytes.count - slice.raw.utf8.count
                        + (prefix as NSString).substring(with: header).utf8.count
                }
            }
            scanner.consume(slice)
            if cache != nil && positions.count <= cacheLimit { positions += scanner.positions }
            scanner.positions.removeAll(keepingCapacity: true)
            let now = ProcessInfo.processInfo.systemUptime
            if !scanner.batch.headings.isEmpty, now - last >= 0.25 {
                deliver(scanner.batch)
                scanner.batch = Self()
                last = now
            }
        }
        if !scanner.batch.headings.isEmpty { deliver(scanner.batch) }
        if let cache, !cancelled(), positions.count <= cacheLimit {
            try? FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
            try? JSONEncoder().encode(Cache(key: key(stamp), positions: positions)).write(to: file(in: cache, stamp: stamp), options: .atomic)
        }
    }

    private struct Scanner {
        var batch = StreamOutline()
        var fence: (marker: UInt8, count: Int)?
        var comment = false
        var skipUntil = 0
        var positions = [Position]()
        var continuation = false
        var previous: (text: ArraySlice<UInt8>, byte: Int, start: Int, page: Int)?
        typealias Line = ArraySlice<UInt8>

        mutating func consume(_ slice: PreviewSlice) {
            let skip = slice.bytes.count - slice.raw.utf8.count
            let bytes = Array(slice.raw.utf8)
            var start = 0
            while start < bytes.count {
                var end = start
                while end < bytes.count && bytes[end] != 10 && bytes[end] != 13 { end += 1 }
                if !continuation {
                    line(bytes[start..<end], byte: slice.range.lowerBound + skip + start, page: slice.index)
                }
                continuation = end == bytes.count
                if end + 1 < bytes.count && bytes[end] == 13 && bytes[end + 1] == 10 { end += 1 }
                start = end + 1
            }
        }

        mutating func add(_ text: Line, level: Int, byte: Int, start: Int, page: Int) {
            let entry = Position(byte: byte, page: page, level: level, skip: text.startIndex - start, size: text.count)
            positions.append(entry)
            batch.add(entry, text: text)
        }

        mutating func line(_ bytes: Line, byte: Int, page: Int) {
            guard byte >= skipUntil else { return }
            let prior = previous
            previous = nil
            var text = bytes
            while text.last == 32 || text.last == 9 { text.removeLast() }
            for _ in 0..<3 where text.first == 32 { text.removeFirst() }
            if fence == nil && (comment || text.starts(with: "<!--".utf8)) {
                comment = !String(decoding: text, as: UTF8.self).contains("-->")
                return
            }
            guard let marker = text.first, marker != 32, marker != 9 else { return }
            let count = text.prefix { $0 == marker }.count
            let rest = text.dropFirst(count)
            if let fence {
                if marker == fence.marker && count >= fence.count && rest.isEmpty { self.fence = nil }
                return
            }
            if (marker == 96 || marker == 126) && count >= 3 && (marker != 96 || !rest.contains(96)) {
                fence = (marker, count)
            } else if marker == 35, count <= 6, rest.isEmpty || rest.first == 32 || rest.first == 9 {
                var title = rest
                while title.last == 35 { title.removeLast() }
                if title.last != 32 && title.last != 9 { title = rest }
                while title.last == 32 || title.last == 9 { title.removeLast() }
                add(title.drop { $0 == 32 || $0 == 9 }, level: count, byte: byte, start: bytes.startIndex, page: page)
            } else if (marker == 45 || marker == 61) && rest.isEmpty, let prior {
                add(prior.text, level: marker == 61 ? 1 : 2, byte: prior.byte, start: prior.start, page: prior.page)
            } else {
                previous = (text, byte, bytes.startIndex, page)
            }
        }
    }

    private mutating func add(_ position: Position, text: ArraySlice<UInt8>) {
        var title = String(decoding: text.prefix(1024), as: UTF8.self)
        if text.count > 1024 {
            title += "…"
        } else if title.utf8.contains(where: { "*_[<&~`\\".utf8.contains($0) }) {
            let doc = Markdown.Document(parsing: "# " + title, options: [.disableSmartOpts])
            if let heading = doc.child(at: 0) as? Markdown.Heading { title = heading.plainText }
        }
        headings.append(Heading(id: "stream-\(position.byte)", title: title, level: position.level, block: position.byte))
        pages.append(position.page)
    }

    // Cache only offsets, not titles, paths or document contents. Bound both
    // disk use and the number of random reads before preferring a fresh scan.
    private struct Position: Codable {
        let byte, page, level, skip, size: Int
    }
    private static let cacheLimit = 8192
    private struct Cache: Codable {
        let key: String
        let positions: [Position]
    }
    private static func key(_ stamp: Stamp) -> String {
        "\(stamp.device)-\(stamp.id)-\(stamp.size)-\(stamp.sec)-\(stamp.nano)-\(stamp.changeSec)-\(stamp.changeNano)"
    }
    private static func file(in directory: URL, stamp: Stamp) -> URL {
        let slot = stamp.id % 16
        return directory.appendingPathComponent("v1-\(slot).json")
    }
    private static func restore(_ url: URL, stamp: Stamp, cache: URL,
                                cancelled: () -> Bool) throws -> StreamOutline? {
        let path = file(in: cache, stamp: stamp)
        guard let size = Stamp(path)?.size, size < 1 << 20 else { return nil }
        let saved = try JSONDecoder().decode(Cache.self, from: Data(contentsOf: path))
        guard saved.key == key(stamp) else { return nil }
        let entries = saved.positions
        guard entries.count <= cacheLimit else { return nil }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        var result = StreamOutline()
        let total = Int(stamp.size)
        var previous = -1
        for entry in entries {
            if cancelled() { throw CancellationError() }
            guard entry.byte > previous, entry.byte < total, (1...6).contains(entry.level),
                  (0..<PreviewSlice.sliceCount(bytes: total)).contains(entry.page),
                  (0...min(PreviewSlice.strideBytes * 2, total - entry.byte)).contains(entry.skip),
                  (0...min(PreviewSlice.strideBytes * 2, total - entry.byte - entry.skip)).contains(entry.size)
            else { return nil }
            previous = entry.byte
            try file.seek(toOffset: UInt64(entry.byte + entry.skip))
            let n = min(1025, entry.size)
            let data = try file.read(upToCount: n) ?? Data()
            guard data.count == n else { return nil }
            result.add(entry, text: Array(data)[...])
        }
        guard !cancelled(), Stamp(url) == stamp else { return nil }
        return result
    }
}
