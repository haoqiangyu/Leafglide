import Foundation
import cmark_gfm
import cmark_gfm_extensions

extension Protection {
    var canReadDirectly: Bool {
        // Keep decoded dense lines on the path which verifies their placeholders.
        // HTML may span adjacent blocks. Reject it before building a second tree.
        decodedLines.isEmpty && !text.containsByte(60)
    }
}

extension Builder {
    // A nil result means no writes. Never catch cancellation or resource errors
    // as a syntax miss. The caller can retry just this independent section.
    func appendDirectSection(_ section: Protection, part: Protection.Section?, initialCount: Int) throws -> Int? {
        if cancelled() { throw CancellationError() }
        cmark_gfm_core_extensions_ensure_registered()
        guard let parser = cmark_parser_new(CMARK_OPT_TABLE_SPANS | CMARK_OPT_SOURCEPOS) else { return nil }
        defer { cmark_parser_free(parser) }
        for name in ["table", "strikethrough", "tasklist"] {
            guard let ext = cmark_find_syntax_extension(name),
                cmark_parser_attach_syntax_extension(parser, ext) != 0 else { return nil }
        }
        cmark_parser_feed(parser, section.text, section.text.utf8.count)
        guard let root = cmark_parser_finish(parser) else { return nil }
        defer { cmark_node_free(root) }
        if cancelled() { throw CancellationError() }
        let shortLines = source.lineLengthBound <= 64 && section.changes.isEmpty && !section.text.containsByte(33)
        let tree = DirectTree(builder: self, section: section, shortLines: shortLines)
        guard let count = try tree.check(root, part: part) else { return nil }
        guard initialCount + count <= blockLimit else { throw Failure.complexity }
        if part == nil { blocks.reserveCapacity(initialCount + count) }
        protected = section
        try tree.write(root)
        return count
    }
}

// All pointers are borrowed from the same tree. Check the complete shape
// before touching shared heading IDs, output buffers or source mappings.
private struct DirectTree {
    typealias Node = UnsafeMutablePointer<cmark_node>
    let builder: Builder
    let section: Protection
    let shortLines: Bool

    private func children(_ parent: Node) -> UnfoldSequence<Node, Node?> {
        sequence(state: cmark_node_first_child(parent)) { next in
            guard let node = next else { return nil }
            next = cmark_node_next(node)
            return node
        }
    }

    // Mirrors CommonMarkConverter.range, including the delimiters omitted
    // from cmark's code span columns. Line starts are absolute after slicing.
    @inline(__always) private func bytes(_ node: Node, ticks: Int = 0) -> Range<Int>? {
        let first = Int(cmark_node_get_start_line(node))
        let last = Int(cmark_node_get_end_line(node))
        let column = Int(cmark_node_get_start_column(node))
        let end = Int(cmark_node_get_end_column(node))
        guard first > 0, first <= last, column > 0, end >= 0 else { return nil }
        guard first < last || column - ticks <= end + 1 + ticks else { return nil }
        if first == last, section.changes.isEmpty, last <= section.starts.count {
            let base = section.starts[first - 1]
            let lower = base + max(0, column - ticks - 1)
            let upper = base + end + ticks
            if upper <= builder.source.text.utf8.count { return lower..<upper }
        }
        func offset(_ line: Int, _ byte: Int) -> Int {
            let base = line <= section.starts.count ? section.starts[line - 1]
                : (section.uncompressedLength ?? section.text.utf8.count)
            return min(builder.source.text.utf8.count, section.originalOffset(base + max(0, byte)))
        }
        let lower = offset(first, column - ticks - 1)
        return lower..<max(lower, offset(last, end + ticks))
    }

    private func table(_ node: Node) -> Bool {
        strcmp(cmark_node_get_type_string(node), "table") == 0
    }

