import ReaderCore
import SwiftUI

struct JumpOverlay: View {
    @ObservedObject var session: JumpSession
    private var title: String {
        switch session.scope {
        case .history: return L("当前标签的跳转历史", "Navigation history for this tab")
        case .recent: return L("搜索最近文件", "Search recent files")
        case .tabs: return L("搜索已打开的标签页", "Search open tabs")
        case .headings: return L("跳转到标题或行", "Go to heading or line")
        }
    }
    var body: some View {
        let n = session.count
        ZStack(alignment: .top) {
            Color.black.opacity(0.12).contentShape(Rectangle()).onTapGesture { [weak session] in session?.dismiss() }
                .accessibilityHidden(true)
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").font(.system(size: 16, weight: .medium))
                        .foregroundStyle(.secondary).accessibilityHidden(true)
                    JumpInput(session: session).frame(height: 26)
                    if n > 0 {
                        Text("\(n)").monospacedDigit().font(.system(size: 12)).foregroundStyle(.secondary)
                            .accessibilityLabel(L("\(n) 个结果", "\(n) results"))
                    }
                    Tool("xmark", L("关闭跳转", "Close navigation")) { [weak session] in session?.dismiss() }
                }.padding(.leading, 17).padding(.trailing, 10).frame(height: 50)
                if session.showsDirections {
                    HStack(spacing: 6) {
                        ForEach(JumpSession.HistoryFilter.allCases, id: \.self) { direction in
                            let selected = session.historyFilter == direction
                            Button {
                                session.filterHistory(direction)
                            } label: {
                                Text(direction == .all ? L("全部", "All")
                                    : direction == .back ? L("后退", "Back") : L("前进", "Forward"))
                                    .font(.system(size: 12, weight: selected ? .semibold : .regular))
                                    .padding(.horizontal, 3)
                                    .foregroundStyle(selected ? Library.shared.tint : Color.primary.opacity(0.7))
                            }
                            .buttonStyle(QuietAction())
                            .background(selected ? Library.shared.tint.opacity(0.12) : .clear,
                                        in: RoundedRectangle(cornerRadius: 6))
                            .accessibilityAddTraits(selected ? .isSelected : [])
                        }
                        Spacer()
                    }.padding(.horizontal, 10).padding(.bottom, 8)
                }
                Divider()
                JumpResults(session: session, version: session.listVersion)
                    .frame(height: CGFloat(min(session.pageSize, n)) * 42).padding(n == 0 ? 0 : 7)
                    .presented(n > 0)
                if n == 0 && session !== JumpSession.inactive {
                    Text(session.status).foregroundStyle(.secondary).frame(height: 70)
                }
            }
            .frame(width: 510)
            .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
            .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.13)) }
            .shadow(color: Color.black.opacity(0.22), radius: 18, y: 7)
            .padding(.top, 58)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(title)
            .accessibilityAddTraits(.isModal)
        }
    }
}

final class JumpField: NSTextField, NSTextFieldDelegate {
    weak var session: JumpSession?
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil else { return }
        DispatchQueue.main.async { [weak self] in self?.session?.focus() }
    }
    func controlTextDidChange(_ obj: Notification) {
        guard (currentEditor() as? NSTextView)?.hasMarkedText() != true else { return }
        session?.update(stringValue)
    }
    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        guard let session, !textView.hasMarkedText() else { return false }
        switch command {
        case #selector(NSResponder.moveUp(_:)): session.navigate(.shift(-1))
        case #selector(NSResponder.moveDown(_:)): session.navigate(.shift(1))
        case #selector(NSResponder.moveToBeginningOfDocument(_:)),
            #selector(NSResponder.scrollToBeginningOfDocument(_:)):
            session.navigate(.first)
        case #selector(NSResponder.moveToEndOfDocument(_:)), #selector(NSResponder.scrollToEndOfDocument(_:)):
            session.navigate(.last)
        case #selector(NSResponder.pageUp(_:)), #selector(NSResponder.scrollPageUp(_:)):
            session.navigate(.shift(-session.pageSize))
        case #selector(NSResponder.pageDown(_:)), #selector(NSResponder.scrollPageDown(_:)):
            session.navigate(.shift(session.pageSize))
        case #selector(NSResponder.insertNewline(_:)): session.choose()
        case #selector(NSResponder.cancelOperation(_:)): session.dismiss()
        default: return false
        }
        return true
    }
}

