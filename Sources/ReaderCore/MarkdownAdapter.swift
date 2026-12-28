import Foundation
import Markdown
import os

public enum MarkdownAdapter {
    #if LEAF_BENCH
        public static var willParse: ((URL) -> Void)?
    #endif
    public static func parse(
        _ source: Source, preserveBreaks: Bool = false,
        cancelled: @escaping () -> Bool = { false }
    ) throws -> Snapshot {
        try parse(source, preserveBreaks: preserveBreaks, compact: true, cancelled: cancelled)
    }
    /// Quick Look does not restore reading positions. Skip its anchor index
    /// and enforce the extension's block budget before building a full snapshot.
    public static func preview(
        _ source: Source, preserveBreaks: Bool = false, cancelled: @escaping () -> Bool
    ) throws -> Snapshot {
        try parse(source, preserveBreaks: preserveBreaks, compact: true, indexAnchors: false,
                  blockLimit: 12_000, cancelled: cancelled)
    }

    // The compatibility build provides a full swift-markdown reference.
    #if LEAF_SWIFT_MARKDOWN
        static let useDirectParagraphs = false
    #else
        static let useDirectParagraphs = true
    #endif

    static func parse(
        _ source: Source, preserveBreaks: Bool = false, compact: Bool, indexAnchors: Bool = true,
        blockLimit: Int? = nil, directParagraphs: Bool = useDirectParagraphs,
        refreshing: Bool = false, beforeMarkdown: (() -> Void)? = nil,
        cancelled: @escaping () -> Bool = { false }
    ) throws -> Snapshot {
        var p = try Protection(source, cancelled: cancelled)
        if compact {
            // Literal substitution reads full-text byte offsets. Run it
            // before any operation that removes rows from the parser input.
            try p.compactLiterals(cancelled: cancelled)
            p.compactBlocks(source)
        }
        if cancelled() { throw CancellationError() }
        #if LEAF_BENCH
            willParse?(source.url)
        #endif
        beforeMarkdown?()
        func finish(_ builder: Builder) throws -> Snapshot {
            if cancelled() { throw CancellationError() }
            guard !builder.excessiveTags,
                builder.targets.count + builder.footnotes.count + builder.namedAnchors.count <= 650_000
            else { throw Failure.complexity }
            if let blockLimit, builder.blocks.count > blockLimit { throw Failure.complexity }
            os_signpost(.event, log: trace, name: "document_parsed")
            let snapshot = builder.result(indexAnchors: indexAnchors)
            // Entity decoding can introduce long sequences of combining marks.
            try Source.checkClusters(snapshot.body, cancelled: cancelled)
            return snapshot
        }
        if compact, let parts = try p.continuousBlocks(cancelled: cancelled) ?? p.sections(cancelled: cancelled) {
            var direct = directParagraphs && blockLimit == nil
            #if !LEAF_DIRECT_MIXED
                // Mixed plans regressed immediate search after switching documents.
                // A verified update of an already displayed revision reuses its view.
                if !refreshing && source.prefersWorker && p.restoredCount > 0 && !p.plainRows.isEmpty {
                    direct = false
                }
            #endif
            if let builder = try buildSections(parts, p, source, preserveBreaks, blockLimit, direct, cancelled) {
                return try finish(builder)
            }
            return try parse(
                source, preserveBreaks: preserveBreaks, compact: false, indexAnchors: indexAnchors,
                blockLimit: blockLimit, beforeMarkdown: beforeMarkdown, cancelled: cancelled)
        }
        // A plan may find no safe split. Honour cancellation during the
        // scan before entering the non-interruptible single-tree parser.
        if cancelled() { throw CancellationError() }
        if compact, directParagraphs, blockLimit == nil, source.size >= 32 << 10, p.canReadDirectly {
            // A different visible footnote order requires the original two-pass
            // traversal. Drop the speculative builder before constructing it.
            let direct = Builder(source, p, preserveBreaks, cancelled)
            if try direct.appendDirectSection(p, part: nil, initialCount: p.restoredCount) != nil,
                direct.visibleNotes() == nil {
                return try finish(direct)
            }
        }
        let doc = Document(parsing: p.text, options: [.disableSmartOpts])
        if cancelled() { throw CancellationError() }
        if !p.confirmed(in: doc) || !p.confirmedLiterals(in: doc) || !p.confirmedParagraphs(in: doc) {
            return try parse(
                source, preserveBreaks: preserveBreaks, compact: false, indexAnchors: indexAnchors,
                blockLimit: blockLimit, beforeMarkdown: beforeMarkdown,
                cancelled: cancelled)
        }
        let initialCount = doc.childCount + p.restoredCount
        if initialCount > (blockLimit ?? 250_000) { throw Failure.complexity }
        func build() throws -> Builder {
            let builder = Builder(source, p, preserveBreaks, cancelled)
            if let blockLimit { builder.blockLimit = blockLimit }
            builder.keepPositions = blockLimit == nil
            builder.blocks.reserveCapacity(initialCount)
            try builder.walk(doc)
            return builder
        }
        func firstPass() throws -> Builder? {
            let candidate = try build()
            guard let actual = candidate.visibleNotes() else { return candidate }
            // cmark can place a token in a URL, link label or literal block.
            // Release the old body before traversing the same parse tree again.
            p.notes = actual
            return nil
        }
        let builder = try firstPass() ?? build()
        return try finish(builder)
    }
    private static func buildSections(
        _ parts: [Protection.Section], _ plan: Protection, _ source: Source, _ preserveBreaks: Bool,
        _ blockLimit: Int?, _ direct: Bool, _ cancelled: @escaping () -> Bool
    ) throws -> Builder? {
        // Keep one builder for global heading IDs, block offsets and limits.
        // Only the per-section syntax tree and its temporary input expire.
        let builder = Builder(source, plan, preserveBreaks, cancelled)
        if let blockLimit { builder.blockLimit = blockLimit }
        builder.keepPositions = blockLimit == nil
        var initialCount = plan.restoredCount
        guard initialCount <= builder.blockLimit else { throw Failure.complexity }
        // Restored paragraphs add one known block each, outside the
        // compacted line count. Avoid moving the whole array near EOF.
        builder.blocks.reserveCapacity(min(builder.blockLimit, initialCount + min(plan.starts.count, 32768)))
        for part in parts {
            if cancelled() { throw CancellationError() }
            let valid = try autoreleasepool {
                var section = plan.slice(part)
                // Commit only a verified section. A miss leaves the builder
                // untouched, so the normal path only reparses this section.
                if direct, section.notes.isEmpty, case .blocks = part.continuation, part.references == nil, section.canReadDirectly,
                    let added = try builder.appendDirectSection(section, part: part, initialCount: initialCount) {
                    initialCount += added
                    return true
                }
                // At EOF cmark drops the last line break and trims preceding
                // spaces. Supply a disposable next line to preserve both hard
                // and soft breaks, including their original inline ranges.
                if case .prose(_, false) = part.continuation { section.text += "x" }
                let tree = Document(parsing: section.text, options: [.disableSmartOpts])
                if cancelled() { throw CancellationError() }
                guard section.confirmed(in: tree), section.confirmedLiterals(in: tree),
                    section.confirmedParagraphs(in: tree), part.confirmedFences(in: tree) else { return false }
                builder.protected = section
                switch part.continuation {
                case .blocks:
                    guard part.confirmedStart(in: tree) else { return false }
                    initialCount += tree.childCount
                    guard initialCount <= builder.blockLimit else { throw Failure.complexity }
                    try builder.walk(tree)
                case let .items(start, count, groups):
                    guard tree.childCount == groups else { return false }
                    var seen = 0
                    for (index, list) in tree.children.enumerated() {
                        let parsed = (list as? OrderedList)?.startIndex
                        guard parsed != nil || list is UnorderedList,
                            index != 0 || (start == nil) == (parsed == nil),
                            try builder.walkList(list, order: index == 0 ? start : parsed,
                                                 depth: 0, quote: nil, verifyRoot: true)
                        else { return false }
                        seen += list.childCount
                    }
                    guard seen == count else { return false }
                case let .children(start, count, padding, first):
                    guard tree.childCount == 1, let root = tree.child(at: 0),
                        root is OrderedList || root is UnorderedList, root.childCount == 1,
                        let parent = root.child(at: 0) as? ListItem, parent.childCount == 2,
                        parent.child(at: 0) is Paragraph, let children = parent.child(at: 1),
                        start == nil ? children is UnorderedList : children is OrderedList,
                        children.childCount == count,
                        children.range?.lowerBound.column == padding + 1 else { return false }
                    if first {
                        try builder.walk(root)
                    } else {
                        _ = try builder.walkList(children, order: start, depth: 1, quote: nil)
                    }
                case let .prose(first, last):
                    guard tree.childCount == 1, let paragraph = tree.child(at: 0) as? Paragraph else { return false }
                    guard builder.continueParagraph(paragraph, first: first, last: last) else { return false }
                }
                return true
            }
            if !valid { return nil }
        }
        return builder
    }
    public static func slug(_ title: String) -> String {
        HeadingSlug(title).id
    }
}

