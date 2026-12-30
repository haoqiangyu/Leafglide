import ReaderCore
import SwiftUI

/// Keep AppKit's row and accessibility bookkeeping bounded even if every
/// character in a long document is a hit. The search index stays compressed.
struct FindResults: View {
    @ObservedObject var d: Desk
    static let pageSize = 500
    var body: some View {
        let count = d.resultCount
        let version = d.resultsVersion
        let first = d.match / Self.pageSize * Self.pageSize
        let populated = d.showingResults && d.resultsReady && (0..<count).contains(d.match)
        let paging = populated && count > Self.pageSize
        let end = min(count, first + Self.pageSize)
        VStack(spacing: 0) {
            HStack {
                Text(L("查找结果", "Find results")).font(.system(size: 13, weight: .semibold))
                Spacer()
                Tool("xmark", L("收起结果，保留查找", "Hide results and keep finding"), shortcut: .results) { d.toggleResults() }
            }.padding(.leading, 16).padding(.trailing, 8).frame(height: 42)
            Divider()
            ResultList(
                desk: d, version: version, page: populated ? first..<end : 0..<0, visible: populated,
                current: d.match, language: d.library.language, dark: d.library.dark
            )
            .presented(populated)
            .overlay {
                if d.showingResults && !populated {
                    VStack(spacing: 0) {
                        Spacer()
                        Image(systemName: "text.magnifyingglass")
                            .font(.system(size: 23, weight: .light)).foregroundStyle(.secondary)
                        Text(
                            d.searching
                                ? L("正在查找…", "Searching…")
                                : d.query.isEmpty
                                    ? L("输入要查找的文字", "Enter text to find") : L("没有匹配的结果", "No matches")
                        )
                        .font(.system(size: 13, weight: .medium)).padding(.top, 11)
                        if !d.query.isEmpty && d.exact && !d.searching {
                            Button(L("忽略大小写再试", "Try ignoring case")) { d.exact = false }
                                .buttonStyle(ReaderAction(.quiet)).toolbarHint(L("忽略大小写再试", "Try ignoring case"), .matchCase)
                                .padding(.top, 4)
                        }
                        Spacer()
                    }
                }
            }
            if populated { Divider() }
            ZStack {
                HStack(spacing: 1) {
                    Tool("chevron.backward", L("上一页结果", "Previous results page"), shortcut: .previousPage) {
                        d.selectResult(first - Self.pageSize, version: version)
                    }.keyboardShortcut(ToolbarKey.previousPage.keyboardShortcut)
                        .disabled(first == 0 || !paging || d.jump != nil)
                    Spacer(minLength: 0)
                    NumberJump(desk: d, version: version, index: d.match, visible: paging)
                    Spacer(minLength: 0)
                    Tool("chevron.forward", L("下一页结果", "Next results page"), shortcut: .nextPage) {
                        d.selectResult(end, version: version)
                    }.keyboardShortcut(ToolbarKey.nextPage.keyboardShortcut)
                        .disabled(end == count || !paging || d.jump != nil)
                }.padding(.horizontal, 6).presented(paging).hideHints(!paging)
                if populated && !paging {
                    Text(L("↑ ↓  切换结果", "↑ ↓  Move between results"))
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }.frame(height: populated ? 36 : 0).clipped()
        }.background(Color(nsColor: .windowBackgroundColor))
    }
}

private struct NumberJump: View {
    let desk: Desk
    let version: UInt
    let index: Int
    let visible: Bool
    @StateObject private var input = ResultNumber.Input()

    var body: some View {
        HStack(spacing: 6) {
            Text(L("跳至", "Go to")).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize()
            ResultNumber(desk: desk, version: version, index: index, input: input, visible: visible)
                .frame(width: 82)
                .help(L("输入结果序号后按回车", "Enter a result number and press Return"))
            Tool("return", L("跳至该结果", "Go to result"), shortcut: .submit) { input.submit() }
        }
    }
}

private struct ResultNumber: NSViewRepresentable {
    let desk: Desk
    let version: UInt
    let index: Int
    let input: Input
    let visible: Bool

