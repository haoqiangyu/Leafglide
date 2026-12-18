import AppKit
import ReaderCore

/// The full-document AX range space is the same UTF-16 space as the reader.
/// No hidden NSTextView or second attributed copy of the document is needed.
final class AccessibleDocument: NSAccessibilityElement, NSAccessibilityElementProtocol {
    weak var reader: ReadingView?
    private let missing = NSRange(location: NSNotFound, length: 0)
    private var navigation: DocumentRotors?
    func reset() {
        navigation = nil
    }
    override func isAccessibilitySelectorAllowed(_ selector: Selector) -> Bool {
        // Expose selection and focus, never a setter for document contents.
        switch NSStringFromSelector(selector) {
        case "setAccessibilityValue:", "setAccessibilitySelectedText:": return false
        default: return super.isAccessibilitySelectorAllowed(selector)
        }
    }
    override func accessibilityIdentifier() -> String { "Leafglide.Document" }
    override func accessibilityRole() -> NSAccessibility.Role? { .textArea }
    override func accessibilityParent() -> Any? { reader?.page }
    override func accessibilityLabel() -> String? {
        guard let reader else { return nil }
        return reader.model.source
            ? reader.style.label("Markdown 源码", "Markdown source") : reader.style.label("全文", "Full document")
    }
    override func accessibilityCustomRotors() -> [NSAccessibilityCustomRotor] {
        guard let reader, let doc = reader.doc, !reader.model.source, !reader.model.pieces.isEmpty else {
            return []
        }
        if navigation == nil {
            navigation = DocumentRotors(self, doc, reader.style)
        }
        return navigation?.rotors ?? []
    }
    override func accessibilityNumberOfCharacters() -> Int { reader?.model.text.length ?? 0 }
    override func accessibilityValue() -> Any? { reader?.model.text }
    override func accessibilitySelectedText() -> String? { reader?.selectedText }
    override func accessibilitySelectedTextRange() -> NSRange { reader?.selection ?? NSRange() }
    override func accessibilitySelectedTextRanges() -> [NSValue]? {
        [NSValue(range: accessibilitySelectedTextRange())]
    }
    override func accessibilityVisibleCharacterRange() -> NSRange {
        guard let reader, !reader.model.pieces.isEmpty else { return NSRange() }
        let first = reader.model.at(reader.viewport.minY)
        let last = reader.model.at(reader.viewport.maxY)
        return NSUnionRange(reader.model.pieces[first].range, reader.model.pieces[last].range)
    }
    override func accessibilityString(for range: NSRange) -> String? {
        guard let reader, valid(range) else { return nil }
        if reader.model.source, let doc = reader.doc { return doc.source.substring(range) }
        return reader.model.text.substring(with: range)
    }
    // Keep the UTF-16 offsets stable. Small range requests receive speech
    // annotations. Bulk clients retain the full text without tens of thousands
    // of attributed objects. Rotors address both sizes without this copy.
    override func accessibilityAttributedString(for range: NSRange) -> NSAttributedString? {
        guard let value = accessibilityString(for: range) else { return nil }
        guard let v = reader, let doc = v.doc, !v.model.source, !doc.blocks.isEmpty,
            range.length > 0, range.length <= 8192
        else { return NSAttributedString(string: value) }
        let text = NSMutableAttributedString(string: value)
        func note(_ part: NSRange, _ label: String) {
            var r = NSIntersectionRange(range, part)
            guard r.length > 0 else { return }
            r.location -= range.location
            text.addAttribute(.accessibilityCustomText, value: [label], range: r)
        }
        let s = v.style
        for i in doc.block(at: range.location)...doc.block(at: NSMaxRange(range) - 1) {
            let b = doc.blocks[i]
            switch b.kind {
            case .heading(let n): note(b.range, s.label("\(n) 级标题", "Heading \(n)"))
            case .code(let lang): note(b.range, s.label("代码块 ", "Code block ") + lang)
            case .diagram: note(b.range, s.label("Mermaid 图表，可查看源码", "Mermaid diagram, source available"))
            case .table(let grid):
                if !grid.rows.isEmpty {
                    let first = grid.rows.indices.floorIndex(range.location) {
                        grid.rows.bounds(of: $0)?.location ?? 0
                    }
                    for row in first..<grid.rows.count {
                        guard let r = grid.rows.bounds(of: row), r.location < NSMaxRange(range) else { break }
                        note(
                            r,
                            s.label(
                                "表格第 \(row+1) 行，\(grid.align.count) 列",
                                "Table row \(row+1), \(grid.align.count) columns"))
                    }
                }
            default: break
            }
            for span in b.visibleSpans(in: range) {
                switch span.style {
                case .footnote(let n, let definition): note(span.range, s.footnoteLabel(n, definition))
                case .link: note(span.range, s.label("链接", "Link"))
                case .image: note(span.range, s.label("图片", "Image"))
                case .math(let tex): note(span.range, s.label("公式 ", "Equation ") + Resources.formulaText(tex))
                default: break
                }
            }
        }
        return text
    }