final class Builder {
    let source: Source, breaks: Bool, cancelled: () -> Bool
    var protected: Protection
    var blockLimit = 250_000
    var keepPositions = true
    var blocks = [Block](), headings = [Heading](), targets = [String: Int]()
    var namedAnchors = NamedAnchors()
    var objects = [(NSRange, String)]()
    var imageFallbacks = [NSRange]()
    var footnotes = [String: Int]()
    var referenceOrder = [String]()
    var suffix = [String: Int]()
    var folds = [Int](), nextFold = 0
    private var details = [Bool]()
    var body = "", firstByte = 0, count = 0, spans = [Span](), first = 0
    var mappings = [Mapping]()
    var htmlStack = [(String, Style?, Int)]()
    private var hasHTMLLink: Bool {
        htmlStack.contains { $0.0 == "a" && $0.1 != nil }
    }
    private var hasAnchor = false
    private var hasComment = false
    private var literalTag: String?
    var excessiveTags = false
    var inLink = false
    var alertMarker: String?
    var displayFormula: String?
    init(_ s: Source, _ p: Protection, _ b: Bool, _ c: @escaping () -> Bool) {
        source = s
        body.reserveCapacity(s.size)
        protected = p
        breaks = b
        cancelled = c
    }
    func visibleNotes() -> [String: Int]? {
        guard !protected.notes.isEmpty,
            footnotes.count != 2 * protected.notes.count
                || referenceOrder.enumerated().contains(where: { protected.notes[$0.element] != $0.offset + 1 })
        else { return nil }
        var numbers = [String: Int]()
        for key in referenceOrder {
            if let n = protected.notes[key], footnotes["fn-\(n)"] != nil { numbers[key] = numbers.count + 1 }
        }
        return numbers
    }
    func result(indexAnchors: Bool) -> Snapshot {
        // Heading slugs cannot contain colons. Give genuine headings their
        // public ids even when a note precedes a heading named “fn-1”.
        if targets.isEmpty {
            targets = footnotes
        } else {
            for (name, position) in footnotes {
                targets[targets[name] == nil ? name : ":" + name] = position
            }
        }
        return Snapshot(
            source: source, body: body as NSString, blocks: BlockList(blocks), headings: headings,
            metadata: protected.metadata, targets: targets, objects: objects, imageFallbacks: imageFallbacks,
            indexAnchors: indexAnchors, namedAnchors: namedAnchors)
    }
    func range(_ node: Markup) -> Range<Int> {
        byteRange(node.range)
    }
    private func byteRange(_ location: SourceRange?) -> Range<Int> {
        guard let r = location else { return 0..<0 }
        let start = min(source.text.utf8.count, protected.offset(r.lowerBound))
        return start..<max(start, min(source.text.utf8.count, protected.offset(r.upperBound)))
    }
    func raw(_ node: Markup) -> String {
        let bytes = source.text.utf8
        let r = range(node)
        let a = bytes.index(bytes.startIndex, offsetBy: r.lowerBound)
        return String(decoding: bytes[a..<bytes.index(a, offsetBy: r.count)], as: UTF8.self)
    }
    func add(_ text: String, _ style: Style? = nil) {
        let start = count
        body.append(text)
        count += text.utf16.count
        if let style { mark(start, style) }
    }
    func addImage(path: String, alt: String) {
        guard alt.isEmpty else { return add(alt, .image(path)) }
        let start = count
        add(EmbeddedHTML.imageLabel(path), .image(path))
        if let previous = imageFallbacks.last, NSMaxRange(previous) == start {
            imageFallbacks[imageFallbacks.count - 1].length += count - start
        } else {
            imageFallbacks.append(NSRange(location: start, length: count - start))
        }
    }
    func mark(_ start: Int, _ style: Style) {
        if start < count {
            spans.append(Span(range: NSRange(location: start, length: count - start), style: style))
        }
    }
    func begin() {
        if !blocks.isEmpty && !body.hasSuffix("\n") { add("\n") }
        firstByte = body.utf8.count
        first = count
        spans = []
        mappings = []
        htmlStack = []
        hasAnchor = false
        hasComment = false
        literalTag = nil
        displayFormula = nil
    }
    func end(_ node: Markup, _ kind: Kind, bytes: Range<Int>? = nil) {
        end(kind, bytes: bytes ?? range(node))
    }
    func end(_ kind: Kind, bytes: Range<Int>) {
        let r = NSRange(location: first, length: count - first)
        // Stable across launches, unlike Swift Hasher.
        var hash: UInt64 = 14_695_981_039_346_656_037
        let last = body.utf8.index(body.utf8.startIndex, offsetBy: firstByte)
        for u in body.utf8[last...] { hash = (hash ^ UInt64(u)) &* 1_099_511_628_211 }
        var final = kind
        if case .paragraph = kind, let tex = displayFormula, spans.count == 1, spans[0].range == r {
            final = .formula(tex)
        }
        blocks.append(
            Block(
                range: r, source: bytes, kind: final, spans: spans, folds: folds,
                mappings: mappings,
                fingerprint: hash, spanGroups: Block.spanGroups(spans)))
    }
    func endHeading(level: Int, bytes: Range<Int>) {
        let visible = String(decoding: body.utf8.dropFirst(firstByte), as: UTF8.self)
        let title = hasComment ? visible.trimmingCharacters(in: .whitespacesAndNewlines) : visible
        let slug = HeadingSlug(title)
        var id = slug.id
        var link = id
        if targets[id] != nil {
            var n = suffix[slug.id, default: 0]
            repeat {
                n += 1
                let extra = "-\(n)"
                id = slug.id + extra
                link = slug.linkID(extra, internalID: id)
            } while targets[id] != nil || (link != id && targets[link] != nil)
            suffix[slug.id] = n
            if link != id { targets[link] = first }
        }
        headings.append(Heading(id: id, title: title, level: level, block: blocks.count))
        targets[id] = first
        end(.heading(level), bytes: bytes)
    }

