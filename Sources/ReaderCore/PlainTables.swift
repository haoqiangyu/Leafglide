import Foundation
import Markdown

// Omit runs of plain rows from the temporary AST only. Preserve headers, the
// dividers and every styled row. Reinsert original rows during conversion.
struct PlainTable {
    struct Run {
        let before: Int  // number of retained body rows before this run
        let lines: Range<Int>  // original source, not the protected text
    }
    let runs: [Run]
    let columns: Int
    let retained: Int
    let originalEnd: Int
    var count: Int { runs.reduce(0) { $0 + $1.lines.count } }
}

extension Protection {
    mutating func compactBlocks(_ source: Source) {
        guard uncompressedLength == nil, starts.count > 16, source.size >= 256 * 1024 else { return }
        var input = text
        input.withUTF8 { compact($0, source) }
    }
    private mutating func compact(_ bytes: UnsafeBufferPointer<UInt8>, _ source: Source) {
        let offsets = starts
        func end(_ line: Int) -> Int {
            let next = line + 1 < offsets.count ? offsets[line + 1] - 1 : bytes.count
            return next > offsets[line] && bytes[next - 1] == 13 ? next - 1 : next
        }
        func blank(_ line: Int) -> Bool {
            line < 0 || line >= offsets.count || offsets[line] == end(line)
        }
        // Exclude obvious literal contexts before considering their contents
        // for compaction. These are only exclusions. The AST still has to
        // confirm each retained paragraph and table, even in ambiguous HTML.
        func skipLiteral(_ line: Int) -> Int? {
            let start = offsets[line]
            let limit = end(line)
            guard limit - start >= 3 else { return nil }
            var i = start
            while i < limit && i - start < 3 && bytes[i] == 32 { i += 1 }
            guard limit - i >= 3 else { return nil }
            let c = bytes[i]
            if c == 96 || c == 126 {
                var j = i + 1
                while j < limit && bytes[j] == c { j += 1 }
                let count = j - i
                guard count >= 3, c != 96 || !bytes[j..<limit].contains(c) else { return nil }
                for next in (line + 1)..<offsets.count {
                    let stop = end(next)
                    var cursor = offsets[next]
                    while cursor < stop && cursor - offsets[next] < 3 && bytes[cursor] == 32 { cursor += 1 }
                    guard stop - cursor >= count, bytes[cursor] == c else { continue }
                    let from = cursor
                    while cursor < stop && bytes[cursor] == c { cursor += 1 }
                    if cursor - from >= count && bytes[cursor..<stop].allSatisfy({ $0 == 32 || $0 == 9 }) {
                        return next
                    }
                }
                return offsets.count - 1
            }
            guard c == 60 else { return nil }
            let opener = bytes[i..<limit]
            let closer: [UInt8]
            if opener.starts(with: "<!--".utf8) {
                closer = Array("-->".utf8)
            } else if opener.starts(with: "<![CDATA[".utf8) {
                closer = Array("]]>".utf8)
            } else if opener.starts(with: "<?".utf8) {
                closer = Array("?>".utf8)
            } else {
                guard opener.count <= 4096, bytes[limit - 1] == 62 else { return nil }
                let tag = EmbeddedHTML(String(decoding: opener, as: UTF8.self)).name
                switch tag {
                case "pre", "textarea", "script", "style": break
                default: return nil
                }
                closer = Array(("</" + tag + ">").utf8)
            }
            for next in line..<offsets.count {
                let stop = end(next)
                for pos in offsets[next]..<stop where bytes[pos] == closer[0] && stop - pos >= closer.count {
                    if closer.indices.allSatisfy({ (bytes[pos + $0] | 32) == closer[$0] }) {
                        return next
                    }
                }
            }
            return offsets.count - 1
        }

        func columns(_ line: Int, divider: Bool = false) -> (count: Int, plain: Bool) {
            let begin = offsets[line]
            let stop = end(line)
            guard stop - begin >= 3 else { return (0, false) }
            let bordered = bytes[begin] == 124
            guard bordered == (bytes[stop - 1] == 124) else { return (0, false) }
            var n = 0
            var previous = bordered ? begin : begin - 1
            var plain = true
            if !bordered && !divider {
                // A row without edge bars must not start an independent block.
                switch bytes[begin] {
                case 48...57, 65...90, 97...122: break
                default: plain = false
                }
            }
            for i in (previous + 1)..<(bordered ? stop : stop + 1) {
                let c = i == stop ? 124 : bytes[i]
                if !bordered && n == 0 && (c == 46 || c == 41) { plain = false }
                if c == 124 {
                    if i == previous + 1 { plain = false }
                    n += 1
                    previous = i
                } else if divider {
                    if c != 45 && c != 58 && c != 32 { return (0, false) }
                } else {
                    switch c {
                    case 0...31, 38, 36, 42, 60, 91...96, 126: plain = false
                    default: break
                    }
                }
            }
            // A math or note token may contain no Markdown punctuation.
            if plain, let first = changes.first, first.start < stop {
                let change = changes[changes.floorIndex(stop - 1) { $0.start }]
                if change.end > begin { plain = false }
            }
            return (!bordered && n < 2 ? 0 : n, plain)
        }
        func paragraph(_ line: Int) -> Bool {
            guard line + 2 < offsets.count, blank(line + 1) else { return false }
            let a = offsets[line]
            let b = end(line)
            guard b > a, decodedLines[a] == nil else { return false }
            if let first = changes.first, first.start < b {
                let change = changes[changes.floorIndex(b - 1) { $0.start }]
                if change.end > a { return false }
            }
            return Self.plainParagraph(bytes, a..<b)
        }

        var groups = [Int: Range<Int>]()
        var skippedParagraphs = 0
        var omitted = 0
        var line = 0
        var slices = [(range: Range<Int>, prose: Bool)]()
        var tables = [Int: PlainTable]()
        while line + 2 < offsets.count {
            defer { line += 1 }
            guard !blank(line) else { continue }
            if let last = skipLiteral(line) {
                line = last
                continue
            }
            guard blank(line - 1) else { continue }
            // Keep the first paragraph as a witness. A matching top-level
            // Text node is required before restoring any of its neighbours.
            if paragraph(line) {
                var next = line + 2
                while paragraph(next) { next += 2 }
                defer { line = next - 1 }
                guard next - line >= 8 else { continue }
                let a = line + 2
                let offset = originalOffset(offsets[a])
                let raw = source.lineBytes.floorIndex(offset)
                let limit = raw + next - a
                guard limit < source.lineBytes.count, source.lineBytes[raw] == offset,
                    source.lineBytes[limit] == originalOffset(offsets[next])
                else { continue }
                groups[line - omitted + 1] = raw..<limit
                slices.append((a..<next, true))
                skippedParagraphs += (next - a) / 2
                omitted += next - a
                continue
            }
            let count = columns(line + 1, divider: true).count
            guard count > 0, count <= 128, columns(line).count == count else { continue }
            var next = line + 2
            var start = next
            var skipped = 0
            var runs = [PlainTable.Run]()
            func finish(_ until: Int) {
                guard until > start else { return }
                let offset = originalOffset(offsets[start])
                let raw = source.lineBytes.floorIndex(offset)
                let length = until - start
                guard raw + length < source.lineBytes.count, source.lineBytes[raw] == offset,
                    source.lineBytes[raw + length] == originalOffset(offsets[until])
                else { return }
                runs.append(.init(before: start - line - 2 - skipped, lines: raw..<(raw + length)))
                skipped += length
            }
            while next < offsets.count {
                let row = columns(next)
                guard row.count == count else { break }
                if !row.plain {
                    finish(next)
                    start = next + 1
                }
                next += 1
            }
            guard next > line + 2, blank(next) else { continue }
            // A final line without a newline has no following offset.
            finish(min(next, offsets.count - 1))
            guard skipped > 0 else { continue }
            tables[offsets[line]] = PlainTable(
                runs: runs, columns: count, retained: next - line - 2 - skipped,
                originalEnd: originalOffset(end(next - 1)))
            var first = line + 2
            for run in runs {
                let a = first + run.before
                slices.append((a..<(a + run.lines.count), false))
                first += run.lines.count
            }
            omitted += skipped
            line = next - 1
        }
        // A few paragraphs surrounded by thousands of table rows do
        // not justify a whole-document reference scan and AST validation.
        // Also keep the original text if cmark's expansion budget for
        // reference definitions could depend on its unabridged size.
        let hasReferences = (skippedParagraphs >= 250 || !tables.isEmpty)
            && text.containsByte(93) && Self.mayDefineReference(bytes)
        let prose = skippedParagraphs >= 250 && !hasReferences
        if !prose {
            omitted -= skippedParagraphs * 2
            groups.removeAll()
            skippedParagraphs = 0
        }
        guard omitted >= 500 else { return }
        var kept = LinePositions()
        var result = [UInt8]()
        var last = 0
        kept.reserveCapacity(offsets.count - omitted)
        if hasReferences {
            // cmark limits the cumulative expansion of reference links by input
            // byte count. Removing rows must not turn later links into plain text.
            // Account for removed bytes with bounded, empty lines before the
            // document. Do not move an initial BOM away from byte zero.
            guard !bytes.starts(with: [0xEF, 0xBB, 0xBF]) else { return }
            let removed = slices.reduce(0) { total, entry in
                let (range, isParagraph) = entry
                return isParagraph ? total : total + offsets[range.upperBound] - offsets[range.lowerBound]
            }
            result.reserveCapacity(bytes.count)
            result.append(contentsOf: repeatElement(UInt8(32), count: removed))
            for end in stride(from: removed - 1, through: 0, by: -8192) {
                result[end] = 10
                kept.append(0)
            }
        }
        for (slice, isParagraph) in slices where prose || !isParagraph {
            kept.append(contentsOf: offsets[last..<slice.lowerBound])
            result.append(contentsOf: bytes[offsets[last]..<offsets[slice.lowerBound]])
            last = slice.upperBound
            // Removing rows can bring two distinct breaks together. Keep
            // both lines in cmark's temporary input, at the same byte offsets.
            if result.last == 13, offsets[last] < bytes.count, bytes[offsets[last]] == 10 {
                result[result.count - 1] = 10
            }
        }
        kept.append(contentsOf: offsets[last...])
        result.append(contentsOf: bytes[offsets[last]...])
        paragraphs = groups
        restoredCount = skippedParagraphs
        plainRows = tables
        starts = kept
        uncompressedLength = bytes.count
        text = String(decoding: result, as: UTF8.self)
    }