    func check(_ root: Node, part: Protection.Section?) throws -> Int? {
        guard let first = cmark_node_first_child(root) else { return nil }
        if let part, part.lines.lowerBound != 0 {
            guard cmark_node_get_start_line(first) == 1, cmark_node_get_start_column(first) == 1 else { return nil }
            switch cmark_node_get_type(first) {
            case CMARK_NODE_PARAGRAPH, CMARK_NODE_HEADING, CMARK_NODE_THEMATIC_BREAK: break
            default: guard table(first) else { return nil }
            }
        }
        var total = 0, tables = 0, paragraphs = 0, fence = 0
        let fences = part?.fences ?? []
        for node in children(root) {
            if builder.cancelled() { throw CancellationError() }
            total += 1
            let line = Int(cmark_node_get_start_line(node))
            switch cmark_node_get_type(node) {
            case CMARK_NODE_PARAGRAPH, CMARK_NODE_HEADING:
                if !section.paragraphs.isEmpty, section.paragraphs[line] != nil {
                    guard cmark_node_get_type(node) == CMARK_NODE_PARAGRAPH,
                        cmark_node_get_start_column(node) == 1, cmark_node_get_end_line(node) == line,
                        let text = cmark_node_first_child(node), cmark_node_next(text) == nil,
                        cmark_node_get_type(text) == CMARK_NODE_TEXT,
                        cmark_node_get_start_line(text) == line, cmark_node_get_end_line(text) == line,
                        cmark_node_get_start_column(text) == 1,
                        cmark_node_get_end_column(text) == cmark_node_get_end_column(node)
                    else { return nil }
                    paragraphs += 1
                }
                // No HTML or image opener can occur here. With the three
                // registered extensions all remaining inline types are supported.
                // One short physical line also bounds nesting without a second walk.
                if !shortLines || cmark_node_get_end_line(node) != line {
                    guard try checkInline(node) else { return nil }
                }
            case CMARK_NODE_THEMATIC_BREAK: break
            case CMARK_NODE_CODE_BLOCK:
                guard cmark_node_get_literal(node) != nil else { return nil }
                if fence < fences.count {
                    let expected = fences[fence]
                    let end = Int(cmark_node_get_end_line(node))
                    if end >= expected.lowerBound {
                        guard cmark_node_get_start_column(node) == 1, line == expected.lowerBound,
                            end == expected.upperBound else { return nil }
                        fence += 1
                    }
                }
            case CMARK_NODE_BLOCK_QUOTE:
                guard try checkQuote(node) else { return nil }
            case CMARK_NODE_LIST:
                guard try checkList(node, depth: 1) else { return nil }
            default:
                guard table(node), let header = cmark_node_first_child(node),
                    cmark_gfm_extensions_get_table_row_is_header(header) != 0,
                    cmark_gfm_extensions_get_table_alignments(node) != nil else { return nil }
                var rows = 0
                for row in children(node) {
                    if builder.cancelled() { throw CancellationError() }
                    for cell in children(row) {
                        guard try checkInline(cell) else { return nil }
                    }
                    rows += 1
                }
                if let group = section.plainTable(at: line) {
                    guard cmark_node_get_start_column(node) == 1,
                        cmark_node_get_end_line(node) == line + 1 + group.retained, rows == group.retained + 1,
                        cmark_gfm_extensions_get_table_columns(node) == group.columns else { return nil }
                    tables += 1
                }
            }
        }
        guard paragraphs == section.paragraphs.count, tables == section.plainRows.count, fence == fences.count
        else { return nil }
        return total
    }

    private func checkQuote(_ block: Node) throws -> Bool {
        for p in children(block) {
            if builder.cancelled() { throw CancellationError() }
            guard cmark_node_get_type(p) == CMARK_NODE_PARAGRAPH, try checkInline(p) else { return false }
        }
        return true
    }

    // Match Builder.walkList's depth, numbering, and first-child marker.
    // A quote may contain paragraphs only. Reject other blocks before writing.
    private func checkList(_ list: Node, depth: Int) throws -> Bool {
        guard depth <= 80 else { return false }
        for item in children(list) {
            if builder.cancelled() { throw CancellationError() }
            guard cmark_node_get_type(item) == CMARK_NODE_ITEM, let first = cmark_node_first_child(item),
                cmark_node_get_type(first) == CMARK_NODE_PARAGRAPH || cmark_node_get_type(first) == CMARK_NODE_BLOCK_QUOTE
            else { return false }
            for child in children(item) {
                switch cmark_node_get_type(child) {
                case CMARK_NODE_PARAGRAPH:
                    guard try checkInline(child) else { return false }
                case CMARK_NODE_BLOCK_QUOTE:
                    guard try checkQuote(child) else { return false }
                case CMARK_NODE_LIST:
                    guard try checkList(child, depth: depth + 1) else { return false }
                default: return false
                }
            }
        }
        return true
    }