    func endCodeBlock(info: String, code: String, bytes: Range<Int>) throws {
        // Only the first word of the info string labels the block.
        // Keep very long labels out of views, rotor names and IPC.
        let word = info.drop(while: { $0.isWhitespace }).prefix(while: { !$0.isWhitespace })
        let decoded = protected.unprotect(String(word.prefix(49)))
        let lang = decoded.count > 48 ? String(decoded.prefix(48)) + "…" : decoded
        let content = protected.unprotect(code)
        if lang.lowercased() == "mermaid" {
            add("Mermaid")
            objects.append((NSRange(location: first, length: count - first), content))
            end(.diagram(content), bytes: bytes)
        } else {
            add(content)
            if keepPositions { try mapCode(content, bytes) }
            end(.code(lang), bytes: bytes)
        }
    }

    func writeTable<Rows: Sequence>(
        align: [Int], middle: PlainTable?, bytes: Range<Int>, head: Rows.Element, items: Rows, bodyCount: Int,
        render: (Rows.Element, inout GridRows, inout [Int]) throws -> Void
    ) throws {
        var rows = GridRows()
        let rowCount = 1 + bodyCount + (middle?.count ?? 0)
        rows.reserve(rows: rowCount, columns: align.count)
        if keepPositions { mappings.reserveCapacity(min(250000, rowCount * align.count)) }
        var widths = Array(repeating: 0, count: align.count)
        try render(head, &rows, &widths)
        func restore(_ group: PlainTable.Run) throws {
            var text = source.text
            try text.withUTF8 { bytes in
                // Restore contiguous plain UTF-8 in chunks. Cell ranges are still
                // measured in UTF-16, including astral scalars. Flush before any
                // potential auto-link so the regular literal parser handles it.
                var buffer = [UInt8]()
                buffer.reserveCapacity(
                    min(
                        65536,
                        source.lineBytes[group.lines.upperBound] - source.lineBytes[group.lines.lowerBound]))
                func flush() {
                    guard !buffer.isEmpty else { return }
                    body.append(String(decoding: buffer, as: UTF8.self))
                    buffer.removeAll(keepingCapacity: true)
                }
                for n in group.lines {
                    if cancelled() { throw CancellationError() }
                    buffer.append(10)
                    count += 1
                    var column = 0
                    var cursor = source.lineBytes[n]
                    var stop = source.lineBytes[n + 1] - 1
                    if stop > cursor && bytes[stop - 1] == 13 { stop -= 1 }
                    if bytes[cursor] == 124 { cursor += 1 }
                    if stop > cursor && bytes[stop - 1] == 124 { stop -= 1 }
                    guard stop >= cursor else { throw Failure.complexity }
                    for pipe in cursor...stop where pipe == stop || bytes[pipe] == 124 {
                        guard column < widths.count else { throw Failure.complexity }
                        if column != 0 {
                            buffer.append(9)
                            count += 1
                        }
                        var end = pipe
                        while cursor < end && bytes[cursor] == 32 { cursor += 1 }
                        while cursor < end && bytes[end - 1] == 32 { end -= 1 }
                        let start = count
                        if end > cursor {
                            var units = 0
                            var link = false
                            for j in cursor..<end {
                                let value = bytes[j]
                                if value < 128 || value >= 192 { units += value >= 240 ? 2 : 1 }
                                if value == 58 || value == 64 || value == 119 { link = true }
                            }
                            if link || end - cursor > 65536 {
                                flush()
                                literal(String(decoding: bytes[cursor..<end], as: UTF8.self))
                            } else {
                                buffer.append(contentsOf: bytes[cursor..<end])
                                count += units
                                if buffer.count >= 65536 { flush() }
                            }
                            if keepPositions {
                                mappings.append(
                                    Mapping(
                                        bytes: cursor..<end,
                                        logical: NSRange(location: start, length: count - start)))
                            }
                        }
                        widths[column] = max(widths[column], count - start)
                        column += 1
                        rows.appendCell(start, count - start)
                        cursor = pipe + 1
                    }
                    guard column == widths.count else { throw Failure.complexity }
                    rows.endRow()
                }
                flush()
            }
        }
        var run = 0
        for (index, item) in items.enumerated() {
            if let middle, run < middle.runs.count, middle.runs[run].before == index {
                try restore(middle.runs[run])
                run += 1
            }
            if cancelled() { throw CancellationError() }
            try render(item, &rows, &widths)
        }
        var tableBytes = bytes
        if let middle, run < middle.runs.count {
            let last = middle.runs[run]
            guard run + 1 == middle.runs.count, last.before == middle.retained,
                middle.originalEnd >= tableBytes.upperBound, middle.originalEnd <= source.text.utf8.count
            else { throw Failure.complexity }
            try restore(last)
            tableBytes = tableBytes.lowerBound..<middle.originalEnd
        }
        end(
            .table(Grid(rows: rows, align: align, widths: widths, source: source.text, bytes: tableBytes)),
            bytes: tableBytes)
    }

