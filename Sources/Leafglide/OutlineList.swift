import ReaderCore
import SwiftUI

private final class OutlineRow: NSTableRowView {
    override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }
    override func drawSelection(in dirtyRect: NSRect) {
        guard let table = enclosingScrollView?.documentView as? OutlineTable,
              window?.firstResponder === table || table.filterCursor != nil else { return }
        Library.shared.style.greenAccent.withAlphaComponent(0.7).setStroke()
        let ring = NSBezierPath(roundedRect: bounds.insetBy(dx: 8, dy: 1), xRadius: 6, yRadius: 6)
        ring.lineWidth = 1.5
        ring.stroke()
    }
}

private final class OutlineCell: NSTableCellView {
    private weak var owner: OutlineTable?
    private var version: UInt = 0
    private var index = -1
    private var label: NSAttributedString?
    private var previewLabel: ((CGFloat) -> NSAttributedString)?
    private var x: CGFloat = 0
    private var rtl = false
    private var branch = false
    private var collapsed = false
    private var active = false
    private var hover = false
    private var tracking: NSTrackingArea?
    #if LEAF_BENCH || LEAF_OUTLINE_PROBE
        private var marker: NavigationRow?
    #endif

    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
    }
    required init?(coder: NSCoder) { nil }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        guard tracking == nil else { return }
        let area = NSTrackingArea(rect: .zero, options: [.inVisibleRect, .mouseEnteredAndExited, .activeInKeyWindow],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }
    override func mouseEntered(with event: NSEvent) { hover = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { hover = false; needsDisplay = true }

    func clear() {
        owner = nil
        label = nil
        previewLabel = nil
        toolTip = nil
        active = false
        hover = false
        index = -1
        setAccessibilityLabel(nil)
        setAccessibilityValue(nil)
        #if LEAF_BENCH || LEAF_OUTLINE_PROBE
            marker?.active = false
            marker?.identifier = nil
        #endif
    }

    override func setFrameSize(_ size: NSSize) {
        let changed = size.width != bounds.width
        super.setFrameSize(size)
        // Only search matches need to recalculate the text around the highlight.
        if changed, let previewLabel {
            label = previewLabel(size.width)
            needsDisplay = true
        }
    }

    func update(_ table: OutlineTable, _ desk: Desk, _ row: Int) {
        owner = table
        version = table.version
        index = row
        let h = desk.outline[row]
        let text = h.outlineLabel
        branch = desk.outline.hasChildren(at: row)
        collapsed = branch && desk.active.folded.contains(h.id)
        active = table.current == row
        rtl = table.language.rightToLeft
        x = 12 + CGFloat(h.level - 1) * 12
        let paragraph = NSMutableParagraphStyle()
        if rtl { paragraph.alignment = .right }
        paragraph.lineBreakMode = .byTruncatingTail
        let color = active ? desk.library.style.greenAccent : (h.level > 2 ? NSColor.secondaryLabelColor : .labelColor)
        let font = NSFont.systemFont(ofSize: 13, weight: active || h.level == 1 ? .semibold : .regular)
        let attributes: [NSAttributedString.Key: Any] = [
            .paragraphStyle: paragraph, .foregroundColor: color, .font: font]
        if let preview = desk.outline.preview(at: row) {
            let highlight = desk.library.style.greenAccent.withAlphaComponent(0.22)
            let inset = x + 48
            previewLabel = { width in
                let match = preview.outlineLabel(widthLimit: width - inset, font: font)
                let title = NSMutableAttributedString(string: match.text, attributes: attributes)
                title.addAttribute(.backgroundColor, value: highlight, range: match.highlight)
                return title
            }
            label = previewLabel?(bounds.width)
        } else {
            previewLabel = nil
            label = NSAttributedString(string: text, attributes: attributes)
        }
        toolTip = text
        setAccessibilityLabel(L("\(h.level) 级标题，\(text)", "Heading level \(h.level), \(text)"))
        let state = branch ? (collapsed ? L("已折叠", "Collapsed") : L("已展开", "Expanded")) : ""
        setAccessibilityValue([active ? L("当前章节", "Current section") : "", state]
            .filter { !$0.isEmpty }.joined(separator: ", "))
        #if LEAF_BENCH || LEAF_OUTLINE_PROBE
            if desk.measuringNavigation {
                if marker == nil {
                    let indicator = NavigationRow(frame: bounds)
                    indicator.autoresizingMask = [.width, .height]
                    addSubview(indicator)
                    desk.outlineMarkers.add(indicator)
                    marker = indicator
                }
                marker?.identifier = NSUserInterfaceItemIdentifier(h.id)
                marker?.active = active
            }
        #endif
        needsDisplay = true
    }

    override func accessibilityPerformPress() -> Bool {
        guard let owner, owner.row(for: self) == index else { return false }
        return owner.perform(index, version: version, fold: false)
    }
    override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? {
        guard branch, let owner else { return nil }
        let name = collapsed ? L("展开子标题", "Expand subheadings") : L("折叠子标题", "Collapse subheadings")
        return [NSAccessibilityCustomAction(name: name) { [weak owner, index, version] in
            owner?.perform(index, version: version, fold: true) ?? false
        }]
    }
    func hitDisclosure(_ point: NSPoint) -> Bool {
        let offset = rtl ? bounds.width - point.x : point.x
        return branch && offset >= x - 4 && offset < x + 20
    }

    override func draw(_ dirtyRect: NSRect) {
        guard label != nil else { return }
        let center = floor(bounds.midY)
        if active || hover {
            let color = active ? Library.shared.style.greenAccent : NSColor.labelColor
            color.withAlphaComponent(active ? (hover ? 0.18 : 0.12) : 0.055).setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 9, dy: 1), xRadius: 6, yRadius: 6).fill()
        }
        if branch {
            let chevron = NSBezierPath()
            func position(_ offset: CGFloat) -> CGFloat { rtl ? bounds.width - x - offset : x + offset }
            if collapsed {
                chevron.move(to: NSPoint(x: position(7), y: center + 3))
                chevron.line(to: NSPoint(x: position(10), y: center))
                chevron.line(to: NSPoint(x: position(7), y: center - 3))
            } else {
                chevron.move(to: NSPoint(x: position(5), y: center + 1.5))
                chevron.line(to: NSPoint(x: position(8.5), y: center - 1.5))
                chevron.line(to: NSPoint(x: position(12), y: center + 1.5))
            }
            chevron.lineWidth = 1.5
            chevron.lineCapStyle = .round
            chevron.lineJoinStyle = .round
            NSColor.secondaryLabelColor.setStroke()
            chevron.stroke()
        }
        label?.draw(in: NSRect(x: rtl ? 17 : x + 20, y: center - 9, width: max(0, bounds.width - x - 37), height: 18))
    }
}

