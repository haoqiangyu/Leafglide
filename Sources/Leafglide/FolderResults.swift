import ReaderCore
import SwiftUI

struct FolderResults: View {
    @ObservedObject var d: Desk
    @ObservedObject var matches: FolderMatches

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                let root = d.folder.ref?.url
                Image(systemName: root == nil ? "doc.on.doc" : "folder").accessibilityHidden(true)
                Text(verbatim: (root.map { $0.lastPathComponent + " + " } ?? "") + L("已打开的文档", "Open documents"))
                    .lineLimit(1).truncationMode(.middle).help(d.folder.ref?.url.path ?? "")
                Spacer(minLength: 8)
                if matches.count > 0 {
                    Text(L("\(matches.count) 个结果", "\(matches.count) results")).monospacedDigit().fixedSize()
                }
                if matches.loading {
                    Tool("stop.circle", L("停止扫描", "Stop scanning"), shortcut: .globalScan) { matches.stop() }
                        .keyboardShortcut(ToolbarKey.globalScan.keyboardShortcut)
                } else if !matches.query.isEmpty {
                    Tool("arrow.clockwise", L("重新搜索", "Search again"), shortcut: .globalScan) {
                        d.jump?.refreshGlobalSearch()
                    }.keyboardShortcut(ToolbarKey.globalScan.keyboardShortcut)
                }
            }
            .font(.caption).foregroundStyle(.secondary)
            .padding(.leading, 17).padding(.trailing, 10).frame(height: 28).padding(.bottom, 6)
            if !matches.query.isEmpty {
                Divider()
                if matches.stopped { note(L("已停止扫描", "Scan stopped")) }
                if matches.truncated { note(L("仅显示前一万项", "First 10,000 items shown")) }
                if matches.skipped > 0 { note(L("部分文件或目录无法读取", "Some files or folders could not be read")) }
                if matches.count == 0 && !matches.stopped {
                    Text(matches.loading ? L("正在查找…", "Searching…") : L("没有匹配的结果", "No matches"))
                        .foregroundStyle(.secondary).frame(height: 70)
                }
            }
            let height = CGFloat(min(10, matches.rows.count)) * 32
            FolderResultList(desk: d, generation: matches.generation, version: matches.version, cursor: matches.cursor,
                             language: d.library.language, dark: d.library.dark)
                .frame(idealHeight: height, maxHeight: height)
                .padding(.vertical, height == 0 ? 0 : 6)
                .presented(height > 0)
        }
    }
    private func note(_ text: String) -> some View {
        Text(text).font(.caption).foregroundStyle(.secondary).padding(.horizontal, 12).padding(.vertical, 4)
    }
}

private final class MatchCell: NSTableCellView {
    let label = NSTextField(labelWithString: "")
    let count = NSTextField(labelWithString: "")
    let arrow = NSImageView()
    var rtl = false
    var press: (() -> Bool)?
    override func accessibilityPerformPress() -> Bool { press?() ?? false }
    override init(frame: NSRect) {
        super.init(frame: frame)
        label.maximumNumberOfLines = 1
        count.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        count.textColor = .secondaryLabelColor
        count.alignment = .center
        arrow.contentTintColor = .secondaryLabelColor
        for view in [label, count, arrow] { addSubview(view) }
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
    }
    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        let width = count.stringValue.isEmpty ? 0 : ceil(count.intrinsicContentSize.width) + 5
        let inset = width > 0 ? width + 21 : 14
        let y = floor(bounds.midY)
        arrow.frame = NSRect(x: rtl ? bounds.width - 25 : 13, y: y - 6, width: 12, height: 12)
        let leading: CGFloat = arrow.image == nil ? 44 : 30
        label.frame = NSRect(x: rtl ? inset : leading, y: y - 9, width: max(0, bounds.width - leading - inset), height: 18)
        count.frame = NSRect(x: rtl ? 14 : bounds.width - 14 - width, y: y - 7, width: width, height: 15)
    }
}

final class MatchTable: NSTableView, NSTableViewDataSource, NSTableViewDelegate {
    weak var desk: Desk?
    var generation: UUID?
    var version: UInt = 0
    var cursor: Int?
    var language = ReaderLanguage.english
    var dark = false
    private var tracking: (version: UInt, disclosure: Bool)?
    private let reuse = NSUserInterfaceItemIdentifier("Leafglide.FolderMatch")