    func walk(_ node: Markup, depth: Int = 0, prefix: String = "", quote: String? = nil) throws {
        if cancelled() { throw CancellationError() }
        if depth > 80 || blocks.count > blockLimit { throw Failure.complexity }
        switch node {
        case let doc as Document where doc.childCount > 1 && protected.text.containsByte(60):
            let groups = try inertGroups(doc)
            var through = -1
            for (i, child) in doc.children.enumerated() where i > through {
                if let end = groups[i], let html = child as? HTMLBlock {
                    try htmlBlock(html, through: end.end)
                    through = end.index
                } else {
                    try walk(child)
                }
            }
        case let h as Markdown.Heading:
            begin()
            inline(h)
            endHeading(level: h.level, bytes: range(h))
        case let code as CodeBlock:
            begin()
            try endCodeBlock(info: code.language ?? "", code: code.code, bytes: range(code))
        case is ThematicBreak:
            begin()
            add("\n")
            end(node, .rule)
        case let table as Table:
            begin()
            let align = table.columnAlignments.map { $0 == .center ? 1 : $0 == .right ? 2 : 0 }
            func row(_ row: Markup, _ rows: inout GridRows, _ widths: inout [Int]) {
                if !rows.isEmpty { add("\n") }
                for (i, cell) in row.children.enumerated() {
                    if i > 0 { add("\t") }
                    let start = count
                    inline(cell)
                    rows.appendCell(start, count - start)
                    if i < widths.count { widths[i] = max(widths[i], count - start) }
                }
                rows.endRow()
            }
            try writeTable(align: align, middle: table.range.flatMap { protected.plainTable(at: $0.lowerBound.line) },
                           bytes: range(table), head: table.head as Markup, items: table.body.children,
                           bodyCount: table.body.childCount, render: row)
        case is OrderedList, is UnorderedList:
            _ = try walkList(node, order: (node as? OrderedList)?.startIndex, depth: depth, quote: quote)
        case is BlockQuote:
            var alert = ""
            for (i, child) in node.children.enumerated() {
                if i == 0, let p = child as? Paragraph {
                    alert = Self.alertName(p.plainText)
                }
                try walk(child, depth: depth, prefix: prefix, quote: alert)
            }
        case is Paragraph:
            begin()
            if prefix != "" { add(prefix, .marker) }
            if let quote, !quote.isEmpty { alertMarker = "[!" + quote + "]" }
            inline(node)
            alertMarker = nil
            // A line containing only a navigation marker belongs to the
            // next visible block. Do not create an empty selectable row.
            if (!hasAnchor && !hasComment) || count != first {
                end(node, quote.map(Kind.quote) ?? (depth > 0 ? .list(depth) : .paragraph))
            }
            if !protected.paragraphs.isEmpty, let line = node.range?.lowerBound.line,
                let lines = protected.paragraphs[line]
            {
                try restoreParagraphs(lines)
            }
        case let fragment as HTMLBlock: try htmlBlock(fragment)
        default:
            for child in node.children { try walk(child, depth: depth, prefix: prefix, quote: quote) }
        }
        if excessiveTags { throw Failure.complexity }
    }
    func walkList(_ node: Markup, order: UInt?, depth: Int, quote: String?, verifyRoot: Bool = false) throws -> Bool {
        for (i, item) in node.children.enumerated() {
            if verifyRoot && (item.childCount == 0 || item.range?.lowerBound.column != 1) { return false }
            var bullet = order.map { "\($0+UInt(i)). " } ?? "• "
            if let check = (item as? ListItem)?.checkbox { bullet = check == .checked ? "☑ " : "☐ " }
            for (j, child) in item.children.enumerated() {
                if verifyRoot && j == 0 && !(child is Paragraph) { return false }
                try walk(child, depth: depth + 1, prefix: j == 0 ? bullet : "", quote: quote)
            }
        }
        return true
    }

    private var paragraphStart = 0
    func continueParagraph(_ paragraph: Paragraph, first: Bool, last: Bool) -> Bool {
        if first {
            begin()
            paragraphStart = range(paragraph).lowerBound
        }
        if last {
            inline(paragraph)
            end(paragraph, .paragraph, bytes: paragraphStart..<range(paragraph).upperBound)
        } else {
            let stop = paragraph.childCount - 1
            guard stop > 0, let tail = paragraph.child(at: stop) as? Markdown.Text,
                tail.string == "x", tail.range?.lowerBound.line == protected.starts.count + 1,
                let separator = paragraph.child(at: stop - 1), separator is SoftBreak || separator is LineBreak
            else { return false }
            for child in paragraph.children.prefix(stop) { inline(child) }
        }
        return true
    }

    func restoreParagraphs(_ lines: Range<Int>) throws {
        var text = source.text
        try text.withUTF8 { bytes in
            for row in stride(from: lines.lowerBound, to: lines.upperBound, by: 2) {
                if cancelled() { throw CancellationError() }
                guard blocks.count < blockLimit else { throw Failure.complexity }
                let start = source.lineBytes[row]
                var limit = source.lineBytes[row + 1] - 1
                if bytes[limit - 1] == 13 { limit -= 1 }
                begin()
                add(String(decoding: bytes[start..<limit], as: UTF8.self))
                if keepPositions {
                    let logical = NSRange(location: first, length: count - first)
                    mappings.append(Mapping(bytes: start..<limit, logical: logical))
                }
                end(.paragraph, bytes: start..<limit)
            }
        }
    }