    @MainActor final class Input: NSObject, ObservableObject, NSTextFieldDelegate {
        weak var desk: Desk?
        weak var field: NSTextField?
        var version: UInt = 0
        var index = -1
        func submit() {
            guard let field, !field.isHidden, let desk, desk.resultsVersion == version else { return }
            if desk.selectNumber(field.stringValue, version: version) {
                field.stringValue = String(desk.match + 1)
                desk.focusDocument()
            } else {
                field.stringValue = String(index + 1)
                field.selectText(nil)
            }
        }
        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard !textView.hasMarkedText() else { return false }
            if selector == #selector(NSResponder.insertNewline(_:)) {
                submit()
                return true
            }
            if selector == #selector(NSResponder.cancelOperation(_:)) {
                desk?.showFind(false)
                return true
            }
            return false
        }
    }
    func makeCoordinator() -> Input { input }
    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField(string: "")
        field.bezelStyle = .roundedBezel
        field.usesSingleLineMode = true
        field.alignment = .center
        field.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        input.desk = desk
        input.field = field
        input.index = -1
        field.delegate = input
        return field
    }
    func updateNSView(_ field: NSTextField, context: Context) {
        field.isHidden = !visible
        if !visible {
            field.abortEditing()
            field.stringValue = ""
            input.index = -1
            return
        }
        field.setAccessibilityLabel(L("结果序号", "Result number"))
        field.placeholderString = L("序号", "Number")
        if input.version != version || input.index != index {
            input.index = index
            input.version = version
            field.stringValue = String(index + 1)
        }
    }
    static func dismantleNSView(_ field: NSTextField, coordinator: Input) {
        field.delegate = nil
        field.abortEditing()
        field.stringValue = ""
        coordinator.desk = nil
        coordinator.field = nil
    }
}

private final class ResultRow: NSTableRowView {
    override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }
    override func drawSelection(in dirtyRect: NSRect) {
        Library.shared.style.greenAccent.withAlphaComponent(0.13).setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 7, dy: 2), xRadius: 7, yRadius: 7).fill()
    }
}

final class FindResultCell: NSTableCellView {
    private static let snippets = WorkLane(limit: 2, qos: .utility)
    private var loading: BlockOperation?
    deinit { loading?.cancel() }

    func configureStream(_ stream: StreamDocument, index: Int, version: UInt, desk: Desk) {
        let target = stream.matches[index]
        let section = desk.source ? L("源码", "Source") : L("正文", "Text")
        let placeholder = FindExcerpt(stream: desk.query as NSString, range: NSRange(location: 0, length: desk.query.utf16.count), section: section)
        configure(placeholder, index: index, version: version, desk: desk)
        let job = BlockOperation()
        loading = job
        job.addExecutionBlock { [weak job, weak self, weak desk, input = stream.input] in
            guard let job, let excerpt = try? input.excerpt(target, section: section, op: job) else { return }
            DispatchQueue.main.async { [weak self, weak desk] in
                guard let self, let desk, self.loading === job, desk.resultsVersion == version else { return }
                self.configure(excerpt, index: index, version: version, desk: desk)
            }
        }
        Self.snippets.submit(job)
    }

    private let heading = NSTextField(labelWithString: "")
    private let preview = NSTextField(wrappingLabelWithString: "")
    private let ordinal = NSTextField(labelWithString: "")
    weak var desk: Desk?
    private var version: UInt = 0
    private var index = 0
    override init(frame: NSRect) {
        super.init(frame: frame)
        for label in [heading, preview, ordinal] {
            label.setAccessibilityElement(false)
            label.lineBreakMode = .byTruncatingTail
            addSubview(label)
        }
        heading.font = .systemFont(ofSize: 11, weight: .medium)
        heading.textColor = .secondaryLabelColor
        ordinal.font = .monospacedDigitSystemFont(ofSize: 10, weight: .regular)
        ordinal.textColor = .secondaryLabelColor
        ordinal.alignment = .right
        preview.maximumNumberOfLines = 2
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
    }
    required init?(coder: NSCoder) { nil }
    override func layout() {
        super.layout()
        let width = max(0, bounds.width - 32)
        let labelWidth = (ordinal.stringValue as NSString).size(withAttributes: [.font: ordinal.font!]).width
        let badgeWidth = min(width, ceil(labelWidth) + 6)
        let rtl = desk?.library.language.rightToLeft == true
        ordinal.frame = NSRect(x: rtl ? 16 : 16 + width - badgeWidth, y: 44, width: badgeWidth, height: 15)
        heading.frame = NSRect(x: rtl ? 24 + badgeWidth : 16, y: 44, width: max(0, width - badgeWidth - 8), height: 15)
        preview.frame = NSRect(x: 16, y: 8, width: width, height: 33)
    }
    func configure(_ excerpt: FindExcerpt, index: Int, version: UInt, desk: Desk) {
        loading?.cancel()
        loading = nil
        self.desk = desk
        self.version = version
        self.index = index
        heading.stringValue = excerpt.section
        ordinal.stringValue = String(index + 1)
        let value = excerpt.before + excerpt.match + excerpt.after
        let text = NSMutableAttributedString(
            string: value,
            attributes: [
                .font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.labelColor,
            ])
        let active = NSRange(location: excerpt.before.utf16.count, length: excerpt.match.utf16.count)
        text.addAttributes(
            [
                .font: NSFont.systemFont(ofSize: 13, weight: .semibold),
                .backgroundColor: NSColor.systemYellow.withAlphaComponent(0.33),
            ], range: active)
        preview.attributedStringValue = text
        toolTip = value
        setAccessibilityLabel([ordinal.stringValue, excerpt.section, value].joined(separator: ", "))
        needsLayout = true
    }
    override func accessibilityPerformPress() -> Bool {
        guard let desk, desk.resultsVersion == version, desk.showingResults,
            desk.jump == nil, (0..<desk.resultCount).contains(index), desk.resultsReady
        else { return false }
        desk.selectResult(index, version: version)
        return true
    }
}