final class OutlineTable: NSTableView, NSTableViewDataSource, NSTableViewDelegate {
    weak var desk: Desk?
    var version: UInt = 0
    var current: Int?
    var filterCursor: Int?
    var lastFocus: UUID?
    var dark = false
    var language = ReaderLanguage.english
    private let reuse = NSUserInterfaceItemIdentifier("Leafglide.Outline")
    private let cells = NSHashTable<OutlineCell>.weakObjects()
    private var pendingFold: (version: UInt, row: Int, y: CGFloat)?
    private var trackingVersion: UInt?
    private var savedCursor: (revision: UUID, index: Int, y: CGFloat)?

    func prepareForSave(_ owner: Desk, previous: Snapshot, next: Snapshot) {
        guard owner === desk else { return }
        let index: Int
        let y: CGFloat
        if let savedCursor, savedCursor.revision == previous.revision {
            index = savedCursor.index
            y = savedCursor.y
        } else {
            guard version == owner.outlineVersion, owner.outline.indices.contains(selectedRow) else { return }
            index = owner.outline.headingIndex(at: selectedRow)
            y = rect(ofRow: selectedRow).minY - visibleRect.minY
        }
        savedCursor = next.relocatedHeading(index, from: previous, using: owner.lastChanges).map {
            (next.revision, $0, y)
        }
    }