    static let urlPattern = try! NSRegularExpression(
        pattern: #"(?i)(?:(?<![a-z0-9+.-])(?:[a-z][a-z0-9+.-]{0,62}://|(?:mailto|tel|sms):)|www\.)[^\s<>]+(?<![.,;!?。，；）)])|(?<![\w.+-])[\w.+-]{1,64}@[\w-]+\.[a-z]+"#)
    func literal(_ s: String) {
        let start = count
        add(s)
        guard !inLink, !hasHTMLLink,
            s.containsByte(58)
                || s.containsByte(119)
                    && (s as NSString).range(of: "www.", options: .literal).location != NSNotFound
                || s.containsByte(64)
        else { return }
        for m in Self.urlPattern.matches(in: s, range: NSRange(location: 0, length: count - start)) {
            let url = (s as NSString).substring(with: m.range)
            let dest = url.prefix(4).lowercased() == "www." ? "https://" + url : url.contains(":") ? url : "mailto:" + url
            spans.append(
                Span(
                    range: NSRange(location: start + m.range.location, length: m.range.length), style: .link(dest)
                ))
        }
    }
    func text(_ s: String, htmlPlain: ((String) -> Void)? = nil, mapped: ((String, Int, Int?) -> Void)? = nil) {
        func plain(_ value: String) {
            if let htmlPlain { return htmlPlain(value) }
            let start = count
            literal(value)
            mapped?(value, start, nil)
        }
        guard !protected.tokens.isEmpty, protected.mayContainMarker(s) else {
            plain(s)
            return
        }
        var last = 0
        let ns = s as NSString
        for m in protected.tokenPattern.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            guard let i = Int(ns.substring(with: m.range(at: 1))), protected.tokens.indices.contains(i) else {
                continue
            }
            plain(ns.substring(with: NSRange(location: last, length: m.range.location - last)))
            let slot = count
            switch protected.tokens[i] {
            case .math(let tex, let block):
                let start = count
                add("ƒ", .math(tex))
                if block { displayFormula = tex }
                objects.append((NSRange(location: start, length: count - start), tex))
            case .quote(let quote):
                add(quote)
            case .note(let key, let definition):
                if let n = protected.notes[key], !inLink, !hasHTMLLink {
                    let name = definition ? "fn-\(n)" : "ref-\(n)"
                    if footnotes[name] == nil {
                        footnotes[name] = count
                        if !definition { referenceOrder.append(key) }
                    } else if definition {
                        add("[^\(key)]:")
                        break
                    }
                    add("[\(n)]", .footnote(n, definition: definition))
                } else {
                    add("[^\(key)]" + (definition ? ":" : ""))
                }
            }
            if let mapped { mapped(ns.substring(with: m.range), slot, protected.originalLength(of: i)) }
            last = NSMaxRange(m.range)
        }
        plain(ns.substring(from: last))
    }

    // cmark strips container prefixes and converts line endings to LF. A
    // byte-identical block only needs one range. Otherwise align each rendered
    // line with its source suffix (accounting for optional fence indentation).
    func mapCode(_ content: String, _ bounds: Range<Int>) throws {
        guard !content.isEmpty else { return }
        var raw = source.text
        var code = content
        let lines = source.lineBytes
        var row = lines.floorIndex(bounds.lowerBound)
        try raw.withUTF8 { src in
            try code.withUTF8 { value in
                let firstByte = bounds.lowerBound
                if firstByte + 3 <= bounds.upperBound,
                    src[firstByte] == 96 || src[firstByte] == 126,
                    src[firstByte + 1] == src[firstByte], src[firstByte + 2] == src[firstByte]
                {
                    // An indented block can itself demonstrate fence syntax.
                    // In this case the first line is literal code. Only a real
                    // opening fence consumes an extra source line.
                    let couldBeLiteral = value.starts(with: src[firstByte..<(firstByte + 3)])
                    let lastLine = lines.floorIndex(bounds.upperBound - 1)
                    if !couldBeLiteral || lastLine - row >= value.lazy.filter({ $0 == 10 }).count {
                        row += 1
                    }
                }
                guard lines.indices.contains(row) else { return }
                let origin = lines[row]
                if origin + value.count <= src.count, src[origin..<(origin + value.count)].elementsEqual(value) {
                    mappings.append(
                        Mapping(
                            bytes: origin..<(origin + value.count),
                            logical: NSRange(location: first, length: count - first)))
                    return
                }
                if let normalized = try CodeLineCursor.normalized(src, origin: origin, value, first: first, cancelled: cancelled) {
                    mappings.append(contentsOf: normalized)
                    return
                }
                var offset = first
                var pos = first
                var start = 0
                for i in value.indices {
                    if value[i] < 128 || value[i] >= 192 { pos += value[i] >= 240 ? 2 : 1 }
                    let lf = value[i] == 10
                    if !lf && i + 1 < value.count { continue }
                    guard lines.indices.contains(row) else { break }
                    if row & 1023 == 0 && cancelled() { throw CancellationError() }
                    let stop = row + 1 < lines.count ? lines[row + 1] : src.count
                    var end = stop
                    if end > lines[row], src[end - 1] == 10 { end -= 1 }
                    if end > lines[row], src[end - 1] == 13 { end -= 1 }
                    let length = i - start + (lf ? 0 : 1)
                    let lower = max(lines[row], end - length)
                    if lower < stop {
                        mappings.append(
                            Mapping(bytes: lower..<stop, logical: NSRange(location: offset, length: pos - offset))
                        )
                    }
                    start = i + 1
                    offset = pos
                    row += 1
                }
            }
        }
    }