final class FindResultTable: NSTableView, NSTableViewDataSource, NSTableViewDelegate {
    weak var desk: Desk?
    var version: UInt = 0
    var page = 0..<0
    var language = ReaderLanguage.english
    var dark = false
    var current = -1
    private let reuse = NSUserInterfaceItemIdentifier("Leafglide.FindResult")
    func numberOfRows(in tableView: NSTableView) -> Int { page.count }
    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { ResultRow() }
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let index = page.lowerBound + row
        guard let desk, desk.resultsVersion == version, page.contains(index),
              (0..<desk.resultCount).contains(index) else { return nil }
        let cell = makeView(withIdentifier: reuse, owner: self) as? FindResultCell ?? FindResultCell(frame: .zero)
        cell.identifier = reuse
        if let stream = desk.stream {
            cell.configureStream(stream, index: index, version: version, desk: desk)
        } else if let excerpt = desk.reader.coordinates?.excerpt(for: desk.hits[index], language: language, query: desk.query, exactCase: desk.exact) {
            cell.configure(excerpt, index: index, version: version, desk: desk)
        } else { return nil }
        return cell
    }
    override func mouseDown(with event: NSEvent) {
        // A file update between mouse-down and mouse-up can replace the
        // results while NSTableView is tracking the click.
        trackedVersion = version
        defer { trackedVersion = nil }
        super.mouseDown(with: event)
    }
    private var trackedVersion: UInt?
    @objc func chooseRow() {
        guard clickedRow >= 0, clickedRow < page.count else { return }
        desk?.selectResult(page.lowerBound + clickedRow, version: trackedVersion ?? version)
    }
    override func keyDown(with event: NSEvent) {
        guard let desk, desk.resultsVersion == version else { return }
        switch event.keyCode {
        case 125: desk.next(1)
        case 126: desk.next(-1)
        case 115: desk.selectResult(0, version: version)
        case 119: desk.selectResult(desk.resultCount - 1, version: version)
        case 116, 121:
            let step = max(1, Int(visibleRect.height / rowHeight) - 1)
            let target = desk.match + (event.keyCode == 121 ? step : -step)
            desk.selectResult(min(max(0, target), desk.resultCount - 1), version: version)
        case 36, 76:
            if selectedRow >= 0 { desk.selectResult(page.lowerBound + selectedRow, version: version) }
            desk.focusDocument()
        case 53: desk.showFind(false)
        default: super.keyDown(with: event)
        }
    }
}

private struct ResultList: NSViewRepresentable {
    let desk: Desk
    let version: UInt
    let page: Range<Int>
    let visible: Bool
    let current: Int
    let language: ReaderLanguage
    let dark: Bool

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        return scroll
    }
    func updateNSView(_ scroll: NSScrollView, context: Context) {
        scroll.isHidden = !visible
        if !visible {
            if scroll.documentView != nil { scroll.documentView = nil }
            return
        }
        if scroll.documentView == nil {
            let table = FindResultTable()
            table.headerView = nil
            table.style = .plain
            table.rowHeight = 68
            table.backgroundColor = .clear
            table.intercellSpacing = .zero
            table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("result"))
            column.resizingMask = .autoresizingMask
            table.addTableColumn(column)
            table.delegate = table
            table.dataSource = table
            table.target = table
            table.action = #selector(FindResultTable.chooseRow)
            scroll.documentView = table
        }
        guard let table = scroll.documentView as? FindResultTable else { return }
        let reload =
            table.desk !== desk || table.version != version || table.page != page
            || table.language != language || table.dark != dark
        guard reload || table.current != current else { return }
        table.current = current
        if reload {
            table.desk = desk
            table.version = version
            table.page = page
            table.language = language
            table.dark = dark
            table.setAccessibilityLabel(L("查找结果", "Find results"))
            table.reloadData()
        }
        let row = current - page.lowerBound
        guard row >= 0, row < table.numberOfRows else { return }
        table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        table.scrollRowToVisible(row)
        if reload {
            DispatchQueue.main.async { [weak table] in
                guard let table, table.version == version, table.current == current else { return }
                table.sizeLastColumnToFit()
                table.scrollRowToVisible(row)
            }
        }
    }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSScrollView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }
}
