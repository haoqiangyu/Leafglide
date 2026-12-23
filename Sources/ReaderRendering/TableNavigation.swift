import AppKit
import ReaderCore

// The menu has no explicit target. Text fields, other windows and the source
// view never borrow a table selection from a background reader.
enum TableCommand: Int {
    case select = 1, left, right, up, down, copyCell, copyRow, spreadsheet, markdown
    var step: (row: Int, column: Int) {
        switch self {
        case .left: return (0, -1)
        case .right: return (0, 1)
        case .up: return (-1, 0)
        case .down: return (1, 0)
        default: return (0, 0)
        }
    }
}

extension ReadingView {
    public static func tableMenu(chinese: Bool) -> NSMenu {
        tableMenu(language: chinese ? .chinese : .english)
    }

    public static func tableMenu(language: ReaderLanguage) -> NSMenu {
        let menu = NSMenu(title: language.text("表格", "Table"))
        func add(_ command: TableCommand, _ zh: String, _ en: ReaderMessage, key: String = "") {
            let item = menu.addItem(
                withTitle: language.text(zh, en), action: #selector(Page.performTableCommand(_:)), keyEquivalent: key)
            item.tag = command.rawValue
            if !key.isEmpty { item.keyEquivalentModifierMask = [.command, .option] }
        }
        add(.select, "选中单元格", "Select cell", key: "k")
        add(.left, "上一列", "Previous column", key: "\u{f702}")
        add(.right, "下一列", "Next column", key: "\u{f703}")
        add(.up, "上一行", "Previous row", key: "\u{f700}")
        add(.down, "下一行", "Next row", key: "\u{f701}")
        menu.addItem(.separator())
        add(.copyCell, "复制单元格", "Copy cell")
        add(.copyRow, "复制行", "Copy row")
        add(.spreadsheet, "复制为电子表格（TSV）", "Copy for spreadsheets (TSV)")
        add(.markdown, "复制为 Markdown 表格", "Copy as Markdown table")
        return menu
    }
}

extension Page {
    @objc func performTableCommand(_ sender: NSMenuItem) {
        guard let command = TableCommand(rawValue: sender.tag), window?.firstResponder === self else { return }
        owner?.performTableCommand(command)
    }
}

final class CellOutline: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func isAccessibilityElement() -> Bool { false }
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.borderWidth = 1.5
        layer?.cornerRadius = 5
    }
    required init?(coder: NSCoder) { fatalError() }
}

private struct TableTarget {
    let block: Int
    let grid: Grid
    let row: Int
    let column: Int
    let range: NSRange

    init?(_ block: Int, _ grid: Grid, row: Int, column: Int) {
        guard let range = grid.rows.cell(row: row, column: column) else { return nil }
        self.block = block
        self.grid = grid
        self.row = row
        self.column = column
        self.range = range
    }
}

extension ReadingView {
    private func tableCell(at offset: Int) -> TableTarget? {
        guard let doc, !doc.blocks.isEmpty, !model.source, model.hasTables else { return nil }
        let index = doc.block(at: offset)
        guard case .table(let grid) = doc.blocks[index].kind, !grid.rows.isEmpty else { return nil }
        let row = grid.rows.indices.floorIndex(offset) { grid.rows.bounds(of: $0)?.location ?? 0 }
        guard let column = grid.rows.column(row: row, at: offset) else { return nil }
        return TableTarget(index, grid, row: row, column: column)
    }

    private func entryCell() -> TableTarget? {
        // A jump to a search hit should enter that exact cell. Otherwise
        // start at the first visible row and the current horizontal offset.
        let first = model.at(viewport.minY + 1)
        let last = model.at(viewport.maxY - 1)
        if selection.length == 0, (first...last).contains(model.index(focus)),
            let target = tableCell(at: focus), isVisible(target) { return target }
        for index in first...last {
            let piece = model.pieces[index]
            guard piece.block >= 0, case .table(let grid) = doc.blocks[piece.block].kind else { continue }
            var column = piece.stackedColumn ?? 0
            if piece.stackedColumn == nil, let x = horizontal[piece.block], x > 0 {
                column = columns(for: piece.block, grid: grid).index(at: x + 12)
            }
            return TableTarget(piece.block, grid, row: piece.row, column: column)
        }
        return nil
    }

    private func isVisible(_ target: TableTarget) -> Bool {
        let index = model.index(target.range.location)
        guard let tile = tiles[index], tile.piece.block == target.block,
            model.top(index) < viewport.maxY, model.top(index + 1) > viewport.minY else { return false }
        guard let slide = tile.slide else { return true }
        let geometry = columns(for: target.block, grid: target.grid)
        guard geometry.origins.indices.contains(target.column) else { return false }
        let x = geometry.origins[target.column]
        let rect = slide.bounds
        return x + geometry.widths[target.column] > rect.minX && x < rect.maxX
    }

