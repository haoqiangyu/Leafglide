import Foundation
import Markdown

extension Protection {
    struct Section {
        let bytes: Range<Int>
        let lines: Range<Int>
        // One-based, local to the section, including both fence lines.
        let fences: [ClosedRange<Int>]
        var continuation: Continuation = .blocks
        var references: ReferenceGroups.Prefix?
        var prefixLines: Int { references?.rows ?? 0 }

        func confirmedStart(in tree: Document) -> Bool {
            if lines.lowerBound == 0 { return true }
            // A proposed paragraph may instead be a setext heading, table
            // header or rule. Never resume inside a list or other container.
            guard let node = tree.child(at: 0), let start = node.range?.lowerBound,
                start.line == prefixLines + 1, start.column == 1 else { return false }
            return node is Paragraph || node is Markdown.Heading || node is Table || node is ThematicBreak
        }

        func confirmedFences(in tree: Document) -> Bool {
            guard !fences.isEmpty else { return true }
            var next = 0
            for case let code as CodeBlock in tree.children {
                guard let span = code.range else { return false }
                let expected = (fences[next].lowerBound + prefixLines)...(fences[next].upperBound + prefixLines)
                if span.upperBound.line < expected.lowerBound { continue } // indented code
                guard span.lowerBound.column == 1, span.lowerBound.line == expected.lowerBound,
                    span.upperBound.line == expected.upperBound else { return false }
                next += 1
                if next == fences.count { return true }
            }
            return false
        }
    }

    // Only split at a flush-left block after an empty physical line.
    // Never split a fence. Uncertain fence contexts, HTML blocks, ambiguous
    // definitions and footnotes still need the whole document.
    func sections(cancelled: () -> Bool = { false }) throws -> [Section]? {
        let target = 128 << 10
        guard text.utf8.count >= 2 * target, starts.count >= 2048, notes.isEmpty, starts.mayHaveEmptyLine
        else { return nil }
        var input = text
        return try input.withUTF8 { bytes in
            var result = [Section]()
            var references = ReferenceGroups()
            var base = 0, first = 0
            var row = 0, line = 0
            var lastHeading = -1024
            var empty = false
            var fences = [ClosedRange<Int>]()
            var open: (marker: UInt8, width: Int, row: Int)?
            var skip = 0
            for i in bytes.indices {
                if i & 0x1FFFF == 0, cancelled() { throw CancellationError() }
                let c = bytes[i]
                if c == 13 || c == 10 {
                    if !Source.isLineEnd(bytes, at: i) { continue }
                    empty = i == line || (i == line + 1 && bytes[line] == 13)
                    row += 1
                    line = i + 1
                    continue
                }
                if let fence = open {
                    if row == fence.row {
                        // A backtick opener cannot contain a backtick in its info string.
                        if i >= skip && c == 96 && fence.marker == 96 { return nil }
                        continue
                    }
                    guard c == fence.marker,
                        i - line <= 3, bytes[line..<i].allSatisfy({ $0 == 32 }) else { continue }
                    var end = i + 1
                    while end < bytes.count && bytes[end] == c { end += 1 }
                    guard end - i >= fence.width else { continue }
                    while end < bytes.count && (bytes[end] == 32 || bytes[end] == 9) { end += 1 }
                    guard end == bytes.count || bytes[end] == 13 || bytes[end] == 10 else { continue }
                    fences.append((fence.row - first + 1)...(row - first + 1))
                    open = nil
                    skip = end
                    continue
                }
                if i < skip { continue }
                switch c {
                case 60: return nil
                case 93:
                    if i + 1 < bytes.count, bytes[i + 1] == 58 {
                        guard empty || row == 0, let end = references.collect(bytes, at: line)
                        else { return nil }
                        // A definition is invisible. Undo a tentative split
                        // here so the next batch still starts at a real node.
                        if line == base, let previous = result.popLast() {
                            base = previous.bytes.lowerBound
                            first = previous.lines.lowerBound
                            fences = previous.fences
                        }
                        skip = end
                    }
                case 96, 126:
                    guard i + 2 < bytes.count, bytes[i + 1] == c, bytes[i + 2] == c else { continue }
                    guard i == line, empty || row == 0 else { return nil }
                    var end = i + 3
                    while end < bytes.count && bytes[end] == c { end += 1 }
                    // cmark caps the stored width at 255. Leave longer runs
                    // to the original parser rather than guessing the closer.
                    guard end - i <= 255 else { return nil }
                    skip = end
                    open = (c, end - i, row)
                default: break
                }
                guard i == line, empty, bytes.count - i >= target / 2 else { continue }
                if c == 35 {
                    var end = i + 1
                    while end - i < 6 && bytes[end] == 35 { end += 1 }
                    guard bytes[end] == 32 else { continue }
                    lastHeading = row
                    guard i - base >= target else { continue }
                } else {
                    // Give nearby headings priority, but also bound the
                    // number of transient nodes in dense, untitled prose.
                    guard (row - first >= 3072 && row - lastHeading >= 1024) || i - base >= target + target / 4,
                        Self.paragraphStart(bytes, at: i) else { continue }
                }
                result.append(Section(bytes: base..<i, lines: first..<row, fences: fences))
                fences = []
                base = i
                first = row
            }
            guard open == nil, !result.isEmpty, row + 1 == starts.count else { return nil }
            result.append(Section(bytes: base..<bytes.count, lines: first..<starts.count, fences: fences))
            guard try references.distribute(bytes, to: &result, cancelled: cancelled) else { return nil }
            return result
        }
    }

