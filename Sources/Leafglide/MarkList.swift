import ReaderCore
import ReaderMarks
import SwiftUI

struct MarkList: View {
    @ObservedObject var owner: MarkController
    let desk: Desk
    @FocusState private var typing: Bool

    private var all: Bool { owner.across || desk.displayedURL == nil }
    private var filters: [String] { owner.query.split(whereSeparator: \.isWhitespace).map(String.init) }
    private func visible(_ row: LocatedMark, filters: [String]) -> Bool {
        let m = row.value
        return filters.allSatisfy { word in
            [m.title, m.point.quote, m.preview ?? "", m.original, m.note ?? ""].contains { $0.localizedStandardContains(word) }
        }
    }

    var body: some View {
        let words = filters
        let rows = all ? [] : words.isEmpty ? owner.local : owner.local.filter { visible($0, filters: words) }
        let results = entries(rows)
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 5) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField(all ? L("搜索所有标记", "Search all marks") : L("搜索本篇标记", "Search this file’s marks"), text: $owner.query)
                    .textFieldStyle(.plain).focused($typing)
                    .onSubmit { if let m = results.first(where: { $0.value != nil })?.value { owner.visit(m) } }
                if !owner.query.isEmpty {
                    Button { owner.query = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).accessibilityLabel(L("清除筛选", "Clear filter"))
                }
            }.padding(.horizontal, 8).frame(height: 29)
                .background(.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 7)).padding(.horizontal, 12)
            HStack(spacing: 6) {
                Menu {
                    Button(L("本篇", "This file")) { owner.across = false }.disabled(desk.displayedURL == nil)
                    Button(L("所有文件", "All files")) { owner.across = true }
                } label: { Text(all ? L("所有文件", "All files") : L("本篇", "This file")).lineLimit(1) }
                    .menuStyle(.borderlessButton).fixedSize()
                Spacer(minLength: 0)
                Button { owner.hidden.toggle() } label: {
                    Image(systemName: owner.hidden ? "eye.slash" : "eye").frame(width: 23, height: 23)
                }.buttonStyle(.plain)
                    .help(owner.hidden ? L("显示正文标记", "Show marks in text") : L("隐藏正文标记", "Hide marks in text"))
                    .accessibilityLabel(owner.hidden ? L("显示正文标记", "Show marks in text") : L("隐藏正文标记", "Hide marks in text"))
                Menu {
                    Button(L("导出本篇标记…", "Export marks for this file…")) { owner.export(all: false) }.disabled(owner.local.isEmpty)
                    Button(L("导出所有标记…", "Export all marks…")) { owner.export(all: true) }
                } label: { Image(systemName: "ellipsis.circle") }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .accessibilityLabel(L("导出", "Export"))
            }.padding(.horizontal, 15).foregroundStyle(.secondary).font(.callout)
            if let repair = owner.repair {
                VStack(alignment: .leading, spacing: 6) {
                    Text(repair.note == nil ? L("在目标段落选择文字", "Select text in the new paragraph") :
                            L("请选择新的原文", "Select the new passage")).font(.callout)
                    Text(repair.point.quote).lineLimit(2).foregroundStyle(.secondary)
                    HStack {
                        Button(L("取消", "Cancel")) { owner.repair = nil }
                        Button(L("确认关联", "Confirm link")) { owner.annotate() }.buttonStyle(.borderedProminent)
                    }
                }.padding(10).background(.quaternary, in: RoundedRectangle(cornerRadius: 8)).padding(.horizontal, 10)
            }
            ForEach(owner.drafts.values.filter { $0.mark.path == desk.displayedURL?.path }.sorted { $0.mark.updated < $1.mark.updated }) { draft in
                Button { owner.present([draft.mark], editing: true) } label: {
                    Label(L("继续编辑草稿", "Resume draft"), systemImage: "square.and.pencil")
                }.buttonStyle(.plain).padding(.horizontal, 17)
            }
            if results.isEmpty {
                VStack(spacing: 9) {
                    Spacer()
                    Image(systemName: "bookmark").font(.title2).foregroundStyle(.tertiary)
                    if (all && owner.searching) || (!all && owner.loading) {
                        Text(L("正在查找…", "Searching…"))
                    } else {
                        Text(owner.query.isEmpty ? L("按 ⌘D 添加书签，选中文字后按 ⇧⌘N 写批注。", "Press ⌘D to bookmark, or select text and press ⇧⌘N to add a note.") : L("没有匹配的标记", "No matching marks"))
                    }
                    Spacer()
                }.frame(maxWidth: .infinity).multilineTextAlignment(.center).foregroundStyle(.secondary).padding(16)
            } else {
                MarkTable(owner: owner, rows: results, selected: owner.selected, file: all, language: desk.library.language)
            }
        }
        .onAppear { owner.search() }
        .onExitCommand {
            if owner.repair != nil { owner.repair = nil }
            else if !owner.query.isEmpty { owner.query = "" }
            else { typing = false; if let stream = desk.stream { stream.viewer?.focusStream() } else { desk.reader.takeFocus() } }
        }
    }

    private func entries(_ rows: [LocatedMark]) -> [MarkEntry] {
        if all {
            var entries = owner.results.prefix(owner.searchLimit).map { MarkEntry.mark($0) }
            if owner.results.count > owner.searchLimit { entries.append(.more) }
            return entries
        }
        var linked = [MarkEntry](), recovering = [MarkEntry](), missing = [MarkEntry]()
        for row in rows {
            if row.resolution != .missing { linked.append(.mark(row.value)) }
            else if row.recovering { recovering.append(.mark(row.value)) }
            else { missing.append(.mark(row.value, missing: true)) }
        }
        if !recovering.isEmpty { linked.append(.header(L("正在查找…", "Searching…"))); linked += recovering }
        if !missing.isEmpty { linked.append(.header(L("待定位", "Unlinked"))); linked += missing }
        return linked
    }
}