    override func isAccessibilityFocused() -> Bool {
        guard let v = reader else { return false }
        return v.window?.firstResponder === v.page
    }
    override func setAccessibilityFocused(_ focused: Bool) {
        if focused { reader?.takeFocus() }
    }
    override func accessibilityPerformPress() -> Bool {
        guard let v = reader, let doc = v.doc, !v.model.source, !doc.blocks.isEmpty else {
            return false
        }
        let r = v.selection
        let b = doc.blocks[doc.block(at: r.location)]
        for span in b.visibleSpans(in: NSRange(location: r.location, length: 1)) {
            if NSMaxRange(r) <= NSMaxRange(span.range), v.activateLink(span) { return true }
        }
        return false
    }
    override func accessibilityHelp() -> String? {
        guard let v = reader, let doc = v.doc, !v.model.source, !doc.blocks.isEmpty else { return nil }
        let pos = v.selection.location
        let b = doc.blocks[doc.block(at: pos)]
        guard case .table(let grid) = b.kind, !grid.rows.isEmpty else { return nil }
        let row = grid.rows.indices.floorIndex(pos) { grid.rows.bounds(of: $0)?.location ?? 0 }
        guard let col = grid.rows.column(row: row, at: pos) else { return nil }
        var title = v.style.label("第 \(row+1) 行，第 \(col+1) 列", "Row \(row+1), column \(col+1)")
        if row > 0, var part = grid.rows.cell(row: 0, column: col), part.length > 0 {
            if part.length > 120 {
                part.length = 120
                part = doc.body.rangeOfComposedCharacterSequences(for: part)
            }
            title += " · " + doc.body.substring(with: part)
        }
        if grid.rows.cell(row: row, column: col)?.length == 0 { title += v.style.label(" · 空白", " · Empty") }
        return title
    }

