// Standalone probes. None of these experimental paths are linked into the reader.
import Foundation
import CryptoKit

struct NegativeCache {
    struct Entry {
        let stamp: Stamp
        let digest: Data
        let text: NSString
        let cost: Int
    }

    // Scope is one folder, fixed reading mode, language, parser build and
    // preserveBreaks=false. Pin a bounded subset to avoid sequential churn.
    let budget: Int
    private(set) var cost = 0
    private var entries = [URL: Entry]()
    init(budget: Int) { self.budget = budget }

    mutating func scan(_ root: URL, query: String, exact: Bool) throws {
        let start = tick()
        var hits = 0, skipped = 0, reused = 0
        var hash = SHA256()
        try Tree.walkDocuments(root, hidden: false, cancelled: { false }, skipped: { skipped += 1 }) { url in
            let cached = entries[url]
            let revision = try FileReader.readRevision(url, matching: cached?.digest)
            if let cached {
                if revision.source == nil, cached.stamp == revision.stamp {
                    if Search.matches(in: cached.text, query: query, exactCase: exact).isEmpty {
                        reused += 1
                        return true
                    }
                } else {
                    cost -= cached.cost
                    entries.removeValue(forKey: url)
                }
            }
            // Hits always need the original section/table labels. Revalidate
            // before rebuilding a candidate that was only stored as text.
            let source = try revision.source ?? FileReader.read(url)
            let doc = try MarkdownAdapter.parse(source, preserveBreaks: false, compact: true, indexAnchors: false)
            if budget > 0, entries[url] == nil, doc.objects.isEmpty, doc.imageFallbacks.isEmpty {
                let bytes = doc.body.length * 2 + url.path.utf8.count + 512
                if cost + bytes <= budget {
                    entries[url] = Entry(stamp: revision.stamp, digest: source.digest, text: doc.body, cost: bytes)
                    cost += bytes
                }
            }
            let coordinates = ReadingCoordinates(doc, source: false)
            let found = coordinates.matches(query: query, language: .english, exactCase: exact)
            for range in found.prefix(10000 - hits) {
                guard let e = coordinates.excerpt(for: range, language: .english) else { preconditionFailure() }
                hash.update(data: doc.source.digest)
                hash.update(data: try JSONEncoder().encode([url.lastPathComponent, NSStringFromRange(range),
                                                            e.section, e.before, e.match, e.after]))
                hits += 1
            }
            return hits < 10000
        }
        try emit(["query": query, "total": ms(start), "hits": hits, "skipped": skipped, "reused": reused,
                  "cost": cost, "peakMiB": footprint(), "ordered": Data(hash.finalize()).base64EncodedString()])
    }
}

// Offline only. Compare predictions with the full path even on a predicted miss.
func observe(_ folder: URL, queries: [String]) throws {
    var stats = queries.map { _ in [Double](repeating: 0, count: 8) }
    try Tree.walkDocuments(folder, hidden: false, cancelled: { false }, skipped: { preconditionFailure() }) { url in
        let source = try FileReader.read(url)
        let start = tick()
        let doc = try MarkdownAdapter.parse(source, preserveBreaks: false)
        let elapsed = ms(start)
        let coordinates = ReadingCoordinates(doc, source: false)
        for (index, query) in queries.enumerated() {
            let expected = coordinates.matches(query: query, language: .english, exactCase: true)
            let needle = Array(query.utf8)
            let before = tick()
            var position = 0
            for c in source.text.utf8 where c == needle[position] {
                position += 1
                if position == needle.count { break }
            }
            stats[index][0] += ms(before)
            stats[index][1] += 1
            stats[index][2] += Double(source.size)
            stats[index][3] += Double(expected.count)
            if position != needle.count {
                stats[index][4] += 1
                stats[index][5] += Double(source.size)
                stats[index][6] += expected.isEmpty ? 0 : 1
                stats[index][7] += elapsed
            }
        }
        return true
    }
    for (i, query) in queries.enumerated() {
        let s = stats[i]
        try emit(["query": query, "filterMs": s[0], "totalFiles": s[1], "totalBytes": s[2], "hits": s[3],
                  "excluded": s[4], "excludedBytes": s[5], "falseNegatives": s[6], "parseUpperMs": s[7]])
    }
}

func costs(_ url: URL, rounds: Int) throws {
    let file = try Data(contentsOf: url)
    for i in 0..<rounds {
        try autoreleasepool {
            var values = [String: Any]()
            func time<T>(_ key: String, _ work: () throws -> T) rethrows -> T {
                let start = tick()
                let result = try work()
                values[key] = ms(start)
                return result
            }
            let source = try time("source") { try Source(file, url: url) }
            let reused = try time("reindex") {
                try Source(file, url: url, digest: Data(SHA256.hash(data: file)), reuse: source.index)
            }
            precondition(reused.prefersWorker == source.prefersWorker && reused.lineLengthBound == source.lineLengthBound
                         && reused.lineBytes.elementsEqual(source.lineBytes) && reused.lineOffsets.elementsEqual(source.lineOffsets))
            let doc = try time("model") { try MarkdownAdapter.parse(source) }
            let index = time("anchorIndex") { AnchorIndex(doc.body) }
            withExtendedLifetime(index) {}
            let pos = doc.body.length / 2
            let anchor = time("capture") { doc.anchor(pos) }
            let same = try time("unchanged") { try FileReader.readRevision(url, matching: source.digest) }
            precondition(same.source == nil)
            let twin = time("peer") { doc.independentRevision(at: url, matching: source.digest)! }
            precondition(twin.restore(anchor) == doc.restore(anchor))
            let packet = try SnapshotPacket()
            try time("encode") { try packet.encode(doc) }
            let decoded = try time("decode") { try packet.decode(source) }
            precondition(time("restore") { decoded.restore(anchor) } == doc.restore(anchor))
            let packed = time("pack") { PackedSnapshot(doc, cancelled: { false }) }
            if let packed {
                let restored = time("unpack") { packed.restore(reused, cancelled: { false })! }
                precondition(restored.restore(anchor) == doc.restore(anchor))
            }
            values["sample"] = url.deletingPathExtension().lastPathComponent
            values["indexBytes"] = source.index.cost
            values["iteration"] = i
            try emit(values)
        }
    }
}

func experiments(_ action: String, url: URL, args: [String]) throws {
    switch action {
    case "costs": try costs(url, rounds: Int(args[3])!)
    case "observe": try observe(url, queries: Array(args.dropFirst(3)))
    case "cache":
        var cache = NegativeCache(budget: Int(args[3])! << 20)
        for query in args.dropFirst(4) { try cache.scan(url, query: query, exact: true) }
    default: fatalError()
    }
}

// Measure queue delay separately from the real scan and UI publication.
func scheduleTrial() throws {
    let lane = WorkLane(limit: 1, qos: .utility)
    for i in 0..<30 {
        for confirm in i.isMultiple(of: 2) ? [true, false] : [false, true] {
            let op = BlockOperation {}
            let start = tick()
            let ticket = lane.schedule(op, after: 0.14)
            if confirm {
                ticket.submitNow()
                ticket.submitNow()
            }
            while !op.isFinished {
                precondition(ms(start) < 2000)
                RunLoop.current.run(until: Date().addingTimeInterval(0.001))
            }
            try emit(["sample": "folder", "version": confirm ? "confirm" : "delayed", "total": ms(start)])
        }
    }
}
