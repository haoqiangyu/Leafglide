import ReaderCore
import SwiftUI

final class FileRow: NSTableRowView {
    override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }
    override func drawSelection(in dirtyRect: NSRect) {
        Library.shared.style.greenAccent.withAlphaComponent(0.12).setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 8, dy: 1), xRadius: 6, yRadius: 6).fill()
    }
}

// These seven symbols are the same for every visible row. Share their
// configured representations until the appearance changes.
private struct FolderSymbols {
    let rtl: Bool
    let accent: NSColor
    let document, active, closed, opened, book, down, right: NSImage?
    init(accent: NSColor, rtl: Bool) {
        self.rtl = rtl
        self.accent = accent
        let muted = NSColor.labelColor.withAlphaComponent(0.76)
        func symbol(_ name: String, _ color: NSColor, _ side: CGFloat = 16) -> NSImage? {
            guard
                let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
                    .withSymbolConfiguration(.init(paletteColors: [color])),
                image.size.width > 0, image.size.height > 0
            else { return nil }
            let scale = side / max(image.size.width, image.size.height)
            let size = NSSize(width: ceil(image.size.width * scale), height: ceil(image.size.height * scale))
            // Keep only the actual sidebar pixels, not the larger symbol
            // representations. Both sizes together cost at most 5 KiB per icon.
            let result = NSImage(size: size)
            result.cacheMode = .never
            for factor in 1...2 {
                guard
                    let rep = NSBitmapImageRep(
                        bitmapDataPlanes: nil, pixelsWide: Int(size.width) * factor,
                        pixelsHigh: Int(size.height) * factor, bitsPerSample: 8, samplesPerPixel: 4,
                        hasAlpha: true,
                        isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
                else { return image }
                rep.size = size
                guard let context = NSGraphicsContext(bitmapImageRep: rep) else { return image }
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = context
                image.draw(in: NSRect(origin: .zero, size: size))
                NSGraphicsContext.restoreGraphicsState()
                result.addRepresentation(rep)
            }
            return result
        }
        document = symbol("doc.text", muted)
        active = symbol("doc.text", accent)
        closed = symbol("folder", accent)
        opened = symbol("folder.fill", accent)
        book = symbol("book", accent, 15)
        down = symbol("chevron.down", muted, 10)
        right = symbol(rtl ? "chevron.left" : "chevron.right", muted, 10)
    }
}

private final class FileCell: NSTableCellView {
    // Only visible rows carry labels. A single drawing surface also avoids
    // attaching five separate views each time a result enters the viewport.
    private var title = NSAttributedString()
    private var parent: NSAttributedString?
    private var leading: CGFloat = 0
    private var icon: NSImage?
    private var disclosure: NSImage?
    private var current: NSImage?
    private var version: UInt = 0
    private var index = 0
    private weak var desk: Desk?

    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
    }
    required init?(coder: NSCoder) { nil }