    private func target(for command: TableCommand) -> TableTarget? {
        guard doc != nil, !interacting, !rebuilding, model.hasTables, !model.source,
            !model.pieces.isEmpty, viewport.height > 2, viewport.width > 0 else { return nil }
        guard let cell, let origin = tableCell(at: cell.location), origin.range == cell else {
            return command == .select ? entryCell() : nil
        }
        if command == .select && !isVisible(origin) { return entryCell() }
        if command == .copyCell && cell.length == 0 { return nil }
        let delta = command.step
        return TableTarget(origin.block, origin.grid, row: origin.row + delta.row, column: origin.column + delta.column)
    }

    func canPerformTableCommand(_ command: TableCommand) -> Bool { target(for: command) != nil }

    func performTableCommand(_ command: TableCommand) {
        guard let target = target(for: command) else { return }
        switch command {
        case .copyCell:
            copyRange(target.range, as: .cell)
        case .copyRow:
            if let range = target.grid.rows.bounds(of: target.row) { copyRange(range, as: .row) }
        case .spreadsheet:
            copyRange(doc.blocks[target.block].range, as: .spreadsheet)
        case .markdown:
            copyTable(target.grid)
        default:
            selectTableCell(target)
        }
    }

    func selectAccessibleCell(_ range: NSRange) -> Bool {
        guard !interacting, !rebuilding, !model.pieces.isEmpty, let target = tableCell(at: range.location),
            target.range == range else { return false }
        selectTableCell(target)
        return cell == range
    }

    private func selectTableCell(_ target: TableTarget) {
        let revision = doc.revision
        let offset = target.range.location
        let index = model.index(offset)
        let top = model.top(index)
        let track = tiles[index]?.slide == nil ? 0 : HorizontalControl.trackHeight
        let bottom = model.top(index + 1) + max(0, track - (tiles[index]?.space ?? 0))
        // Keep neighbouring rows still. A long wrapped cell can be taller
        // than the viewport, in which case show its beginning.
        if tiles[index] == nil || top >= viewport.maxY || bottom <= viewport.minY {
            jump(to: offset, y: viewport.height * 0.25, flash: false)
        } else {
            navigated()
            if top < viewport.minY || bottom - top > viewport.height {
                move(top)
            } else if bottom > viewport.maxY {
                move(bottom - viewport.height)
            }
        }
        guard doc?.revision == revision, !model.source, let tile = tiles[index] else { return }
        if let slide = tile.slide, tile.piece.stackedColumn == nil {
            let geometry = columns(for: target.block, grid: target.grid)
            if geometry.origins.indices.contains(target.column) {
                slide.showCell(at: geometry.origins[target.column], width: geometry.widths[target.column])
            }
        }
        cell = target.range
        base = offset
        focus = NSMaxRange(target.range)
        changedSelection()
        // Entering an empty cell can release a pending document revision.
        if doc?.revision == revision {
            NSAccessibility.post(element: page.documentElement, notification: .selectedTextChanged)
        }
    }

    // One noninteractive outline follows the logical cell. Empty cells have
    // no glyphs, so text selection highlighting alone cannot show the focus.
    func clearCellOutline() {
        cellOutline?.removeFromSuperview()
        cellOutline = nil
    }

    func updateCellOutline() {
        guard let cell, let target = tableCell(at: cell.location), target.range == cell,
            !model.pieces.isEmpty, let tile = tiles[model.index(cell.location)],
            tile.piece.block == target.block, tile.piece.row == target.row else {
            clearCellOutline()
            return
        }
        let container: NSView
        let rect: NSRect
        if tile.piece.stackedColumn != nil {
            guard let run = tile.texts.first else { return }
            container = tile
            rect = run.frame.insetBy(dx: -6, dy: -2)
        } else {
            let geometry = columns(for: target.block, grid: target.grid)
            guard geometry.origins.indices.contains(target.column) else { return }
            container = tile.piece.first ? (tile.slide?.canvas ?? tile) : tile
            let inset: CGFloat = tile.piece.first ? 36 : 0
            rect = NSRect(x: geometry.origins[target.column], y: container === tile ? inset : 0,
                          width: geometry.widths[target.column], height: tile.cursor - inset)
        }
        let mark = cellOutline ?? CellOutline(frame: .zero)
        mark.frame = rect.insetBy(dx: 2, dy: 2)
        mark.layer?.borderColor = style.green.cgColor
        if mark.superview !== container {
            mark.removeFromSuperview()
            container.addSubview(mark, positioned: .above, relativeTo: nil)
        }
        cellOutline = mark
    }
}