private enum MarkEntry: Equatable {
    case mark(ReadingMark, missing: Bool = false), header(String), more
    var value: ReadingMark? { if case .mark(let mark, _) = self { return mark }; return nil }
}

private struct MarkRow: View {
    let entry: MarkEntry
    let file: Bool
    var body: some View {
        switch entry {
        case .header(let title): Text(title).font(.callout.bold()).foregroundStyle(.secondary)
        case .more: Text(L("显示更多", "Show more")).foregroundStyle(Library.shared.tint)
        case .mark(let m, let missing):
            HStack(alignment: .top, spacing: 7) {
                Image(systemName: missing ? "exclamationmark.circle" : m.note == nil ? "bookmark.fill" : "text.bubble")
                    .foregroundStyle(missing ? Color.secondary : Library.shared.tint)
                    .accessibilityLabel(m.note == nil ? L("书签", "Bookmark") : L("批注", "Note")).frame(width: 17)
                VStack(alignment: .leading, spacing: 4) {
                    if file {
                        Text(URL(fileURLWithPath: m.path).lastPathComponent)
                            .font(.caption).foregroundStyle(.secondary).truncationMode(.middle).lineLimit(1)
                    }
                    Text(m.note ?? m.title).foregroundStyle(.primary).fontWeight(.medium).lineLimit(2)
                    if m.note != nil || m.preview != nil || m.point.quote != m.title {
                        Text(m.preview ?? m.point.quote).font(.callout).lineLimit(1).foregroundStyle(.secondary)
                    }
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).accessibilityElement(children: .combine)
        }
    }
}

// Use the table's action, not a change of selection. Clicking an already
// selected mark should take the reader back after scrolling away.
private struct MarkTable: NSViewRepresentable {
    let owner: MarkController
    let rows: [MarkEntry]
    let selected: UUID?
    let file: Bool
    let language: ReaderLanguage

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        let table = Table()
        table.headerView = nil
        table.style = .plain
        table.intercellSpacing = .zero
        table.backgroundColor = .clear
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.addTableColumn(NSTableColumn(identifier: .init("mark")))
        table.delegate = table
        table.dataSource = table
        table.target = table
        table.action = #selector(Table.clickRow)
        scroll.documentView = table
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let table = scroll.documentView as? Table else { return }
        let reload = table.model?.file != file || table.model?.language != language || table.model?.rows != rows
        let changed = table.model?.selected != selected
        table.model = self
        if reload { table.reloadData() }
        if reload || changed {
            if let selected, let i = rows.firstIndex(where: { $0.value?.id == selected }) {
                table.selectRowIndexes(IndexSet(integer: i), byExtendingSelection: false)
                if changed { table.scrollRowToVisible(i) }
            } else { table.deselectAll(nil) }
        }
    }

