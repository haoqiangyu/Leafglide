import AppKit

/// Only the bundled text is shown. Never interpret license content as
/// Markdown, open embedded URLs, or add the catalog to the reading session.
struct NoticeCatalog: Decodable {
    struct Entry: Decodable {
        let name: String
        let version: String
        let group: String
        let files: [String: String]

        func matches(_ terms: [String]) -> Bool {
            let key = name + " " + version
            return terms.allSatisfy { key.localizedCaseInsensitiveContains($0) }
        }
    }

    let entries: [Entry]
    let texts: [String: String]

    func body(_ entry: Entry) -> String? {
        var parts = [String]()
        for name in entry.files.keys.sorted() {
            guard let key = entry.files[name], let text = texts[key] else { return nil }
            parts.append(entry.files.count == 1 ? text : name + "\n\n" + text)
        }
        return parts.isEmpty ? nil : parts.joined(separator: "\n\n")
    }
}

private final class NoticeCell: NSTableCellView {
    let title = NSTextField(labelWithString: "")
    let detail = NSTextField(labelWithString: "")

    override init(frame: NSRect) {
        super.init(frame: frame)
        title.font = .systemFont(ofSize: 13, weight: .medium)
        title.lineBreakMode = .byTruncatingMiddle
        detail.font = .systemFont(ofSize: 11)
        detail.textColor = .secondaryLabelColor
        for label in [title, detail] {
            label.usesSingleLineMode = true
            label.maximumNumberOfLines = 1
            addSubview(label)
        }
        textField = title
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        let w = max(1, bounds.width - 9)
        title.frame = NSRect(x: 5, y: bounds.midY - (isFlipped ? 16 : 1), width: w, height: 17)
        detail.frame = NSRect(x: 5, y: bounds.midY + (isFlipped ? 2 : -16), width: w, height: 14)
    }
}