    override func draw(_ dirtyRect: NSRect) {
        #if LEAF_FOLDER_TIMING
            let started = DispatchTime.now().uptimeNanoseconds
            defer { FolderTiming.draw += DispatchTime.now().uptimeNanoseconds - started }
        #endif
        super.draw(dirtyRect)
        let x = leading + 21
        let rtl = desk?.library.language.rightToLeft == true
        let width = max(0, bounds.width - x - (current == nil ? 16 : 34))
        let mid = floor(bounds.midY)
        func draw(_ image: NSImage?, at left: CGFloat, size: CGFloat) {
            guard let image, image.size.width > 0, image.size.height > 0 else { return }
            let scale = min(size / image.size.width, size / image.size.height)
            let w = ceil(image.size.width * scale)
            let h = ceil(image.size.height * scale)
            let origin = rtl ? bounds.width - left - size : left
            image.draw(in: NSRect(x: origin + floor((size - w) / 2), y: mid - floor(h / 2), width: w, height: h))
        }
        draw(disclosure, at: leading - 13, size: 10)
        draw(icon, at: leading, size: 16)
        draw(current, at: bounds.width - 31, size: 15)
        guard width > 2 else { return }
        let start = rtl ? bounds.width - x - width : x + 2
        title.draw(in: NSRect(x: start, y: mid - (parent == nil ? 9 : 1), width: width - 2, height: 18))
        parent?.draw(in: NSRect(x: start, y: mid - 16, width: width - 2, height: 15))
    }
    private static func style(_ mode: NSLineBreakMode, rtl: Bool = false) -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = mode
        if rtl { style.alignment = .right }
        return style
    }
    private static let rtlName = style(.byTruncatingMiddle, rtl: true)
    private static let rtlPath = style(.byTruncatingHead, rtl: true)
    private static let nameStyle = style(.byTruncatingMiddle)
    private static let pathStyle = style(.byTruncatingHead)

    func update(_ entry: Entry, desk: Desk, index: Int, version: UInt, symbols: FolderSymbols) {
        self.desk = desk
        self.index = index
        self.version = version
        let tree = desk.folder
        let filter = tree.displayedFilter
        let url = entry.url
        let active =
            url == desk.active.url
            || (entry.name == desk.active.url?.lastPathComponent
                && url.standardizedFileURL == desk.active.url?.standardizedFileURL)
        let expanded = filter.isEmpty && tree.expanded.contains(url)
        let accent = symbols.accent
        icon =
            entry.folder
            ? (expanded ? symbols.opened : symbols.closed) : (active ? symbols.active : symbols.document)
        current = active ? symbols.book : nil
        disclosure = entry.folder && filter.isEmpty ? (expanded ? symbols.down : symbols.right) : nil
        leading = 16 + (filter.isEmpty ? CGFloat(min(entry.level, 7) + 1) * 13 : 0)
        let text = NSMutableAttributedString(
            string: entry.name,
            attributes: [
                .paragraphStyle: symbols.rtl ? Self.rtlName : Self.nameStyle,
                .font: NSFont.systemFont(ofSize: 13, weight: active ? .semibold : .regular),
                .foregroundColor: active ? accent : NSColor.labelColor,
            ])
        if !filter.isEmpty, let range = entry.name.range(of: filter, options: .caseInsensitive, locale: .current)
        {
            text.addAttributes(
                [.font: NSFont.systemFont(ofSize: 13, weight: .semibold), .foregroundColor: accent],
                range: NSRange(range, in: entry.name))
        }
        title = text
        var label = [entry.name]
        if filter.isEmpty {
            parent = nil
        } else {
            let path = entry.directory.pathComponents.suffix(entry.level + 1).joined(
                separator: " / ")
            parent = NSAttributedString(
                string: path,
                attributes: [
                    .paragraphStyle: symbols.rtl ? Self.rtlPath : Self.pathStyle, .font: NSFont.systemFont(ofSize: 11),
                    .foregroundColor: NSColor.secondaryLabelColor,
                ])
            label.append(path)
        }
        toolTip = url.path
        if active { label.append(L("正在阅读", "Now reading")) }
        if entry.folder {
            label.append(expanded ? L("收起文件夹", "Collapse folder") : L("展开文件夹", "Expand folder"))
        }
        setAccessibilityLabel(label.joined(separator: ", "))
        needsDisplay = true
    }
    override func accessibilityPerformPress() -> Bool {
        guard let desk, desk.folderVisible, desk.folder.version == version, desk.folder.ready else {
            return false
        }
        desk.openEntry(index, version: version)
        return true
    }
}