    final class Table: NSTableView, NSTableViewDataSource, NSTableViewDelegate {
        var model: MarkTable?
        private let reuse = NSUserInterfaceItemIdentifier("markRow")
        func numberOfRows(in tableView: NSTableView) -> Int { model?.rows.count ?? 0 }
        func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { FileRow() }
        func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
            if case .header = model?.rows[row] { return false }
            return true
        }
        func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
            guard let model, let m = model.rows[row].value else { return 28 }
            let detail = m.note != nil || m.preview != nil || m.point.quote != m.title
            return (model.file ? 18 : 0) + (detail ? 64 : 44)
        }
        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            guard let model else { return nil }
            let entry = model.rows[row]
            let content = MarkRow(entry: entry, file: model.file)
            let cell = makeView(withIdentifier: reuse, owner: self) as? Cell ?? Cell(rootView: content)
            cell.identifier = reuse
            cell.sizingOptions = []
            cell.rootView = content
            cell.toolTip = entry.value.map { model.file ? $0.path : String(($0.note ?? $0.point.quote).prefix(240)) }
            return cell
        }
        private final class Cell: NSHostingView<MarkRow> {
            override func hitTest(_ point: NSPoint) -> NSView? { nil }
        }
        @objc func clickRow() { activate(clickedRow) }
        private func activate(_ row: Int) {
            guard let model, model.rows.indices.contains(row) else { return }
            switch model.rows[row] {
            case .mark(let m, _): model.owner.visit(m)
            case .more: model.owner.searchLimit += 100; model.owner.search(more: true)
            case .header: break
            }
        }
        override func keyDown(with event: NSEvent) {
            if event.keyCode == 36 || event.keyCode == 76 { activate(selectedRow) }
            else { super.keyDown(with: event) }
        }
        override func accessibilityPerformPress() -> Bool {
            guard selectedRow >= 0 else { return false }
            activate(selectedRow)
            return true
        }
        override func menu(for event: NSEvent) -> NSMenu? {
            let i = row(at: convert(event.locationInWindow, from: nil))
            guard let model, model.rows.indices.contains(i), let m = model.rows[i].value else { return nil }
            let menu = NSMenu()
            func add(_ title: String, _ run: @escaping () -> Void) {
                let item = menu.addItem(withTitle: title, action: #selector(performItem(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = run
            }
            let owner = model.owner
            if m.note != nil {
                add(L("查看批注", "View note")) { owner.present([m]) }
                add(L("编辑", "Edit")) { owner.present([m], editing: true) }
            }
            add(L("复制", "Copy")) {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(m.note ?? m.point.quote, forType: .string)
            }
            add(L("删除", "Delete")) { owner.replace(m, with: nil) }
            return menu
        }
        @objc private func performItem(_ item: NSMenuItem) { (item.representedObject as? () -> Void)?() }
    }
}

extension MarkController {
    func export(all: Bool) {
        guard let desk, let window = desk.window else { return }
        let path = all ? nil : desk.displayedURL
        let panel = NSSavePanel()
        panel.nameFieldStringValue = (path?.deletingPathExtension().lastPathComponent ?? "Leafglide") + " - " + L("标记", "Marks") + ".md"
        let store = desk.library.markStore
        let visible = local.map(\.value)
        panel.beginSheetModal(for: window) { [weak desk] response in
            guard response == .OK, let to = panel.url else { return }
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    let marks = all ? try store.list().sorted { ($0.path, $0.point.page ?? 0, $0.point.offset) < ($1.path, $1.point.page ?? 0, $1.point.offset) } : visible
                    let paths = Set(marks.map(\.path))
                    guard !marks.isEmpty, !paths.contains(where: { Paths.same(to, URL(fileURLWithPath: $0)) }) else {
                        throw CocoaError(.fileWriteNoPermission)
                    }
                    try ReadingMark.markdown(marks).write(to: to, atomically: true, encoding: .utf8)
                    DispatchQueue.main.async { desk?.notify(L("标记已导出", "Marks exported"), tone: .success) }
                } catch {
                    DispatchQueue.main.async { if let w = desk?.window { NSAlert(error: error).beginSheetModal(for: w) } }
                }
            }
        }
    }
}