    // Avoid indentation, container prefixes, and an embedded BOM (which
    // cmark would consume if moved to the start of a new parser input).
    private static func paragraphStart(_ bytes: UnsafeBufferPointer<UInt8>, at i: Int) -> Bool {
        switch bytes[i] {
        case 65...90, 97...122, 128...238, 240...244, 91, 33, 95: return true
        case 42: // emphasis, never a bullet
            return bytes[i + 1] > 32
        case 48...57:
            var end = i + 1
            while end - i < 10 && (48...57).contains(bytes[end]) { end += 1 }
            return bytes[end] != 46 && bytes[end] != 41
        default: return false
        }
    }

    // cmark restarts its line numbers in each section. Keep offsets, edits
    // and token IDs absolute, rebasing only the line-based lookup tables.
    func slice(_ section: Section) -> Protection {
        var p = self
        var input = text
        p.text = input.withUTF8 { String(decoding: $0[section.bytes], as: UTF8.self) }
        p.starts = LinePositions()
        p.starts.reserveCapacity(section.lines.count + section.prefixLines)
        if let prefix = section.references {
            p.text = prefix.text + p.text
            for _ in 0..<prefix.rows { p.starts.append(0) }
        } else if case let .children(_, _, padding, false) = section.continuation {
            // Recreate just the indentation context, without stripping any
            // child bytes. Neither synthetic line is walked or mapped.
            let marker = padding == 2 ? "-" : String(repeating: "1", count: padding - 2) + "."
            p.text = marker + " x\n\n" + p.text
            p.starts.append(0)
            p.starts.append(0)
        }
        p.starts.append(contentsOf: starts[section.lines])
        let end = section.lines.upperBound
        p.uncompressedLength = end < starts.count ? starts[end] : (uncompressedLength ?? text.utf8.count)
        p.plainRows = [:]
        p.decodedLines = [:]
        p.paragraphs = [:]
        p.restoredCount = 0
        if !plainRows.isEmpty || !decodedLines.isEmpty || !paragraphs.isEmpty {
            for row in section.lines {
                let start = starts[row]
                if let table = plainRows[start] { p.plainRows[start] = table }
                if let literal = decodedLines[start] { p.decodedLines[start] = literal }
                if let group = paragraphs[row + 1] {
                    p.paragraphs[row + 1 - section.lines.lowerBound + section.prefixLines] = group
                    p.restoredCount += group.count / 2
                }
            }
        }
        return p
    }
}