    // A plain text node can contain several inline substitutions. Advance
    // through both streams instead of adding a character offset to the entire
    // source range, which drifts after every formula, note or entity.
    func mappedText(_ value: String, bytes: Range<Int>) {
        if !keepPositions {
            text(value)
            return
        }
        if value.utf8.count == bytes.count && (protected.tokens.isEmpty || !protected.mayContainMarker(value)) {
            let start = count
            literal(value)
            if count > start {
                mappings.append(Mapping(bytes: bytes, logical: NSRange(location: start, length: count - start)))
            }
            return
        }
        var cursor = bytes.lowerBound
        text(value, htmlPlain: nil) { run, start, replacement in
            guard self.count > start, cursor < bytes.upperBound else { return }
            let logical = NSRange(location: start, length: self.count - start)
            if let replacement {
                let end = min(bytes.upperBound, cursor + replacement)
                self.mappings.append(Mapping(bytes: cursor..<end, logical: logical))
                cursor = end
            } else if cursor + run.utf8.count == bytes.upperBound {
                let end = min(bytes.upperBound, cursor + run.utf8.count)
                self.mappings.append(Mapping(bytes: cursor..<end, logical: logical))
                cursor = end
            } else {
                self.mapLiteral(run, logical: logical, cursor: &cursor, limit: bytes.upperBound)
            }
        }
    }

    func mapLiteral(_ text: String, logical: NSRange, cursor: inout Int, limit: Int, escapes: Bool = true) {
        var sourceText = source.text
        var value = text
        sourceText.withUTF8 { raw in
            value.withUTF8 { plain in
                var scan = LiteralCursor(raw: raw, plain: plain, byte: cursor, limit: limit, escapes: escapes)
                while scan.more {
                    if cancelled() { return }
                    let start = scan.byte
                    let first = scan.units
                    scan.hasChanges = false
                    repeat { scan.advance() } while scan.more && scan.byte - start < LiteralCursor.stride
                    mappings.append(
                        Mapping(
                            bytes: start..<scan.byte,
                            logical: NSRange(location: logical.location + first, length: scan.units - first),
                            replay: scan.hasChanges))
                }
                cursor = scan.byte
            }
        }
    }
    func softBreak() {
        if count == first && hasAnchor { return }
        if breaks { add("\n") }
        else if let u = body.unicodeScalars.last, (0x3000...0x9FFF).contains(u.value) { return }
        else { add(" ") }
    }

    func inlineCode(_ value: String, bytes: Range<Int>) {
        let start = count
        add(protected.unprotect(value), .mono)
        if keepPositions {
            let pad = max(0, (bytes.count - value.utf8.count) / 2)
            mappings.append(Mapping(bytes: bytes.lowerBound + pad..<bytes.upperBound - pad,
                                    logical: NSRange(location: start, length: count - start)))
        }
    }

    func inline(_ node: Markup) {
        if excessiveTags { return }
        if let literalTag {
            if let tag = node as? InlineHTML, EmbeddedHTML(tag.rawHTML).name == "/" + literalTag {
                self.literalTag = nil
            }
            if node is SoftBreak || node is LineBreak { add("\n", .mono) } else { add(raw(node), .mono) }
            return
        }
        var visitor = InlineVisitor(builder: self)
        node.accept(&visitor)
    }

    // Dispatch once through Markup instead of repeatedly casting every
    // inline container before and after walking its children.
    private struct InlineVisitor: MarkupVisitor {
        let builder: Builder

        func defaultVisit(_ node: Markup) {
            for child in node.children { builder.inline(child) }
        }
        func visitText(_ text: Markdown.Text) { builder.inlineText(text) }
        func visitLineBreak(_ node: LineBreak) { builder.add("\n") }
        func visitSoftBreak(_ node: SoftBreak) { builder.softBreak() }
        func visitStrong(_ node: Strong) { styled(node, .strong) }
        func visitEmphasis(_ node: Emphasis) { styled(node, .italic) }
        func visitStrikethrough(_ node: Strikethrough) { styled(node, .strike) }
        private func styled(_ node: Markup, _ style: Style) {
            let start = builder.count
            defaultVisit(node)
            builder.mark(start, style)
        }
        func visitLink(_ link: Link) {
            let start = builder.count
            let wasLink = builder.inLink
            builder.inLink = true
            defaultVisit(link)
            if !wasLink && !builder.hasHTMLLink {
                builder.mark(start, .link(builder.protected.unprotect(link.destination ?? "")))
            }
            builder.inLink = wasLink
        }
        func visitInlineCode(_ code: InlineCode) {
            builder.inlineCode(code.code, bytes: builder.range(code))
        }
        func visitImage(_ img: Markdown.Image) {
            let start = builder.count
            let alt = builder.protected.unprotect(img.plainText)
            builder.addImage(path: builder.protected.unprotect(img.source ?? ""), alt: alt)
            if builder.keepPositions, !alt.isEmpty, img.childCount > 0, let first = img.child(at: 0),
                let last = img.child(at: img.childCount - 1)
            {
                let lower = builder.range(first).lowerBound
                let end = builder.range(last).upperBound
                if end > lower {
                    builder.mappings.append(
                        Mapping(bytes: lower..<end, logical: NSRange(location: start, length: builder.count - start)))
                }
            }
        }
        func visitInlineHTML(_ html: InlineHTML) {
            if EmbeddedHTML.isComment(html.rawHTML) {
                builder.hasComment = true
                return
            }
            let tag = EmbeddedHTML(html.rawHTML)
            if EmbeddedHTML.inert.contains(tag.name) && !tag.source.hasSuffix("/>") { builder.literalTag = tag.name }
            builder.htmlTag(tag)
        }
    }

    static func alertName(_ text: String) -> String {
        for key in ["NOTE", "TIP", "IMPORTANT", "WARNING", "CAUTION"]
        where text.hasPrefix("[!\(key)]") { return key }
        return ""
    }

    private func inlineText(_ t: Markdown.Text) {
        if !protected.decodedLines.isEmpty, let line = t.range?.lowerBound.line,
            let entry = protected.decodedLine(line) {
            mappedText(entry.text, bytes: byteRange(t.range))
            alertMarker = nil
        } else {
            inlineText(t.string, range: t.range.map { byteRange($0) })
        }
    }