    override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? {
        guard let v = reader, let doc = v.doc, !v.model.source, !doc.blocks.isEmpty else { return nil }
        let pos = v.selection.location
        let index = doc.block(at: pos)
        let b = doc.blocks[index]
        guard NSLocationInRange(pos, b.range) || (pos == NSMaxRange(b.range) && v.selection.length == 0) else {
            return nil
        }
        let revision = doc.revision
        let style = v.style
        var actions = [NSAccessibilityCustomAction]()
        func action(_ label: String, _ work: @escaping (ReadingView) -> Bool) {
            actions.append(
                NSAccessibilityCustomAction(name: label) { [weak v] in
                    guard let v, v.doc?.revision == revision, !v.model.source else { return false }
                    return work(v)
                })
        }
        func copy(_ part: NSRange, _ label: String, _ kind: ReadingView.CopyKind) {
            action(label) { reader in
                reader.copyRange(part, as: kind)
                return true
            }
        }
        for span in b.visibleSpans(in: NSRange(location: pos, length: 1)) {
            switch span.style {
            case .footnote(let n, let definition):
                action(style.footnoteLabel(n, definition)) { $0.activateLink(span) }
            case .link(let target):
                action(style.label("打开链接", "Open link")) { reader in
                    guard let open = reader.onLink else { return false }
                    open(target)
                    return true
                }
            case .math:
                copy(span.range, style.label("复制 TeX", "Copy TeX"), .formula)
                let location = span.range.location
                action(style.label("查看完整公式源码", "View full formula source")) { reader in
                    guard let show = reader.onShowFormula else { return false }
                    show(location)
                    return true
                }
            default: break
            }
        }
        switch b.kind {
        case .diagram, .code:
            if case .diagram = b.kind {
                copy(b.range, style.label("复制图表源码", "Copy diagram source"), .diagram)
            } else {
                copy(b.range, style.label("复制代码", "Copy code"), .code)
            }
            action(style.label("查看源码", "View source")) { reader in
                guard let show = reader.onShowSource else { return false }
                show(index)
                return true
            }
        case .table(let grid):
            if !grid.rows.isEmpty {
                let row = grid.rows.indices.floorIndex(pos) { grid.rows.bounds(of: $0)?.location ?? 0 }
                if let col = grid.rows.column(row: row, at: pos), let cell = grid.rows.cell(row: row, column: col) {
                    if cell.length > 0 { copy(cell, style.label("复制单元格", "Copy cell"), .cell) }
                    func move(_ label: String, _ r: Int, _ c: Int) {
                        guard let next = grid.rows.cell(row: r, column: c) else { return }
                        action(label) { reader in
                            guard reader.selection.location == pos else { return false }
                            return reader.selectAccessibleCell(next) && reader.doc?.revision == revision
                        }
                    }
                    move(style.label("上一列", "Previous column"), row, col - 1)
                    move(style.label("下一列", "Next column"), row, col + 1)
                    move(style.label("上一行", "Previous row"), row - 1, col)
                    move(style.label("下一行", "Next row"), row + 1, col)
                }

                if let r = grid.rows.bounds(of: row) { copy(r, style.label("复制行", "Copy row"), .row) }
            }
            copy(b.range, style.label("复制表格", "Copy table"), .spreadsheet)
            action(style.label("复制 Markdown 表格", "Copy Markdown table")) { reader in
                guard case .table(let table) = reader.doc.blocks[index].kind else { return false }
                reader.copyTable(table)
                return true
            }
        default: break
        }
        return actions.isEmpty ? nil : actions
    }