private struct JumpInput: NSViewRepresentable {
    let session: JumpSession
    func makeNSView(context: Context) -> JumpField {
        let f = JumpField(string: "")
        f.delegate = f
        f.font = .systemFont(ofSize: 16)
        f.isBordered = false
        f.drawsBackground = false
        f.usesSingleLineMode = true
        f.focusRingType = .none
        f.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return f
    }
    func updateNSView(_ f: JumpField, context: Context) {
        let active = session !== JumpSession.inactive
        guard f.session !== session else { return }
        f.session?.field = nil
        f.session = nil
        if f.currentEditor() != nil { f.abortEditing() }
        f.stringValue = ""
        f.isHidden = !active
        guard active else { return }
        f.session = session
        session.field = f
        switch session.scope {
        case .history:
            f.placeholderString = L("在跳转历史中搜索文件、章节或片段", "Search history by file, heading or text")
            f.setAccessibilityLabel(f.placeholderString)
        case .recent:
            f.placeholderString = L("按文件名或路径搜索最近文件", "Search recent files by name or path")
            f.setAccessibilityLabel(f.placeholderString)
        case .tabs:
            f.placeholderString = L("按文件名或路径搜索已打开的标签页", "Search open tabs by name or path")
            f.setAccessibilityLabel(f.placeholderString)
        case .headings:
            f.placeholderString = L("搜索标题，或输入 :行号 查看源码", "Find a heading or enter :line for source")
            f.setAccessibilityLabel(L("搜索标题或输入源码行号", "Search headings or enter a source line"))
        }
        if f.window != nil { DispatchQueue.main.async { [weak session] in session?.focus() } }
    }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: JumpField, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? 360, height: 22)
    }
}

private final class JumpRow: NSTableRowView {
    override func drawSelection(in dirtyRect: NSRect) {
        Library.shared.style.greenAccent.withAlphaComponent(0.15).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill()
    }
    override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }
}