    func inlineText(_ value: String, range: Range<Int>?) {
        if let alert = alertMarker, value.hasPrefix(alert) {
            let start = count
            let bytes = range ?? 0..<0
            add(String(alert.dropFirst(2).dropLast()), .strong)
            let end = min(bytes.lowerBound + alert.utf8.count, bytes.upperBound)
            if keepPositions {
                mappings.append(
                    Mapping(bytes: bytes.lowerBound..<end, logical: NSRange(location: start, length: count - start)))
            }
            mappedText(String(value.dropFirst(alert.count)), bytes: end..<bytes.upperBound)
        } else if let range {
            mappedText(value, bytes: range)
        } else {
            text(value)
        }
        alertMarker = nil
    }
    private func anchor(_ tag: EmbeddedHTML, at position: Int? = nil) {
        func register(_ raw: String?, named: Bool) {
            guard let raw, !raw.isEmpty else { return }
            hasAnchor = true
            // Quick Look doesn't follow document links.
            guard keepPositions else { return }
            let key = EmbeddedHTML.target(protected.unprotect(raw), named: named)
            namedAnchors.register(key, named: named, at: position ?? count)
            if namedAnchors.count + targets.count > 650_000 { excessiveTags = true }
        }
        register(tag.id, named: false)
        register(tag.anchorName, named: true)
    }
    func htmlTag(_ tag: EmbeddedHTML) {
        let t = tag.name
        if tag.id != nil || tag.anchorName != nil { anchor(tag) }
        if htmlStack.count >= 80 && ["sup", "sub", "kbd", "a", "b", "strong", "i", "em", "s", "del"].contains(t) {
            excessiveTags = true
            return
        }
        switch t {
        case "br": add("\n")
        case "p", "div", "/div", "/p", "center", "/center":
            if count > first && !body.hasSuffix("\n") { add("\n") }
        case "span", "/span", "/img", "/br": break
        case "sup": htmlStack.append((t, .superscript, count))
        case "sub": htmlStack.append((t, .subscriptText, count))
        case "kbd": htmlStack.append((t, .mono, count))
        case "b", "strong": htmlStack.append((t, .strong, count))
        case "i", "em": htmlStack.append((t, .italic, count))
        case "s", "del": htmlStack.append((t, .strike, count))
        case "a":
            if !tag.source.hasSuffix("/>") {
                let href = tag.href.flatMap { $0.isEmpty ? nil : Style.link(protected.unprotect($0)) }
                htmlStack.append((t, href, count))
            }
        case "img":
            let path = protected.unprotect(tag.src ?? "")
            let alt = protected.unprotect(tag.alt ?? "")
            addImage(path: path, alt: alt)
        case "/kbd", "/sup", "/sub", "/a", "/b", "/strong", "/i", "/em", "/s", "/del":
            if let (name, style, p) = htmlStack.last, t.dropFirst() == name {
                htmlStack.removeLast()
                if let style { mark(p, style) }
            } else {
                add(protected.unprotect(tag.source), .mono)
            }
        default: add(protected.unprotect(tag.source), .mono)
        }
    }

    // cmark ends certain HTML blocks at a blank line, even inside a
    // table or form. Pair only real HTML block boundaries. A closing
    // example in a code fence must not end a container. An unmatched
    // opener must not consume the rest of the document.
    private func inertGroups(_ doc: Document) throws -> [Int: (index: Int, end: Int)] {
        var groups = [Int: (index: Int, end: Int)]()
        var first = 0
        var element: EmbeddedHTML.OpenElement?
        for (index, child) in doc.children.enumerated() {
            if index.isMultiple(of: 512) && cancelled() { throw CancellationError() }
            guard let block = child as? HTMLBlock else { continue }
            let input = block.rawHTML
            if element == nil {
                guard EmbeddedHTML.mayCrossBlankLine(input) else { continue }
                first = index
            }
            element = try EmbeddedHTML.scan(input, continuing: element, cancelled: cancelled) { _ in }
            if element == nil && first < index {
                groups[first] = (index, range(block).upperBound)
            }
        }
        return groups
    }

