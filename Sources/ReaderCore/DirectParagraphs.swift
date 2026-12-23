import Foundation
import cmark_gfm
import cmark_gfm_extensions

// Only the direct tree reader is new. Builder still owns the rendered text,
// mappings, spans, block fingerprints and the final snapshot. A partial result
// is never published, even when the last section is the first unsupported one.
extension Builder {
    static func directParagraphs(
        _ parts: [Protection.Section], plan: Protection, source: Source, preserveBreaks: Bool,
        cancelled: @escaping () -> Bool
    ) throws -> Builder? {
        guard plan.changes.isEmpty, plan.tokens.isEmpty, plan.plainRows.isEmpty,
            plan.decodedLines.isEmpty, plan.paragraphs.isEmpty, plan.restoredCount == 0,
            plan.text.containsByte(91), !plan.text.containsByte(60),
            parts.allSatisfy({ part in
                guard case .blocks = part.continuation else { return false }
                return part.references == nil && part.fences.isEmpty
            })
        else { return nil }

        cmark_gfm_core_extensions_ensure_registered()
        let builder = Builder(source, plan, preserveBreaks, cancelled)
        builder.blocks.reserveCapacity(min(plan.starts.count, 32768))
        for part in parts {
            if cancelled() { throw CancellationError() }
            let section = plan.slice(part)
            guard try builder.readParagraphs(section, first: part.lines.lowerBound == 0) else { return nil }
        }
        return builder
    }

    private typealias Node = UnsafeMutablePointer<cmark_node>

    private func readParagraphs(_ section: Protection, first: Bool) throws -> Bool {
        // Same options as swift-markdown with disableSmartOpts. Attach even
        // unsupported extensions so their syntax cannot be mistaken for text.
        guard let parser = cmark_parser_new(CMARK_OPT_TABLE_SPANS | CMARK_OPT_SOURCEPOS) else { return false }
        defer { cmark_parser_free(parser) }
        for name in ["table", "strikethrough", "tasklist"] {
            guard let ext = cmark_find_syntax_extension(name),
                cmark_parser_attach_syntax_extension(parser, ext) != 0 else { return false }
        }
        cmark_parser_feed(parser, section.text, section.text.utf8.count)
        guard let root = cmark_parser_finish(parser) else { return false }
        defer { cmark_node_free(root) }
        if cancelled() { throw CancellationError() }
        guard var node = cmark_node_first_child(root) else { return false }
        // Match Section.confirmedStart for an unprefixed paragraph section.
        guard first || (cmark_node_get_start_line(node) == 1 && cmark_node_get_start_column(node) == 1)
        else { return false }
        protected = section
        while true {
            if cancelled() { throw CancellationError() }
            guard cmark_node_get_type(node) == CMARK_NODE_PARAGRAPH, let bytes = directRange(node) else { return false }
            guard blocks.count < blockLimit else { throw Failure.complexity }
            begin()
            guard try directChildren(node, depth: 0) else { return false }
            end(.paragraph, bytes: bytes)
            guard let next = cmark_node_next(node) else { return true }
            node = next
        }
    }

    // Sections here have no edits or synthetic prefix. Their line starts
    // already point at absolute UTF-8 offsets. Refuse ambiguous source ranges.
    private func directRange(_ node: Node) -> Range<Int>? {
        let line = Int(cmark_node_get_start_line(node))
        let column = Int(cmark_node_get_start_column(node))
        let last = Int(cmark_node_get_end_column(node))
        guard line > 0, line <= protected.starts.count, column > 0, last >= column,
            cmark_node_get_start_line(node) == cmark_node_get_end_line(node) else { return nil }
        let start = protected.starts[line - 1]
        guard start + last <= source.text.utf8.count else { return nil }
        return (start + column - 1)..<(start + last)
    }

    private func directChildren(_ parent: Node, depth: Int) throws -> Bool {
        guard depth <= 64 else { return false }
        var child = cmark_node_first_child(parent)
        while let node = child {
            if cancelled() { throw CancellationError() }
            let start = count
            switch cmark_node_get_type(node) {
            case CMARK_NODE_TEXT:
                guard let bytes = directRange(node), let literal = cmark_node_get_literal(node) else { return false }
                mappedText(String(cString: literal), bytes: bytes)
            case CMARK_NODE_EMPH, CMARK_NODE_STRONG:
                guard try directChildren(node, depth: depth + 1) else { return false }
                mark(start, cmark_node_get_type(node) == CMARK_NODE_STRONG ? .strong : .italic)
            case CMARK_NODE_LINK:
                guard !inLink, let destination = cmark_node_get_url(node) else { return false }
                inLink = true
                guard try directChildren(node, depth: depth + 1) else { return false }
                inLink = false
                mark(start, .link(String(cString: destination)))
            default: return false
            }
            child = cmark_node_next(node)
        }
        return true
    }
}