final class FolderTable: NSTableView, NSTableViewDataSource, NSTableViewDelegate {
    weak var desk: Desk?
    var version: UInt = 0
    var active: URL?
    var language = ReaderLanguage.english
    var dark = false
    // All windows use the library's theme. Keep at most one palette.
    private static var palette: FolderSymbols?
    var cursor: Int?
    var filter = ""
    private var trackedVersion: UInt?
    private let reuse = NSUserInterfaceItemIdentifier("Leafglide.File")
    func numberOfRows(in tableView: NSTableView) -> Int { desk?.folder.rows.count ?? 0 }
    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { FileRow() }
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let desk, desk.folder.version == version, desk.folder.rows.indices.contains(row) else { return nil }
        let cell = makeView(withIdentifier: reuse, owner: self) as? FileCell ?? FileCell(frame: .zero)
        cell.identifier = reuse
        let accent = desk.library.style.greenAccent
        if Self.palette?.accent != accent || Self.palette?.rtl != language.rightToLeft {
            Self.palette = FolderSymbols(accent: accent, rtl: language.rightToLeft)
        }
        guard let symbols = Self.palette else { return nil }
        cell.update(desk.folder.rows[row], desk: desk, index: row, version: version, symbols: symbols)
        #if LEAF_BENCH
            desk.folder.firstVisible = true
        #endif
        return cell
    }
    override func mouseDown(with event: NSEvent) {
        trackedVersion = version
        defer { trackedVersion = nil }
        super.mouseDown(with: event)
    }
    override func scrollRowToVisible(_ row: Int) {
        // AppKit tries to fully expose a partially visible row during mouseDown.
        if trackedVersion != nil && rows(in: visibleRect).contains(row) { return }
        super.scrollRowToVisible(row)
    }
    override func autoscroll(with event: NSEvent) -> Bool {
        // Edge scrolling should start on drag, not on the initial press.
        event.type != .leftMouseDown && super.autoscroll(with: event)
    }
    @objc func chooseRow() {
        desk?.openEntry(clickedRow, version: trackedVersion ?? version)
    }
    override func keyDown(with event: NSEvent) {
        guard let desk, desk.folderVisible, desk.folder.version == version else { return }
        let tree = desk.folder
        // SwiftUI may not yet have mirrored the previous key into AppKit.
        // Otherwise use the native selection (including VoiceOver and type-select).
        let row = tree.cursor != cursor ? tree.cursor ?? selectedRow : selectedRow
        switch event.keyCode {
        case 36, 76: desk.openEntry(row, version: version)
        case 53:
            desk.reader.takeFocus()
        case 115, 119, 116, 121, 125, 126:
            let page = max(1, Int(visibleRect.height / rowHeight) - 1)
            let last = tree.rows.count - 1
            let delta = (event.keyCode == 116 || event.keyCode == 121) ? page : 1
            var target = row + ([116, 126].contains(event.keyCode) ? -delta : delta)
            if event.keyCode == 115 { target = 0 }
            if event.keyCode == 119 { target = last }
            tree.choose(min(last, max(0, target)), version: version)
        case 123, 124:
            guard tree.filter.isEmpty, tree.rows.indices.contains(row) else { return }
            let entry = tree.rows[row]
            let collapse = event.keyCode == (language.rightToLeft ? 124 : 123)
            if entry.folder && tree.expanded.contains(entry.url) == collapse {
                desk.openEntry(row, version: version)
            } else if collapse && entry.level > 0,
                let parent = tree.rows[..<row].lastIndex(where: { $0.level < entry.level })
            {
                tree.choose(parent, version: version)
            } else if !collapse, row + 1 < tree.rows.count,
                tree.rows[row + 1].level > entry.level
            {
                tree.choose(row + 1, version: version)
            }
        default: super.keyDown(with: event)
        }
    }
    override func menu(for event: NSEvent) -> NSMenu? {
        let index = row(at: convert(event.locationInWindow, from: nil))
        guard let tree = desk?.folder, tree.version == version, tree.rows.indices.contains(index) else {
            return nil
        }
        let menu = NSMenu()
        let item = menu.addItem(
            withTitle: L("在 Finder 中显示", "Reveal in Finder"), action: #selector(reveal(_:)), keyEquivalent: "")
        item.target = self
        item.representedObject = tree.rows[index].url
        return menu
    }
    @objc private func reveal(_ sender: NSMenuItem) {
        if let url = sender.representedObject as? URL { NSWorkspace.shared.activateFileViewerSelecting([url]) }
    }
}

struct FolderList: NSViewRepresentable {
    let desk: Desk
    let visible: Bool
    let version: UInt
    let cursor: Int?
    let active: URL?
    let dark: Bool
    let language: ReaderLanguage
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        let table = FolderTable()
        table.headerView = nil
        table.style = .plain
        table.backgroundColor = .clear
        table.intercellSpacing = .zero
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("name"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.delegate = table
        table.dataSource = table
        table.target = table
        table.action = #selector(FolderTable.chooseRow)
        scroll.documentView = table
        return scroll
    }
    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let table = scroll.documentView as? FolderTable else { return }
        if !visible, table.window?.firstResponder === table { desk.reader.takeFocus() }
        scroll.isHidden = !visible
        guard visible else { return }
        let tree = desk.folder
        guard tree.displayedFilter == tree.filter else { return }
        let reload =
            table.desk !== desk || table.version != version || table.active != active || table.dark != dark
            || table.language != language
        guard reload || table.cursor != cursor else { return }
        #if LEAF_FOLDER_TIMING
            let started = DispatchTime.now().uptimeNanoseconds
            defer { FolderTiming.table += DispatchTime.now().uptimeNanoseconds - started }
        #endif
        let previousSelection = table.selectedRow
        let reveal =
            table.desk !== desk || table.active != active || table.cursor != cursor
            || table.filter != tree.displayedFilter
        let reset = table.rowHeight != (tree.displayedFilter.isEmpty ? 30 : 46)
        table.cursor = cursor
        if reload {
            table.desk = desk
            table.version = version
            table.filter = tree.displayedFilter
            table.active = active
            table.dark = dark
            table.language = language
            table.setAccessibilityLabel(L("文件", "Files"))
            if reset { table.rowHeight = tree.displayedFilter.isEmpty ? 30 : 46 }
            table.reloadData()
        }
        let row = cursor ?? active.flatMap(tree.indexOfEntry)
        if let row, tree.rows.indices.contains(row) {
            // A click has already selected the row before SwiftUI mirrors it back.
            let selectedInView = previousSelection == row && table.rows(in: table.visibleRect).contains(row)
            table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            if reveal && !selectedInView { table.scrollRowToVisible(row) }
        } else {
            table.deselectAll(nil)
            if reset { table.scroll(.zero) }
        }
    }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSScrollView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }
}