    func numberOfRows(in tableView: NSTableView) -> Int { desk?.folder.matches.rows.count ?? 0 }
    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { FileRow() }
    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row index: Int) -> NSView? {
        guard let desk else { return nil }
        let results = desk.folder.matches
        guard version == results.version, results.rows.indices.contains(index) else { return nil }
        let row = results.rows[index]
        let group = results.groups[row.group]
        let cell = makeView(withIdentifier: reuse, owner: self) as? MatchCell ?? MatchCell(frame: .zero)
        cell.identifier = reuse
        cell.rtl = language.rightToLeft
        let accent = desk.library.style.greenAccent
        let text = NSMutableAttributedString()
        let style = NSMutableParagraphStyle()
        style.alignment = language.rightToLeft ? .right : .left
        style.lineBreakMode = row.hit == nil ? .byTruncatingMiddle : .byTruncatingTail
        func append(_ string: String, _ color: NSColor, bold: Bool = false, size: CGFloat = 12) {
            text.append(NSAttributedString(string: string, attributes: [
                .font: NSFont.systemFont(ofSize: size, weight: bold ? .semibold : .regular),
                .foregroundColor: color, .paragraphStyle: style,
            ]))
        }
        cell.press = { [weak self, weak desk, generation, version] in
            guard let self, let desk, let generation, self.version == version,
                version == desk.folder.matches.version, desk.globalSearchVisible else { return false }
            desk.openFolderMatch(index, generation: generation)
            return true
        }
        if let hit = row.hit {
            cell.arrow.image = nil
            cell.count.stringValue = ""
            let excerpt = group.hits[hit].excerpt
            append(excerpt.before, .secondaryLabelColor)
            append(excerpt.match, accent, bold: true)
            append(excerpt.after, .labelColor)
            cell.toolTip = excerpt.section + "\n" + excerpt.before + excerpt.match + excerpt.after
        } else {
            let arrow = results.collapsed.contains(row.group)
                ? (language.rightToLeft ? "chevron.left" : "chevron.right") : "chevron.down"
            let icon = group.hits.isEmpty ? (group.folder ? "folder" : "doc.text") : arrow
            cell.arrow.image = NSImage(systemSymbolName: icon, accessibilityDescription: nil)
            cell.count.stringValue = group.hits.isEmpty ? "" : String(group.hits.count)
            let name = group.url.lastPathComponent
            let parent = desk.folder.ref.flatMap { root -> String? in
                guard group.url.pathComponents.starts(with: root.url.pathComponents) else { return nil }
                return group.url.pathComponents.dropFirst(root.url.pathComponents.count).dropLast().joined(separator: "/")
            } ?? results.parents[group.url] ?? group.url.readerFolder()
            if group.nameMatch, let range = name.range(of: results.query,
                options: results.exact ? [] : .caseInsensitive, locale: .current) {
                append(String(name[..<range.lowerBound]), .labelColor, bold: true, size: 13)
                append(String(name[range]), accent, bold: true, size: 13)
                append(String(name[range.upperBound...]), .labelColor, bold: true, size: 13)
            } else {
                append(name, .labelColor, bold: true, size: 13)
            }
            if !parent.isEmpty { append("   " + parent, .secondaryLabelColor) }
            cell.toolTip = group.url.path
        }
        cell.label.attributedStringValue = text
        cell.needsLayout = true
        cell.setAccessibilityLabel(text.string + " " + cell.count.stringValue)
        return cell
    }

    override func mouseDown(with event: NSEvent) {
        let x = convert(event.locationInWindow, from: nil).x
        tracking = (version, language.rightToLeft ? x > bounds.width - 28 : x < 28)
        defer { tracking = nil }
        super.mouseDown(with: event)
    }
    @objc func choose() {
        guard let desk, let generation, (tracking?.version ?? version) == desk.folder.matches.version else { return }
        desk.openFolderMatch(clickedRow, generation: generation, disclosure: tracking?.disclosure == true)
    }
    override func keyDown(with event: NSEvent) {
        guard let desk, desk.globalSearchVisible, let generation, version == desk.folder.matches.version else { return }
        let matches = desk.folder.matches
        switch event.keyCode {
        case 36, 76: desk.openFolderMatch(matches.cursor ?? selectedRow, generation: generation)
        case 53: desk.jump?.dismiss()
        case 115: matches.navigate(.first)
        case 119: matches.navigate(.last)
        case 116, 121:
            let page = max(1, Int(visibleRect.height / rowHeight) - 1)
            matches.navigate(.shift(event.keyCode == 116 ? -page : page))
        case 125, 126: matches.navigate(.shift(event.keyCode == 125 ? 1 : -1))
        default: super.keyDown(with: event)
        }
    }
}

private struct FolderResultList: NSViewRepresentable {
    let desk: Desk
    let generation: UUID
    let version: UInt
    let cursor: Int?
    let language: ReaderLanguage
    let dark: Bool
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        let table = MatchTable()
        table.headerView = nil
        table.style = .plain
        table.rowHeight = 32
        table.backgroundColor = .clear
        table.intercellSpacing = .zero
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("result"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.delegate = table
        table.dataSource = table
        table.target = table
        table.action = #selector(MatchTable.choose)
        scroll.documentView = table
        return scroll
    }
    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let table = scroll.documentView as? MatchTable else { return }
        scroll.isHidden = desk.folder.matches.rows.isEmpty
        let reset = table.generation != generation
        let reveal = reset || cursor != table.cursor
        let reload = reset || table.version != version || table.language != language || table.dark != dark
        guard reload || reveal else { return }
        table.desk = desk
        table.cursor = cursor
        if reload {
            table.generation = generation
            table.version = version
            table.language = language
            table.dark = dark
            table.setAccessibilityLabel(L("查找结果", "Find results"))
            table.reloadData()
            if reset { table.scroll(.zero) }
        }
        if let cursor, desk.folder.matches.rows.indices.contains(cursor) {
            table.selectRowIndexes(IndexSet(integer: cursor), byExtendingSelection: false)
            if reveal { table.scrollRowToVisible(cursor) }
        } else {
            table.deselectAll(nil)
        }
    }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSScrollView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }
}