    private func writeList(_ list: Node, depth: Int) throws {
        let ordered = cmark_node_get_list_type(list) == CMARK_ORDERED_LIST
        let start = Int(cmark_node_get_list_start(list))
        for (index, item) in children(list).enumerated() {
            if builder.cancelled() { throw CancellationError() }
            var prefix: String
            if strcmp(cmark_node_get_type_string(item), "tasklist") == 0 {
                prefix = cmark_gfm_extensions_get_tasklist_item_checked(item) ? "☑ " : "☐ "
            } else {
                prefix = ordered ? "\(start + index). " : "• "
            }
            for child in children(item) {
                switch cmark_node_get_type(child) {
                case CMARK_NODE_LIST: try writeList(child, depth: depth + 1)
                case CMARK_NODE_BLOCK_QUOTE: try quote(child, prefix: prefix)
                default: try paragraph(child, kind: .list(depth), prefix: prefix)
                }
                prefix = ""
            }
        }
    }

    private func checkInline(_ parent: Node, depth: Int = 0) throws -> Bool {
        guard depth <= 64 else { return false }
        var remaining = 0
        for node in children(parent) {
            if remaining == 0 {
                if builder.cancelled() { throw CancellationError() }
                remaining = 256
            }
            remaining -= 1
            switch cmark_node_get_type(node) {
            case CMARK_NODE_TEXT, CMARK_NODE_CODE, CMARK_NODE_SOFTBREAK, CMARK_NODE_LINEBREAK: continue
            case CMARK_NODE_EMPH, CMARK_NODE_STRONG, CMARK_NODE_LINK, CMARK_NODE_IMAGE: break
            default:
                guard strcmp(cmark_node_get_type_string(node), "strikethrough") == 0 else { return false }
            }
            guard try checkInline(node, depth: depth + 1) else { return false }
        }
        return true
    }

    // swift-markdown's plainText keeps delimiters for inline code and
    // strikethrough, but strips emphasis and link destinations. This is used
    // only for image alternatives and ambiguous alert prefixes.
    private func plainText(_ parent: Node) throws -> String {
        var result = ""
        func append(_ parent: Node) throws {
            for node in children(parent) {
                if builder.cancelled() { throw CancellationError() }
                switch cmark_node_get_type(node) {
                case CMARK_NODE_TEXT: result += String(cString: cmark_node_get_literal(node))
                case CMARK_NODE_CODE: result += "`" + String(cString: cmark_node_get_literal(node)) + "`"
                case CMARK_NODE_SOFTBREAK: result += " "
                case CMARK_NODE_LINEBREAK: result += "\n"
                case CMARK_NODE_EMPH, CMARK_NODE_STRONG, CMARK_NODE_LINK, CMARK_NODE_IMAGE:
                    try append(node)
                default:
                    // checkInline already verified the extension type.
                    result += "~"
                    try append(node)
                    result += "~"
                }
            }
        }
        try append(parent)
        return result
    }

    private func quote(_ block: Node, prefix: String = "") throws {
        var alert = ""
        if let first = cmark_node_first_child(block), let child = cmark_node_first_child(first) {
            if cmark_node_get_type(child) != CMARK_NODE_TEXT || cmark_node_get_literal(child).pointee == 91 {
                alert = Builder.alertName(try plainText(first))
            }
        }
        for p in children(block) {
            if !alert.isEmpty { builder.alertMarker = "[!" + alert + "]" }
            // As in Builder.walk, a quote in first position passes its
            // marker to each paragraph. A later quote has no list marker.
            try paragraph(p, kind: .quote(alert), prefix: prefix)
            builder.alertMarker = nil
        }
    }

    private func image(_ node: Node) throws {
        let start = builder.count
        let first = cmark_node_first_child(node)
        let alt: String
        if let first, cmark_node_get_type(first) == CMARK_NODE_TEXT, cmark_node_next(first) == nil {
            alt = String(cString: cmark_node_get_literal(first))
        } else {
            alt = try plainText(node)
        }
        let label = section.unprotect(alt)
        builder.addImage(path: section.unprotect(String(cString: cmark_node_get_url(node))), alt: label)
        func edge(_ child: Node) -> Range<Int> {
            let ticks = cmark_node_get_type(child) == CMARK_NODE_CODE ? Int(cmark_node_get_backtick_count(child)) : 0
            return bytes(child, ticks: ticks) ?? 0..<0
        }
        if builder.keepPositions, !label.isEmpty, let first, let last = cmark_node_last_child(node) {
            let lower = edge(first).lowerBound
            let upper = edge(last).upperBound
            if lower < upper {
                builder.mappings.append(Mapping(bytes: lower..<upper, logical: NSRange(location: start, length: builder.count - start)))
            }
        }
    }