// Reattaching four NSTextFields per recycled row registers persistent
// AppKit observers. The row is one accessible button, with passive labels.
private final class JumpCell: NSTableCellView {
    weak var session: JumpSession?
    var version = -1
    private var badge, title, detail, line: NSAttributedString?
    private var icon: NSImage?
    private(set) var recentURL: URL?

    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
    }
    required init?(coder: NSCoder) { nil }
    override func accessibilityPerformPress() -> Bool {
        guard let session, version == session.listVersion, let table = session.table, table.valid(session)
        else { return false }
        let index = table.row(for: self)
        guard index >= 0, index < session.count, recentURL == session.recentResult(index)?.url else { return false }
        session.move(index)
        session.choose()
        return true
    }
    override func draw(_ dirtyRect: NSRect) {
        let width = max(0, bounds.width - (line == nil ? 60 : 146))
        if let icon, icon.size.width > 0, icon.size.height > 0 {
            let scale = min(18 / icon.size.width, 16 / icon.size.height)
            let w = ceil(icon.size.width * scale), h = ceil(icon.size.height * scale)
            icon.draw(in: NSRect(x: 23 - floor(w / 2), y: 21 - floor(h / 2), width: w, height: h))
        }
        badge?.draw(in: NSRect(x: 6, y: 13, width: 34, height: 16))
        line?.draw(in: NSRect(x: bounds.width - 100, y: 13, width: 84, height: 16))
        title?.draw(in: NSRect(x: 44, y: detail == nil ? 12 : 19, width: width, height: 18))
        detail?.draw(in: NSRect(x: 44, y: 5, width: width, height: 14))
    }
    func reset() {
        session = nil
        version = -1
        recentURL = nil
        toolTip = nil
        setAccessibilityLabel(nil)
        badge = nil
        icon = nil
        title = nil
        detail = nil
        line = nil
        needsDisplay = true
    }
    var cleared: Bool {
        session == nil && recentURL == nil && toolTip == nil && (accessibilityLabel() ?? "").isEmpty
            && title == nil && detail == nil && line == nil && icon == nil && badge == nil
    }
    private func display(_ name: String, _ context: String, _ status: String, kind: String = "",
                         symbol: String? = nil, path: String? = nil, fullFolder: String? = nil,
                         prefix: String = "", highlight: NSRange? = nil) {
        func text(_ value: String, _ font: NSFont, _ color: NSColor, _ align: NSTextAlignment,
                  _ mode: NSLineBreakMode = .byTruncatingTail) -> NSAttributedString? {
            guard !value.isEmpty else { return nil }
            let style = NSMutableParagraphStyle()
            style.lineBreakMode = mode
            style.alignment = align
            return NSAttributedString(string: value, attributes: [
                .font: font, .foregroundColor: color, .paragraphStyle: style])
        }
        let accent = Library.shared.style.greenAccent
        icon = symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(paletteColors: [accent])) }
        badge = text(kind, .monospacedSystemFont(ofSize: 12, weight: .medium), accent, .center)
        title = text(name, .systemFont(ofSize: 13, weight: .medium), .labelColor, .natural,
                     path == nil ? .byTruncatingTail : .byTruncatingMiddle)
        if let highlight, let label = title {
            let marked = NSMutableAttributedString(attributedString: label)
            marked.addAttributes([.foregroundColor: accent, .font: NSFont.systemFont(ofSize: 13, weight: .bold)],
                                 range: highlight)
            title = marked
        }
        let clipping: NSLineBreakMode = kind.hasPrefix("H") ? .byTruncatingMiddle : .byTruncatingTail
        detail = text(context, .systemFont(ofSize: 11), .secondaryLabelColor, .natural,
                      context == fullFolder ? .byTruncatingHead : clipping)
        line = text(status, .monospacedDigitSystemFont(ofSize: 11, weight: .regular), .secondaryLabelColor, .right)
        toolTip = path
        setAccessibilityLabel([prefix, kind, name, fullFolder ?? context, status]
            .filter { !$0.isEmpty }.joined(separator: ", "))
        needsDisplay = true
    }
    func showRecent(_ url: URL, parent: String?, place: Place, current: Bool) {
        recentURL = url
        let symbol = current ? "checkmark" : (place.source ? "chevron.left.forwardslash.chevron.right" : "doc.text")
        let folder = url.deletingLastPathComponent().path
        let mode = place.source ? L("源码", "Source") : L("正文", "Reader")
        let status: String
        if current {
            status = L("当前文档", "Current")
        } else if let percent = place.percent, percent > 0 {
            status = mode + " · \(percent)%"
        } else {
            status = place.source ? mode : ""
        }
        display(url.lastPathComponent, parent ?? folder, status, symbol: symbol, path: url.path, fullFolder: folder)
    }
    func showHistory(_ destination: HistoryDestination, query: String) {
        let key = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let highlight = key.isEmpty || key.utf8.count > 4096 ? nil :
            destination.title.range(of: key, options: [.caseInsensitive, .widthInsensitive])
                .map { NSRange($0, in: destination.title) }
        display(destination.title, destination.detail, destination.direction,
                symbol: destination.back ? "arrow.backward" : "arrow.forward",
                path: destination.path, highlight: highlight)
        if !key.isEmpty, key.utf8.count <= 4096, let detail,
            let match = destination.detail.range(of: key, options: [.caseInsensitive, .widthInsensitive]) {
            let highlighted = NSMutableAttributedString(attributedString: detail)
            highlighted.addAttributes([.foregroundColor: Library.shared.style.greenAccent,
                                       .font: NSFont.systemFont(ofSize: 11, weight: .semibold)],
                                      range: NSRange(match, in: destination.detail))
            self.detail = highlighted
        }
    }
    func showTab(_ tab: TabLabel, position: Int, current: Bool) {
        let folder = tab.url?.deletingLastPathComponent().path ?? ""
        display(tab.name, tab.parent ?? folder, L("标签 \(position)", "Tab \(position)"),
                symbol: current ? "checkmark" : nil, path: tab.url?.path, fullFolder: folder,
                prefix: current ? L("当前标签", "Current tab") : "")
    }
    func showHeading(_ heading: Heading, path: String, line: Int, preview: HeadingPreview?) {
        let kind = "H\(heading.level)"
        guard let preview else { return show(kind, heading.outlineLabel, path, line) }
        let label = preview.jumpLabel()
        display(label.text, path, L("第 \(line) 行", "Line \(line)"), kind: kind, highlight: label.highlight)
    }
    func show(_ kind: String, _ label: String, _ parent: String, _ number: Int) {
        display(label, parent, L("第 \(number) 行", "Line \(number)"), kind: kind)
    }
}