    func numberOfRows(in tableView: NSTableView) -> Int {
        guard let desk, desk.outlineVersion == version else { return 0 }
        return desk.outline.count
    }
    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { OutlineRow() }
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let desk, version == desk.outlineVersion, desk.outline.indices.contains(row) else { return nil }
        let cell: OutlineCell
        if let old = makeView(withIdentifier: reuse, owner: self) as? OutlineCell {
            cell = old
        } else {
            cell = OutlineCell(frame: .zero)
            cell.identifier = reuse
            cells.add(cell)
        }
        cell.update(self, desk, row)
        return cell
    }
    func tableView(_ tableView: NSTableView, didRemove rowView: NSTableRowView, forRow row: Int) {
        (rowView.view(atColumn: 0) as? OutlineCell)?.clear()
    }
    func clear() {
        guard desk != nil || numberOfRows > 0 else { return }
        if window?.firstResponder === self { desk?.focusDocument() }
        desk = nil
        savedCursor = nil
        pendingFold = nil
        current = nil
        filterCursor = nil
        deselectAll(nil)
        reloadData()
        for cell in cells.allObjects { cell.clear() }
    }

    @discardableResult func perform(_ row: Int, version: UInt, fold: Bool) -> Bool {
        guard let desk, version == self.version, desk.outlineVersion == version, desk.outlineVisible,
              !desk.filteringOutline, desk.jump == nil, desk.outline.indices.contains(row)
        else { return false }
        let heading = desk.outline[row]
        if fold {
            guard desk.outline.hasChildren(at: row) else { return false }
            let y = rect(ofRow: row).minY - visibleRect.minY
            if !desk.active.folded.insert(heading.id).inserted { desk.active.folded.remove(heading.id) }
            desk.refreshOutline()
            pendingFold = (desk.outlineVersion, row, y)
        } else {
            desk.visitOutlineRow(row)
        }
        return true
    }

    override func mouseDown(with event: NSEvent) {
        let row = row(at: convert(event.locationInWindow, from: nil))
        if row >= 0, let cell = view(atColumn: 0, row: row, makeIfNecessary: false) as? OutlineCell,
           cell.hitDisclosure(cell.convert(event.locationInWindow, from: nil)) {
            perform(row, version: version, fold: true)
            return
        }
        trackingVersion = version
        defer { trackingVersion = nil }
        super.mouseDown(with: event)
    }
    @objc func openRow() { perform(clickedRow, version: trackingVersion ?? version, fold: false) }
    func cursor(_ index: Int) {
        guard index >= 0, index < numberOfRows else { return }
        selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
        scrollRowToVisible(index)
    }
    func cancelNavigation() {
        guard let desk else { return }
        if desk.outlineSearchVisible {
            desk.closeOutlineSearch()
        } else {
            if let current { cursor(current) } else { deselectAll(nil) }
            desk.focusDocument()
        }
    }
    override func keyDown(with event: NSEvent) {
        guard let desk, desk.outlineVersion == version, !desk.outline.isEmpty else { return }
        let row = selectedRow >= 0 ? selectedRow : current ?? 0
        guard desk.outline.indices.contains(row) else { return }
        switch event.keyCode {
        case 36, 76, 49: perform(row, version: version, fold: false)
        case 53: cancelNavigation()
        case 115: cursor(0)
        case 119: cursor(numberOfRows - 1)
        case 116, 121, 125, 126:
            let step = event.keyCode == 116 || event.keyCode == 121 ? max(1, Int(visibleRect.height / rowHeight) - 1) : 1
            let next = row + (event.keyCode == 116 || event.keyCode == 126 ? -step : step)
            cursor(min(max(0, next), numberOfRows - 1))
        case 123, 124:
            let expand = event.keyCode == (language.rightToLeft ? 123 : 124)
            let h = desk.outline[row]
            let parent = desk.outline.hasChildren(at: row)
            if parent && desk.active.folded.contains(h.id) == expand {
                perform(row, version: version, fold: true)
            } else if expand && parent {
                cursor(row + 1)
            } else if !expand, desk.stream != nil {
                if let ancestor = (0..<row).last(where: { desk.outline[$0].level < h.level }) { cursor(ancestor) }
            } else if !expand, let ancestor = desk.doc?.headingParent(desk.outline.headingIndex(at: row)) {
                cursor(desk.outline.floorIndex(ancestor.block) { $0.block })
            }
        default: super.keyDown(with: event)
        }
    }
    func sync(_ model: OutlineList) {
        let desk = model.desk
        let reload = self.desk !== desk || version != model.version || dark != model.dark || language != model.language
        let focus = model.focus != nil && lastFocus != model.focus
        let prior = current
        let moved = filterCursor != model.cursor
        guard reload || prior != model.active || moved || focus else { return }
        filterCursor = model.cursor
        // The keyboard cursor is independent of the reading indicator, even
        // when a transient navigation field owns the shared field editor.
        let browsing = !focus && self.desk === desk
            && (window?.firstResponder === self || desk.jump?.origin?.control === self)
        var keep: (row: Int, y: CGFloat)?
        if browsing {
            if let savedCursor, savedCursor.revision == desk.doc?.revision,
                let row = desk.outline.row(forHeading: savedCursor.index)
            {
                keep = (row, savedCursor.y)
            } else if version == model.version, desk.outline.indices.contains(selectedRow) {
                keep = (selectedRow, rect(ofRow: selectedRow).minY - visibleRect.minY)
            }
        }
        savedCursor = nil
        current = model.active
        lastFocus = model.focus
        if reload {
            self.desk = desk
            version = model.version
            dark = model.dark
            language = model.language
            setAccessibilityLabel(L("文档目录", "Document outline"))
            for cell in cells.allObjects { cell.clear() }
            reloadData()
        } else if prior != current {
            for index in [prior, current].compactMap({ $0 }) where desk.outline.indices.contains(index) {
                let cell = view(atColumn: 0, row: index, makeIfNecessary: false) as? OutlineCell
                cell?.update(self, desk, index)
            }
        }
        defer { pendingFold = nil }
        if let fold = pendingFold, fold.version == version, !focus {
            // The reader may be in an unrelated chapter. Keep the disclosure
            // under the pointer instead of jumping back to that chapter.
            selectRowIndexes(IndexSet(integer: fold.row), byExtendingSelection: false)
            scroll(NSPoint(x: 0, y: max(0, rect(ofRow: fold.row).minY - fold.y)))
            scrollRowToVisible(fold.row)
            return
        }
        if let filterCursor {
            if reload || moved { cursor(filterCursor) }
        } else if let keep {
            if reload {
                scroll(NSPoint(x: 0, y: max(0, rect(ofRow: keep.row).minY - keep.y)))
                cursor(keep.row)
            }
        } else if let current { cursor(current) }
        else if focus { cursor(0) }
        else {
            deselectAll(nil)
            if reload { scroll(.zero) }
        }
        if focus || reload {
            DispatchQueue.main.async { [weak self, weak desk, version, request = model.focus] in
                guard let self, let desk, self.desk === desk, desk.outlineVersion == version,
                    desk.outlineVisible else { return }
                self.sizeLastColumnToFit()
                if focus, desk.sidebar, request == desk.outlineFocus, desk.jump == nil, desk.window?.attachedSheet == nil {
                    self.window?.makeFirstResponder(self)
                    self.cursor(self.current ?? 0)
                } else if self.selectedRow >= 0 {
                    self.scrollRowToVisible(self.selectedRow)
                }
            }
        }
    }
}

struct OutlineList: NSViewRepresentable {
    let desk: Desk
    let visible: Bool
    let version: UInt
    let active: Int?
    let cursor: Int?
    let focus: UUID?
    let dark: Bool
    let language: ReaderLanguage
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        let table = OutlineTable()
        table.headerView = nil
        table.style = .plain
        table.backgroundColor = .clear
        table.intercellSpacing = .zero
        table.rowHeight = 30
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("outline"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.dataSource = table
        table.delegate = table
        table.target = table
        table.action = #selector(OutlineTable.openRow)
        scroll.documentView = table
        return scroll
    }
    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let table = scroll.documentView as? OutlineTable else { return }
        scroll.isHidden = !visible
        if visible { table.sync(self) } else { table.clear() }
    }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSScrollView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }
}