    func htmlBlock(_ html: HTMLBlock, through endByte: Int? = nil) throws {
        var bounds = range(html)
        let str: String
        var joinedCR = false
        if let endByte {
            bounds = bounds.lowerBound..<max(bounds.upperBound, endByte)
            var original = source.text
            let raw = original.withUTF8 { String(decoding: $0[bounds], as: UTF8.self) }
            joinedCR = raw.containsByte(13)
            str = joinedCR
                ? raw.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
                : raw
        } else {
            str = html.rawHTML.trimmingCharacters(in: .newlines)
        }
        begin()
        // cmark can put many <details> in one HTMLBlock. Track the byte
        // origin of each child, including CRLF and protected math tokens.
        var lower = bounds.lowerBound
        var line = (html.range?.lowerBound.line ?? 1) - 1
        var column = (html.range?.lowerBound.column ?? 1) - 1
        if endByte != nil {
            line = source.lineBytes.floorIndex(lower)
            column = lower - source.lineBytes[line]
        }
        func position() -> Int {
            if endByte != nil {
                guard source.lineBytes.indices.contains(line) else { return bounds.upperBound }
                return min(bounds.upperBound, source.lineBytes[line] + column)
            }
            guard protected.starts.indices.contains(line) else { return bounds.upperBound }
            let byte = protected.originalOffset(protected.starts[line] + column)
            return min(bounds.upperBound, max(bounds.lowerBound, byte))
        }
        // Each substitution maps to one logical run. cmark normalizes
        // CRLF to LF, so resume from the source line start after every LF.
        func advance(_ value: String, mapping start: Int? = nil) {
            var from = position()
            var logical = start ?? 0
            var cursor = logical
            func flush(_ end: Int) {
                let to = position()
                if keepPositions && end > logical && from < to {
                    mappings.append(
                        Mapping(bytes: from..<to, logical: NSRange(location: logical, length: end - logical)))
                }
                logical = end
                from = to
            }
            var s = value
            s.withUTF8 { bytes in
                for byte in bytes {
                    if byte == 10 {
                        line += 1
                        column = 0
                        if start != nil {
                            cursor += 1
                            flush(cursor)
                        }
                    } else {
                        column += 1
                        if start != nil && (byte < 128 || byte >= 192) {
                            cursor += byte >= 240 ? 2 : 1
                        }
                    }
                }
            }
            if start != nil { flush(count) }
        }
        func finish(_ kind: Kind, through upper: Int) throws {
            guard blocks.count < blockLimit else { throw Failure.complexity }
            end(html, kind, bytes: lower..<max(lower, upper))
            lower = max(lower, upper)
        }
        // Only decode literal text. An entity must not turn into markup,
        // a protection token or an escape for the next character. Keep
        // offsets in the original UTF-8, including CRLF across HTML lines.
        var hasInlineWrapper = false
        func plain(_ value: String) {
            guard !value.isEmpty else { return }
            if hasInlineWrapper, !breaks, value.containsByte(10) {
                let decoded = EmbeddedHTML.decoded(value)
                if decoded.unicodeScalars.allSatisfy({ $0.properties.isWhitespace }) {
                    let start = count
                    let from = position()
                    advance(value)
                    if count > first, body.unicodeScalars.last?.properties.isWhitespace == false {
                        add(decoded.contains("\u{a0}") ? "\u{a0}" : " ")
                        if keepPositions, from < position() {
                            mappings.append(Mapping(bytes: from..<position(), logical: NSRange(location: start, length: 1)))
                        }
                    }
                    return
                }
            }
            guard value.containsByte(38), value.containsByte(59) else {
                let p = count
                literal(value)
                advance(value, mapping: p)
                return
            }
            var raw = value
            raw.withUTF8 { bytes in
                var first = 0
                func line(_ end: Int) {
                    guard first < end else { return }
                    let s = String(decoding: bytes[first..<end], as: UTF8.self)
                    let decoded = EmbeddedHTML.decoded(s)
                    let start = count
                    var cursor = position()
                    literal(decoded)
                    if s.utf8.count == decoded.utf8.count {
                        advance(s, mapping: start)
                    } else {
                        advance(s)
                        if keepPositions {
                            mapLiteral(decoded, logical: NSRange(location: start, length: count - start),
                                       cursor: &cursor, limit: position(), escapes: false)
                        }
                    }
                }
                for i in bytes.indices where bytes[i] == 10 {
                    line(i)
                    add("\n")
                    advance("\n", mapping: count - 1)
                    first = i + 1
                }
                line(bytes.count)
            }
        }
        var summary = false
        var heading: EmbeddedHTML?
        var paragraph = false
        // A soft newline between HTML controls is layout whitespace. Consume
        // the original bytes even when suppressing indentation or joining links.
        func wrappedText(_ value: String) {
            guard !breaks, (heading != nil || paragraph), value.containsByte(10) else {
                return plain(value)
            }
            var rest = value[...]
            while let newline = rest.firstIndex(of: "\n") {
                plain(String(rest[..<newline]))
                let start = rest.index(after: newline)
                let next = rest[start...].firstIndex { $0 != " " && $0 != "\t" } ?? rest.endIndex
                let from = position()
                advance(String(rest[newline..<next]))
                if count > first, body.unicodeScalars.last?.properties.isWhitespace == false,
                    next < rest.endIndex || paragraph {
                    add(" ")
                    if keepPositions && from < position() {
                        mappings.append(Mapping(bytes: from..<position(), logical: NSRange(location: count - 1, length: 1)))
                    }
                }
                rest = rest[next...]
            }
            plain(String(rest))
        }
        try EmbeddedHTML.scan(str, cancelled: cancelled) { part in
            if case .text(let s) = part {
                text(s, htmlPlain: wrappedText) { run, pos, _ in advance(run, mapping: pos) }
                return
            }
            if endByte != nil, case .literal(let raw) = part, !EmbeddedHTML.isComment(raw) {
                let start = count
                add(raw, .mono)
                if joinedCR {
                    advance(raw, mapping: start)
                } else {
                    let from = position()
                    advance(raw)
                    if keepPositions, from < position() {
                        mappings.append(Mapping(bytes: from..<position(), logical: NSRange(location: start, length: count - start)))
                    }
                }
                return
            }
            let from = position()
            advance(part.raw)
            let to = position()
            let start = count
            if case .literal(let s) = part {
                if EmbeddedHTML.isComment(s) { return }
                add(protected.unprotect(s), .mono)
            } else if case .tag(let tag) = part {
                switch tag.name {
                case "h1", "h2", "h3", "h4", "h5", "h6":
                    guard !summary, heading == nil else { return }
                    if count > first {
                        try finish(.raw, through: from)
                        begin()
                    }
                    lower = from
                    heading = tag
                    return
                case "br" where heading != nil && spans.count == 1 && spans[0].range == NSRange(location: first, length: count - first):
                    // A logo above a title is its own picture, not part of
                    // the heading slug or a filename in the outline.
                    if case .image = spans[0].style {
                        try finish(.paragraph, through: to)
                        begin()
                        return
                    }
                    htmlTag(tag)
                case "/h1", "/h2", "/h3", "/h4", "/h5", "/h6":
                    guard let opening = heading, tag.name.dropFirst() == opening.name else { return }
                    heading = nil
                    guard count > first else { return }
                    guard blocks.count < blockLimit else { throw Failure.complexity }
                    anchor(opening, at: first)
                    endHeading(level: Int(opening.name.suffix(1))!, bytes: lower..<max(lower, to))
                    lower = to
                    begin()
                    return
                case "p", "/p":
                    paragraph = tag.name == "p"
                    htmlTag(tag)
                case "span", "/span":
                    // Collapse indentation around inline HTML controls. Keep
                    // authored line breaks in prose, preformatted text and br.
                    hasInlineWrapper = true
                    htmlTag(tag)
                case "details":
                    anchor(tag)
                    // Bound both recursion and the ancestry retained on every
                    // descendant block, even across separate HTML fragments.
                    guard details.count < 80 else { throw Failure.complexity }
                    details.append(false)
                case "summary" where details.last == false && !summary:
                    if count > first && !body.utf8.suffix(body.utf8.count - firstByte).allSatisfy({ $0 <= 32 }) {
                        try finish(.raw, through: from)
                        begin()
                    }
                    anchor(tag)
                    summary = true
                    return
                case "/summary" where summary && details.last == false:
                    try finish(.summary(nextFold), through: to)
                    details[details.count - 1] = true
                    folds.append(nextFold)
                    nextFold += 1
                    summary = false
                    begin()
                    return
                case "/details" where !details.isEmpty:
                    if count > first {
                        try finish(.raw, through: to)
                        begin()
                    }
                    if details.removeLast() { _ = folds.popLast() }
                    summary = false
                    return
                default:
                    htmlTag(tag)
                    if excessiveTags { throw Failure.complexity }
                }
            }
            if keepPositions && count > start && from < to {
                mappings.append(
                    Mapping(bytes: from..<to, logical: NSRange(location: start, length: count - start)))
            }
        }
        if count > first { try finish(.raw, through: bounds.upperBound) }
    }
}