    override func accessibilityLine(for index: Int) -> Int {
        guard let v = reader, v.doc != nil, index >= 0, index <= v.model.text.length else { return NSNotFound }
        if v.model.source { return v.doc.source.lineOffsets.floorIndex(index) }
        return v.doc.bodyLines.line(at: index)
    }
    override func accessibilityRange(forLine line: Int) -> NSRange {
        guard let v = reader, let doc = v.doc, line >= 0 else { return missing }
        let length = v.model.text.length
        if v.model.source {
            let offsets = doc.source.lineOffsets
            guard offsets.indices.contains(line) else { return missing }
            let end = line + 1 < offsets.count ? offsets[line + 1] : length
            return NSRange(location: offsets[line], length: end - offsets[line])
        }
        return doc.bodyLines.range(of: line) ?? missing
    }
    override func accessibilityInsertionPointLineNumber() -> Int {
        accessibilityLine(for: reader?.focus ?? 0)
    }
    override func accessibilityRange(for index: Int) -> NSRange {
        guard let t = reader?.model.text, index >= 0, index <= t.length else { return missing }
        if index == t.length { return NSRange(location: index, length: 0) }
        return t.rangeOfComposedCharacterSequence(at: index)
    }
    override func accessibilityRange(for point: NSPoint) -> NSRange {
        guard let v = reader, let w = v.window, accessibilityFrame().contains(point) else { return missing }
        let local = v.page.convert(w.convertPoint(fromScreen: point), from: nil)
        return accessibilityRange(for: v.hit(local).0)
    }
    override func accessibilityFrame(for range: NSRange) -> NSRect {
        guard valid(range), let v = reader, let w = v.window, !v.model.pieces.isEmpty else { return .zero }
        if range.length == 0, range == v.cell, let marker = v.cellOutline, marker.window === w {
            let visible = marker.convert(marker.visibleRect, to: v.page).intersection(v.viewport)
            if !visible.isEmpty { return w.convertToScreen(v.page.convert(visible, to: nil)) }
        }
        var frame = NSRect.null
        for tile in v.tiles.values where tile.frame.intersects(v.viewport) || tile.bandWidth > 0 {
            if tile.texts.isEmpty && NSIntersectionRange(tile.piece.range, range).length > 0 {
                frame = frame.union(tile.convert(tile.bounds, to: v.page))
            }
            for run in tile.texts {
                let part = NSIntersectionRange(range, run.range)
                if part.length > 0 {
                    run.segments(part) { frame = frame.union(run.convert($0, to: v.page)) }
                } else if range.length == 0 && range.location >= run.range.location
                    && range.location <= NSMaxRange(run.range)
                {
                    var rect = run.rect(at: range.location)
                    if range.location == NSMaxRange(run.range) { rect.origin.x = rect.maxX }
                    rect.size.width = 1
                    frame = frame.union(run.convert(rect, to: v.page))
                }
            }
        }
        let clipped = frame.intersection(v.viewport)
        guard !clipped.isEmpty else { return .zero }
        return w.convertToScreen(v.page.convert(clipped, to: nil))
    }
    override func setAccessibilitySelectedTextRange(_ range: NSRange) {
        guard let v = reader, let doc = v.doc, valid(range), !v.model.pieces.isEmpty else { return }
        let text = v.model.text
        let r =
            range.length == 0
            ? NSRange(location: accessibilityRange(for: range.location).location, length: 0)
            : text.rangeOfComposedCharacterSequences(for: range)
        var start = r.location
        var end = NSMaxRange(r)
        var cell: NSRange?
        if !v.model.source && !doc.blocks.isEmpty {
            let first = doc.block(at: start)
            let last = doc.block(at: max(start, end - 1))
            if case .table(let grid) = doc.blocks[first].kind,
                NSLocationInRange(start, doc.blocks[first].range)
                    || (r.length == 0 && start == NSMaxRange(doc.blocks[first].range))
            {
                if first == last, !grid.rows.isEmpty {
                    let row = grid.rows.indices.floorIndex(start) { grid.rows.bounds(of: $0)?.location ?? 0 }
                    cell = grid.rows[row].first { start >= $0.location && end <= NSMaxRange($0) }
                } else {
                    start = doc.blocks[first].range.location
                }
            }
            if first != last, case .table = doc.blocks[last].kind,
                NSLocationInRange(end - 1, doc.blocks[last].range)
            {
                end = NSMaxRange(doc.blocks[last].range)
            }
        }
        v.jump(to: start, flash: false)
        v.cell = cell
        v.base = start
        v.focus = end
        // A collapsed selection can synchronously publish a new revision.
        v.changedSelection()
    }
    override func accessibilityFrame() -> NSRect {
        guard let reader, let w = reader.window else { return .zero }
        return w.convertToScreen(reader.scrollView.convert(reader.scrollView.bounds, to: nil))
    }
    private func valid(_ range: NSRange) -> Bool {
        range.location >= 0 && range.length >= 0 && range.location <= accessibilityNumberOfCharacters()
            && range.length <= accessibilityNumberOfCharacters() - range.location
    }
}