    // A table's offset survives the decision to keep or skip preceding prose.
    func plainTable(at line: Int) -> PlainTable? {
        guard !plainRows.isEmpty, line > 0, line <= starts.count else { return nil }
        return plainRows[starts[line - 1]]
    }

    // Fall back for candidates in code, HTML, nested containers or cases where
    // cmark found different boundaries. Never publish an unverified omission.
    func confirmed(in doc: Document) -> Bool {
        guard !plainRows.isEmpty else { return true }
        var count = 0
        for case let table as Table in doc.children {
            guard let range = table.range, let group = plainTable(at: range.lowerBound.line) else { continue }
            guard range.lowerBound.column == 1,
                range.upperBound.line == range.lowerBound.line + 1 + group.retained,
                table.body.childCount == group.retained, table.columnAlignments.count == group.columns
            else { return false }
            count += 1
        }
        return count == plainRows.count
    }
}

extension Protection {
    private static func mayDefineReference(_ bytes: UnsafeBufferPointer<UInt8>) -> Bool {
        for i in bytes.indices where bytes[i] == 93 && i + 1 < bytes.count && bytes[i + 1] == 58 {
            return true
        }
        return false
    }

    /// Only one physical line between empty lines. Exclude indentation,
    /// list markers, links, extensions, HTML, escapes and inline delimiters.
    private static func plainParagraph(_ bytes: UnsafeBufferPointer<UInt8>, _ range: Range<Int>) -> Bool {
        switch bytes[range.lowerBound] {
        case 65...90, 97...122, 128...255: break
        default: return false
        }
        guard bytes[range.upperBound - 1] != 32 else { return false }
        for i in range {
            switch bytes[i] {
            case 0...31, 36, 38, 42, 58, 60, 62, 64, 91...96, 124, 126, 127: return false
            case 46 where i >= range.lowerBound + 3:
                if bytes[i - 1] | 32 == 119 && bytes[i - 2] | 32 == 119 && bytes[i - 3] | 32 == 119 {
                    return false
                }
            default: break
            }
        }
        return true
    }

    func confirmedParagraphs(in doc: Document) -> Bool {
        guard !paragraphs.isEmpty else { return true }
        var verified = 0
        for case let p as Paragraph in doc.children {
            guard let r = p.range, paragraphs[r.lowerBound.line] != nil else { continue }
            guard r.lowerBound.line == r.upperBound.line, r.lowerBound.column == 1,
                p.childCount == 1, let t = p.child(at: 0) as? Markdown.Text, t.range == r
            else { return false }
            verified += 1
        }
        return verified == paragraphs.count
    }
}