public final class ThirdPartyView: NSView, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    private let catalog: NoticeCatalog?
    private let chinese: Bool
    private let divider = NSBox()
    private let rows = NSScrollView()
    private let column = NSTableColumn(identifier: .init("library"))
    private let total = NSTextField(labelWithString: "")
    private let heading = NSTextField(wrappingLabelWithString: "")
    private let version = NSTextField(labelWithString: "")
    private let page = NSTextView.scrollableTextView()
    private var entries = [NoticeCatalog.Entry]()
    let list = NSTableView()
    public let filter = NSSearchField()
    var text: NSTextView { page.documentView as! NSTextView }
    public override var isFlipped: Bool { true }

    public convenience init(chinese: Bool) {
        self.init(chinese: chinese, url: Bundle.main.url(
            forResource: "ThirdParty", withExtension: "json", subdirectory: "Notices"))
    }

    init(chinese: Bool, url: URL?) {
        self.chinese = chinese
        catalog = url.flatMap { try? Data(contentsOf: $0) }
            .flatMap { try? JSONDecoder().decode(NoticeCatalog.self, from: $0) }
        super.init(frame: NSRect(x: 0, y: 0, width: 824, height: 536))
        filter.placeholderString = chinese ? "搜索组件或版本" : "Search names or versions"
        filter.setAccessibilityLabel(filter.placeholderString)
        filter.isEnabled = catalog != nil
        filter.delegate = self
        total.font = .systemFont(ofSize: 12, weight: .medium)
        total.textColor = .secondaryLabelColor
        divider.boxType = .separator
        list.headerView = nil
        list.style = .inset
        list.rowSizeStyle = .custom
        list.rowHeight = 42
        list.allowsColumnReordering = false
        list.addTableColumn(column)
        list.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        list.delegate = self
        list.dataSource = self
        list.backgroundColor = .clear
        list.setAccessibilityLabel(chinese ? "组件" : "Components")
        rows.documentView = list
        rows.hasVerticalScroller = true
        rows.autohidesScrollers = true
        rows.drawsBackground = false
        heading.font = .systemFont(ofSize: 22, weight: .semibold)
        heading.isSelectable = true
        version.font = .systemFont(ofSize: 13)
        version.textColor = .secondaryLabelColor
        version.isSelectable = true
        text.isEditable = false
        text.isSelectable = true
        text.enabledTextCheckingTypes = 0
        text.drawsBackground = false
        text.textContainer?.lineFragmentPadding = 0
        text.textContainerInset = NSSize(width: 16, height: 4)
        text.isHorizontallyResizable = false
        text.textContainer?.widthTracksTextView = true
        page.hasHorizontalScroller = false
        text.setAccessibilityLabel(chinese ? "声明原文" : "Original notices")
        page.drawsBackground = false
        page.autohidesScrollers = true
        for view in [filter, total, rows, divider, heading, version, page] as [NSView] { addSubview(view) }
        update()
    }

    required init?(coder: NSCoder) { fatalError() }

    private var sidebarWidth: CGFloat { min(296, max(228, floor(bounds.width * 0.32))) }

    public override func draw(_ dirtyRect: NSRect) {
        NSColor.textBackgroundColor.setFill()
        dirtyRect.fill()
        NSColor.controlBackgroundColor.blended(withFraction: 0.045, of: .labelColor)?.setFill()
        NSRect(x: 0, y: 0, width: sidebarWidth, height: bounds.height).intersection(dirtyRect).fill()
    }

    public override func layout() {
        super.layout()
        let side = sidebarWidth
        let left = side + 24
        let width = max(1, bounds.width - left - 24)
        filter.frame = NSRect(x: 12, y: 14, width: side - 24, height: 26)
        total.frame = NSRect(x: 16, y: 52, width: side - 32, height: 18)
        rows.frame = NSRect(x: 0, y: 76, width: side, height: max(1, bounds.height - 76))
        list.sizeLastColumnToFit()
        divider.frame = NSRect(x: side, y: 0, width: 1, height: bounds.height)
        let h = ceil(heading.cell!.cellSize(forBounds: NSRect(x: 0, y: 0, width: width, height: 300)).height)
        heading.frame = NSRect(x: left - 2, y: 20, width: width, height: h)
        version.frame = NSRect(x: left - 2, y: heading.frame.maxY + 5, width: width, height: 20)
        let y = version.frame.maxY + 15
        page.frame = NSRect(x: left - 16, y: y, width: width + 32, height: max(1, bounds.height - y - 16))
    }

    public func numberOfRows(in tableView: NSTableView) -> Int { entries.count }

    public func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        let entry = entries[row]
        let id = NSUserInterfaceItemIdentifier("entry")
        let cell = (tableView.makeView(withIdentifier: id, owner: self) as? NoticeCell) ?? NoticeCell()
        cell.identifier = id
        cell.title.stringValue = entry.name
        cell.detail.stringValue = entry.version
        cell.toolTip = entry.name + " " + entry.version
        return cell
    }

    public func tableViewSelectionDidChange(_ notification: Notification) { displayEntry() }

    public func controlTextDidChange(_ notification: Notification) {
        if (filter.currentEditor() as? NSTextView)?.hasMarkedText() != true { update() }
    }

    public func control(
        _ control: NSControl, textView: NSTextView, doCommandBy selector: Selector
    ) -> Bool {
        guard !textView.hasMarkedText() else { return false }
        if selector == #selector(NSResponder.moveDown(_:)) || selector == #selector(NSResponder.insertNewline(_:)) {
            window?.makeFirstResponder(list)
            return true
        }
        return false
    }

    public var canStep: Bool { entries.count > 1 }
    public func step(_ delta: Int) {
        guard canStep else { return }
        select((max(list.selectedRow, 0) + delta + entries.count) % entries.count)
    }

    private func select(_ row: Int) {
        list.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        list.scrollRowToVisible(row)
    }

    func update() {
        let terms = filter.stringValue.split(whereSeparator: \.isWhitespace).map(String.init)
        let previous = entries.indices.contains(list.selectedRow) ? entries[list.selectedRow] : nil
        entries = (catalog?.entries ?? []).filter { $0.matches(terms) }.sorted {
            if $0.group != $1.group { return $0.group == "native" }
            return $0.name == $1.name ? $0.version.localizedStandardCompare($1.version) == .orderedDescending :
                $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
        total.stringValue = chinese ? "\(entries.count) 个组件" :
            (entries.count == 1 ? "1 component" : "\(entries.count) components")
        list.reloadData()
        if !entries.isEmpty {
            let same = entries.firstIndex { $0.name == previous?.name && $0.version == previous?.version }
            select(same ?? 0)
        } else {
            list.deselectAll(nil)
        }
        displayEntry()
    }

    private func displayEntry() {
        let body: String
        if let catalog, entries.indices.contains(list.selectedRow) {
            let entry = entries[list.selectedRow]
            heading.stringValue = entry.name
            let kind = entry.group == "javascript" ? "JavaScript" : (chinese ? "阅读器" : "Reader")
            version.stringValue = kind + "  ·  " + entry.version
            body = catalog.body(entry) ?? (chinese ? "无法读取声明文件。" : "The notice file is unavailable.")
        } else if catalog == nil {
            heading.stringValue = chinese ? "无法读取第三方声明" : "Notices unavailable"
            version.stringValue = ""
            body = chinese ? "请检查应用是否安装完整。" : "Check that the application is installed correctly."
        } else {
            heading.stringValue = chinese ? "没有匹配的组件" : "No matching components"
            version.stringValue = ""
            body = chinese ? "请尝试其他名称或版本号。" : "Try another name or version number."
        }
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 3
        text.textStorage?.setAttributedString(NSAttributedString(string: body, attributes: [
            .font: NSFont.systemFont(ofSize: 14), .foregroundColor: NSColor.labelColor, .paragraphStyle: style,
        ]))
        text.setSelectedRange(NSRange(location: 0, length: 0))
        text.scrollToBeginningOfDocument(nil)
        needsLayout = true
    }
}