    func write(_ root: Node) throws {
        for node in children(root) {
            if builder.cancelled() { throw CancellationError() }
            switch cmark_node_get_type(node) {
            case CMARK_NODE_PARAGRAPH:
                try paragraph(node)
                if !section.paragraphs.isEmpty, let lines = section.paragraphs[Int(cmark_node_get_start_line(node))] {
                    try builder.restoreParagraphs(lines)
                }
            case CMARK_NODE_HEADING:
                builder.begin()
                try inline(node)
                builder.endHeading(level: Int(cmark_node_get_heading_level(node)), bytes: bytes(node) ?? 0..<0)
            case CMARK_NODE_THEMATIC_BREAK:
                builder.begin()
                builder.add("\n")
                builder.end(.rule, bytes: bytes(node) ?? 0..<0)
            case CMARK_NODE_CODE_BLOCK:
                builder.begin()
                let info = cmark_node_get_fence_info(node).map { String(cString: $0) } ?? ""
                try builder.endCodeBlock(info: info, code: String(cString: cmark_node_get_literal(node)), bytes: bytes(node) ?? 0..<0)
            case CMARK_NODE_BLOCK_QUOTE:
                try quote(node)
            case CMARK_NODE_LIST:
                try writeList(node, depth: 1)
            default:
                let columns = Int(cmark_gfm_extensions_get_table_columns(node))
                let alignment = cmark_gfm_extensions_get_table_alignments(node)!
                let align = (0..<columns).map { alignment[$0] == 99 ? 1 : alignment[$0] == 114 ? 2 : 0 }
                builder.begin()
                let head = cmark_node_first_child(node)!
                let items = children(node).dropFirst()
                let middle = section.plainTable(at: Int(cmark_node_get_start_line(node)))
                try builder.writeTable(align: align, middle: middle, bytes: bytes(node) ?? 0..<0, head: head, items: items,
                                       bodyCount: items.reduce(0) { n, _ in n + 1 }) { row, rows, widths in
                    if !rows.isEmpty { builder.add("\n") }
                    for (index, cell) in children(row).enumerated() {
                        if index > 0 { builder.add("\t") }
                        let start = builder.count
                        try inline(cell)
                        let length = builder.count - start
                        rows.appendCell(start, length)
                        if index < widths.count { widths[index] = max(widths[index], length) }
                    }
                    rows.endRow()
                }
            }
        }
    }

    private func paragraph(_ node: Node, kind: Kind = .paragraph, prefix: String = "") throws {
        guard builder.blocks.count < builder.blockLimit else { throw Failure.complexity }
        builder.begin()
        if !prefix.isEmpty { builder.add(prefix, .marker) }
        try inline(node)
        builder.end(kind, bytes: bytes(node) ?? 0..<0)
    }

    private func inline(_ parent: Node) throws {
        var child = cmark_node_first_child(parent)
        while let node = child {
            child = cmark_node_next(node)
            if builder.cancelled() { throw CancellationError() }
            let start = builder.count
            switch cmark_node_get_type(node) {
            case CMARK_NODE_TEXT:
                let value = String(cString: cmark_node_get_literal(node))
                builder.inlineText(value, range: bytes(node))
            case CMARK_NODE_CODE:
                let ticks = Int(cmark_node_get_backtick_count(node))
                builder.inlineCode(String(cString: cmark_node_get_literal(node)), bytes: bytes(node, ticks: ticks) ?? 0..<0)
            case CMARK_NODE_SOFTBREAK: builder.softBreak()
            case CMARK_NODE_LINEBREAK: builder.add("\n")
            case CMARK_NODE_LINK:
                let nested = builder.inLink
                builder.inLink = true
                try inline(node)
                builder.inLink = nested
                if !nested {
                    let url = String(cString: cmark_node_get_url(node))
                    builder.mark(start, .link(section.unprotect(url)))
                }
            case CMARK_NODE_IMAGE:
                try image(node)
            default:
                try inline(node)
                let kind = cmark_node_get_type(node)
                builder.mark(start, kind == CMARK_NODE_STRONG ? .strong : kind == CMARK_NODE_EMPH ? .italic : .strike)
            }
        }
    }
}
