// Deliberately narrow experiment for independent paragraphs. Compare the
// complete output and the real cost of all validation and index rebuilding.
import Foundation

func changedPlainText(_ previous: Snapshot, _ source: Source) throws -> Snapshot? {
    guard !source.prefersWorker, source.url == previous.source.url, previous.metadata == nil,
          previous.objects.isEmpty, previous.headings.isEmpty, previous.targetCount == 0,
          previous.imageFallbacks.isEmpty, previous.source.size <= source.size else { return nil }
    var old = previous.source.text
    var next = source.text
    return try next.withUTF8 { fresh in
        try old.withUTF8 { prior in
            // The old and new text must both consist of plain ASCII paragraphs
            // separated by exactly one blank line. No Markdown control bytes.
            func plain(_ c: UInt8) -> Bool {
                (65...90).contains(c) || (97...122).contains(c) || (48...57).contains(c)
            }
            guard fresh.count >= prior.count, !prior.isEmpty, plain(prior[0]), plain(prior[prior.count-1]),
                  !fresh.isEmpty, plain(fresh[0]), plain(fresh[fresh.count-1]) else { return nil }
            var first = 0
            while first < prior.count, fresh[first] == prior[first] { first += 1 }
            guard first > 1 else { return nil }
            var start = first
            while start > 0 && fresh[start - 1] != 10 { start -= 1 }
            if first == prior.count {
                guard fresh.count >= first + 3 && fresh[first] == 10 && fresh[first+1] == 10 else { return nil }
                start = first + 2
            }
            // Even an unchanged prefix may contain a global reference. Check it
            // before reusing the old snapshot, including both sides of the cut.
            func valid(_ bytes: UnsafeBufferPointer<UInt8>) -> Bool {
                var i = 0
                while i < bytes.count {
                    if bytes[i] == 10 {
                        guard i > 0, i + 2 < bytes.count, bytes[i+1] == 10,
                            plain(bytes[i-1]), plain(bytes[i+2]) else { return false }
                        i += 2
                    } else {
                        guard bytes[i] == 32 || plain(bytes[i]) else { return false }
                        i += 1
                    }
                }
                return true
            }
            guard valid(prior), valid(fresh), start > 0, start < fresh.count else { return nil }
            let index = previous.blocks.firstIndex { $0.source.lowerBound >= start } ?? previous.blocks.count
            guard index > 0, previous.blocks[index - 1].source.upperBound + 2 == start else { return nil }
            let builder = Builder(source, try Protection(source), false, { false })
            builder.blocks = Array(previous.blocks.prefix(index))
            let end = NSMaxRange(previous.blocks[index-1].range)
            builder.add(previous.body.substring(to: end))
            // Find a byte-identical suffix at an old and new paragraph
            // boundary. In this ASCII-only experiment the logical and byte
            // shifts are identical for an edit within a single paragraph.
            var pos = start
            let delta = fresh.count - prior.count
            var tail = prior.count
            while tail > start && prior[tail-1] == fresh[tail-1+delta] { tail -= 1 }
            let suffix = previous.blocks.firstIndex { block in
                block.source.lowerBound >= tail && block.source.lowerBound > start
            } ?? previous.blocks.count
            let stopAt = suffix < previous.blocks.count ? previous.blocks[suffix].source.lowerBound + delta : fresh.count
            while pos < stopAt {
                guard builder.blocks.count < builder.blockLimit else { throw Failure.complexity }
                var stop = pos
                while stop < fresh.count && fresh[stop] != 10 { stop += 1 }
                builder.begin()
                builder.mappedText(String(decoding: fresh[pos..<stop], as: UTF8.self), bytes: pos..<stop)
                builder.end(.paragraph, bytes: pos..<stop)
                pos = stop + 2
            }
            if suffix < previous.blocks.count {
                guard pos == stopAt, builder.blocks.count == suffix,
                    builder.count + 1 == previous.blocks[suffix].range.location + delta else { return nil }
                builder.add("\n")
                builder.add(previous.body.substring(from: previous.blocks[suffix].range.location))
                func shifted(_ r: NSRange) -> NSRange { NSRange(location: r.location + delta, length: r.length) }
                func moved(_ r: Range<Int>) -> Range<Int> { (r.lowerBound + delta)..<(r.upperBound + delta) }
                for block in previous.blocks.dropFirst(suffix) {
                    guard block.spans.isEmpty, block.folds.isEmpty else { return nil }
                    let maps = block.mappings.map {
                        Mapping(bytes: moved($0.bytes), logical: shifted($0.logical), replay: $0.needsReplay)
                    }
                    builder.blocks.append(Block(range: shifted(block.range), source: moved(block.source), kind: .paragraph,
                        spans: [], folds: [], mappings: maps, fingerprint: block.fingerprint, spanGroups: []))
                }
            }
            let snapshot = builder.result(indexAnchors: true)
            try Source.checkClusters(snapshot.body, cancelled: { false })
            return snapshot
        }
    }
}

func incrementalTrial() throws {
    let path = URL(fileURLWithPath: "/plain.md")
    let text = (0..<8400).map { "Sample paragraph with ordinary text number \($0)" }.joined(separator: "\n\n")
    let source = try Source(Data(text.utf8), url: path)
    let base = try MarkdownAdapter.parse(source)
    func serialized(_ snapshot: Snapshot) throws -> Data {
        let packet = try SnapshotPacket()
        try packet.encode(snapshot)
        var buffer = Data()
        packet.send { buffer.append(contentsOf: $0) }
        return buffer
    }
    for (kind, value) in [("append", text + "\n\nNew paragraph"), ("edit", text.replacingOccurrences(of: "number 4200", with: "number forty"))] {
        let updated = try Source(Data(value.utf8), url: path)
        let reference = try serialized(MarkdownAdapter.parse(updated))
        for r in 0..<30 {
            for v in (r % 2 == 0 ? [false, true] : [true, false]) {
                try autoreleasepool {
                    let start = tick()
                    let doc = try v ? changedPlainText(base, updated)! : MarkdownAdapter.parse(updated)
                    let total = ms(start)
                    let output = try serialized(doc)
                    precondition(output == reference)
                    try emit(["sample": kind, "version": v ? "incremental" : "full", "total": total, "iteration": r])
                }
            }
        }
    }
    for suffix in ["\n\n[link]: dest", "\n\n# Header", "\n\n- item", "b", "\n\n$x$", "\n\n    code"] {
        let attempt = try changedPlainText(base, Source(Data((text + suffix).utf8), url: path))
        precondition(attempt == nil)
    }
}