final class JumpTable: NSTableView, NSTableViewDataSource, NSTableViewDelegate {
    weak var session: JumpSession?
    var version = -1
    private var tracking: (session: ObjectIdentifier, version: Int)?
    func valid(_ session: JumpSession) -> Bool {
        self.session === session && session.table === self && session.current != nil && !session.searching
            && version == session.listVersion
    }
    // AppKit also caches offscreen cells. Scrub every live one when the
    // overlay closes or changes scope, without retaining recycled cells.
    private let cells = NSHashTable<JumpCell>.weakObjects()
    func reset() {
        session?.table = nil
        session = nil
        version = -1
        deselectAll(nil)
        reloadData()
        for cell in cells.allObjects { cell.reset() }
    }
    var cleared: Bool {
        session == nil && numberOfRows == 0 && cells.allObjects.allSatisfy { $0.cleared }
    }
    private let reuseID = NSUserInterfaceItemIdentifier("heading")
    func numberOfRows(in tableView: NSTableView) -> Int { session?.count ?? 0 }
    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { JumpRow() }
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let session, version == session.listVersion, let desk = session.current else { return nil }
        let cell = makeView(withIdentifier: reuseID, owner: self) as? JumpCell ?? JumpCell(frame: .zero)
        if cell.identifier == nil {
            cell.identifier = reuseID
            cells.add(cell)
        }
        cell.session = session
        cell.version = version
        if let entry = session.historyResult(row) {
            cell.showHistory(entry, query: session.query)
            return cell
        }
        if let entry = session.recentResult(row),
            let ref = desk.library.recent.first(where: { $0.url == entry.url }) {
            cell.showRecent(entry.url, parent: entry.parent, place: desk.library.place(for: ref),
                            current: desk.active.url == entry.url)
            return cell
        }
        if let entry = session.tabResult(row) {
            cell.showTab(entry.label, position: entry.position, current: entry.label.id == desk.active.id)
            return cell
        }
        guard let doc = desk.doc else { return nil }
        if case .line(let i) = session.result {
            cell.show("#", L("跳转到源码", "Go to source"), doc.source.previewLine(i), i + 1)
        } else if let i = session.headingIndex(row) {
            let h = doc.headings[i]
            let number = doc.source.lineBytes.floorIndex(doc.blocks[h.block].source.lowerBound) + 1
            var parents = [String]()
            var index = i
            while let parent = doc.headingParentIndex(index) {
                parents.append(doc.headings[parent].outlineLabel)
                index = parent
            }
            let path = parents.reversed().joined(separator: "  ›  ")
            cell.showHeading(h, path: path, line: number, preview: session.highlights.preview(row: row, heading: h))
        } else {
            return nil
        }
        return cell
    }
    func tableViewSelectionDidChange(_ notification: Notification) {
        if let session, valid(session), selectedRow >= 0, selectedRow < session.count,
            tracking == nil || (tracking?.session == ObjectIdentifier(session) && tracking?.version == version)
        { session.selection = selectedRow }
    }
    func reveal(_ row: Int) {
        guard let session, valid(session), row >= 0, row < numberOfRows else { return }
        selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        scrollRowToVisible(row)
    }
    override func mouseDown(with event: NSEvent) {
        guard let session, valid(session) else { return }
        tracking = (ObjectIdentifier(session), version)
        defer { tracking = nil }
        super.mouseDown(with: event)
    }
    @objc func chooseRow() {
        guard let session, valid(session), clickedRow >= 0, clickedRow < session.count,
            tracking == nil || (tracking?.session == ObjectIdentifier(session) && tracking?.version == version)
        else { return }
        if session.scope == .recent {
            guard let cell = view(atColumn: 0, row: clickedRow, makeIfNecessary: false) as? JumpCell,
                cell.recentURL == session.recentResult(clickedRow)?.url else { return }
        }
        session.move(clickedRow)
        session.choose()
    }
    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 36, 76: session?.choose()
        case 125: session?.navigate(.shift(1))
        case 126: session?.navigate(.shift(-1))
        case 115: session?.navigate(.first)
        case 119: session?.navigate(.last)
        case 116: if let session { session.navigate(.shift(-session.pageSize)) }
        case 121: if let session { session.navigate(.shift(session.pageSize)) }
        case 53: session?.dismiss()
        default: super.keyDown(with: event)
        }
    }
}

private struct JumpResults: NSViewRepresentable {
    let session: JumpSession
    let version: Int
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        let table = JumpTable()
        table.headerView = nil
        table.style = .plain
        table.backgroundColor = .clear
        table.rowHeight = 42
        table.intercellSpacing = .zero
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("heading"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.dataSource = table
        table.delegate = table
        table.target = table
        table.action = #selector(JumpTable.chooseRow)
        scroll.documentView = table
        return scroll
    }
    func updateNSView(_ view: NSScrollView, context: Context) {
        guard let table = view.documentView as? JumpTable else { return }
        view.isHidden = session.count == 0
        if view.isHidden || table.session !== session {
            table.reset()
            guard !view.isHidden else { return }
            table.setAccessibilityLabel(L("跳转结果", "Navigation results"))
            table.session = session
            session.table = table
        }
        table.version = version
        let row = session.selection
        table.reloadData()
        table.reveal(row)
        DispatchQueue.main.async { [weak table, weak session, version] in
            if let table, let session, version == session.listVersion, table.valid(session) {
                table.sizeLastColumnToFit()
                table.reveal(session.selection)
            }
        }
    }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSScrollView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }
}
