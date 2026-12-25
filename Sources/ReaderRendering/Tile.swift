import AppKit
import ReaderCore

/// Transient status only. A native field creates observation contexts
/// whenever its tile joins a new document, even for a local cache hit.
final class MediaProgress: Flipped {
    private let text: String
    init(_ text: String, width: CGFloat, reserved: CGFloat) {
        self.text = text
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: reserved > 0 ? reserved : 30))
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityValue(text)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.secondaryLabelColor,
        ]
        let size = text.size(withAttributes: attributes)
        text.draw(at: NSPoint(x: floor(bounds.midX - size.width / 2), y: floor(bounds.midY - size.height / 2)),
                  withAttributes: attributes)
    }
}

// Keep native menu items available to keyboard and accessibility clients.
// Symbol lookup can wait until AppKit actually needs to present the menu.
class TableFormatPicker: ReadingAction, NSMenuDelegate {
    init(_ name: String) {
        super.init(name, {})
        setAccessibilityRole(.menuButton)
        menu = NSMenu(title: name)
        menu?.delegate = self
    }
    required init?(coder: NSCoder) { fatalError() }
    override var titleBounds: NSRect { bounds.insetBy(dx: 18, dy: 0) }
    override var accessory: String? { "doc.on.doc" }
    override func paint() {
        super.paint()
        drawSymbol("doc.on.doc", at: 11, size: 10)
        drawSymbol("chevron.down", at: bounds.maxX - 10, size: 9)
    }
    override func activate() {
        guard isEnabled, window?.isVisible == true else { return }
        menu?.popUp(positioning: nil, at: NSPoint(x: bounds.minX, y: bounds.maxY + 2), in: self)
    }
    override func accessibilityPerformShowMenu() -> Bool { accessibilityPerformPress() }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 125 && event.modifierFlags.intersection([.command, .control, .shift]).isEmpty {
            if !event.isARepeat { activate() }
        } else { super.keyDown(with: event) }
    }
    func menuNeedsUpdate(_ menu: NSMenu) {
        for item in menu.items where item.image == nil {
            if let icon = item.representedObject as? String {
                item.image = NSImage(systemSymbolName: icon, accessibilityDescription: nil)
            }
        }
    }
}

struct TableColumns {
    let block: Int
    let widths: [CGFloat]
    let extent: CGFloat
    let origins: [CGFloat]
    let stops: [NSTextTab]
    func index(at x: CGFloat) -> Int {
        var lower = 0
        var upper = origins.count
        while lower < upper {
            let mid = (lower + upper) / 2
            if origins[mid] <= x { lower = mid + 1 } else { upper = mid }
        }
        return max(0, lower - 1)
    }
    init(block: Int, grid: Grid, size: CGFloat, width: CGFloat) {
        self.block = block
        widths = Tile.columnWidths(grid, size: size, width: width)
        var x: CGFloat = 0
        var starts = [CGFloat]()
        var tabs = [NSTextTab]()
        for (i, width) in widths.enumerated() {
            starts.append(x)
            if i > 0 {
                let alignment = grid.align[i]
                let available = width - 24
                let stop = alignment == 2 ? x + available : alignment == 1 ? x + available / 2 : x
                let mode: NSTextAlignment = alignment == 2 ? .right : alignment == 1 ? .center : .left
                tabs.append(NSTextTab(textAlignment: mode, location: stop, options: [:]))
            }
            x += width
        }
        extent = x
        origins = starts
        stops = tabs
    }
}

/// Diagram images and fallback source labels have no text storage to decorate.
final class MediaHighlight: NSView {
    var current = false
    var selected = false
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func isAccessibilityElement() -> Bool { false }
    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 1.5, dy: 1.5), xRadius: 7, yRadius: 7)
        let color: NSColor = current ? .systemOrange : .systemYellow
        (selected ? NSColor.controlAccentColor : color).withAlphaComponent(selected ? 0.17 : 0.09).setFill()
        path.fill()
        color.setStroke()
        path.lineWidth = current ? 2.5 : 1.5
        path.stroke()
    }
}

final class Tile: Flipped {
    private var mediaBlock = false
    private(set) var mediaHighlight: MediaHighlight?
    private(set) var index: Int, piece: Piece
    weak var reader: ReadingView?
    var texts = [RunView]()
    weak var slide: Slide?
    override func scrollWheel(with event: NSEvent) {
        // The pointer may be over the fixed line number or the blank part
        // of a short line after panning.
        if let slide, codeWidth != nil, abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) {
            slide.scrollWheel(with: event)
        } else {
            super.scrollWheel(with: event)
        }
    }
    private weak var previous: ReadingAction?
    private weak var next: ReadingAction?
    private(set) var bandWidth: CGFloat = 0
    // Source and fenced code share one clip per block. Only the glyphs
    // move. The line numbers, background and header actions stay on the page.
    private(set) var codeWidth: CGFloat?
    static let sourceGutter: CGFloat = 66
    var codeTop: CGFloat { frame.minY + cursor - texts[0].frame.height }
    func mountCode(in band: Slide) {
        let run = texts[0]
        let origin = NSPoint(x: piece.block == -1 ? 70 - Self.sourceGutter : 14, y: codeTop)
        if run.frame.origin != origin { run.setFrameOrigin(origin) }
        if run.superview !== band.canvas { band.canvas.addSubview(run) }
        slide = band
    }
    private var wideColumns: TableColumns?
    private var richRow = false
    private var segments: TableSegments?
    private(set) var renderedColumns = 0..<0
    private var loadingSlots = Set<Int>()
    var pending: Int { loadingSlots.count }
    private var subscriptions = [Int: Resources.Subscription]()
    var cursor: CGFloat = 0
    var space: CGFloat = 0
    private var extras = [NSView]()
    private weak var embeddedButton: PictureControl?
    private(set) var inkContainer: Flipped?
    private var surface: NSView?
    private var accent: NSView?
    init(_ reader: ReadingView, _ index: Int) {
        self.reader = reader
        self.index = index
        piece = reader.model.pieces[index]
        super.init(frame: NSRect(x: 0, y: 0, width: reader.model.width, height: 2))
        configure(reader)
        if reader.highlightedSourceRow == piece.row { showSourceHighlight(true) }
    }
    func showSourceHighlight(_ visible: Bool) {
        guard piece.block == -1 else { return }
        if visible {
            if surface == nil { backing(.systemYellow.withAlphaComponent(0.26)) }
            surface?.frame = bounds
        } else {
            surface?.removeFromSuperview()
            surface = nil
        }
    }
    private func configure(_ reader: ReadingView) {
        let s = reader.style
        let w = frame.width
        let kind = piece.block == -1 ? Kind.code("") : reader.doc.blocks[piece.block].kind
        var inset: CGFloat = 0
        var right: CGFloat = 0
        var width = w
        space = piece.last ? 13 : 0
        switch kind {
        case .heading(let level):
            if piece.first { cursor = piece.block == 0 ? 4 : (level <= 2 ? 20 : 12) }
            space = piece.last ? 12 : 0
        case .list(let n):
            // Keep the normal step for shallow lists. Compress deeper
            // levels gradually so they remain distinct in a narrow column.
            let budget = w * 0.4 - 6
            let fixed = floor(budget * 0.55 / 24) * 24
            let desired = CGFloat(n - 1) * 24
            let extra = max(0, desired - fixed)
            inset = 6 + min(desired, fixed) + extra * (budget - fixed) / (budget - fixed + extra)
            space = 6
        case .rule:
            let rule = NSBox(frame: NSRect(x: 0, y: 12, width: w, height: 1))
            rule.boxType = .separator
            addSubview(rule)
            setFrameSize(NSSize(width: w, height: 26))
            return
        case .quote(let label):
            let color: NSColor = ["WARNING", "CAUTION"].contains(label) ? .systemOrange : s.green
            cursor = 9
            inset = 18
            right = 14
            space = 23
            backing(color.withAlphaComponent(0.075))
            let stripe = NSView(frame: NSRect(x: 0, y: 0, width: 3, height: 2))
            stripe.wantsLayer = true
            stripe.layer?.backgroundColor = color.cgColor
            accent = stripe
            addSubview(stripe)
        case .summary(let id):
            inset = 26
            cursor = 6
            let expanded = reader.expanded.contains(id)
            let toggle = ReadingAction("") { [weak self] in self?.reader?.toggle(id) }
            toggle.symbol = expanded ? "chevron.down" : "chevron.right"
            toggle.color = s.green
            toggle.frame = NSRect(x: 0, y: 5, width: 24, height: 24)
            toggle.toolTip = expanded ? s.label("折叠", "Collapse") : s.label("展开", "Expand")
            toggle.setAccessibilityLabel(toggle.toolTip)
            toggle.setAccessibilityExpanded(expanded)
            addSubview(toggle)
        case .table(let grid):
            // Match search, stacked cells and VoiceOver. The header is row 1.
            let rows = grid.rows.count
            let count = grid.widths.count
            let tableTitle: String
            if !piece.first {
                tableTitle = ""
            } else if s.language == .english {
                let height = rows == 1 ? "1 row" : "\(rows) rows"
                let width = count == 1 ? "1 column" : "\(count) columns"
                tableTitle = "TABLE  ·  \(height)  ×  \(width) (including header)"
            } else {
                tableTitle = s.label(
                    "表格  ·  \(rows) 行  ×  \(count) 列（含表头）",
                    "TABLE  ·  \(rows) rows  ×  \(count) columns (including header)")
            }
            if let col = piece.stackedColumn {
                if piece.row == 0 && col == 0 && piece.first {
                    tableHeader(tableTitle, rows: rows, columns: count, wide: false)
                }
                backing(piece.row == 0 ? s.green.withAlphaComponent(0.11) : piece.row % 2 == 1 ? s.tint : s.paper)
                if piece.first {
                    let title = s.label(
                        "第 \(piece.row + 1) 行 · 第 \(col + 1) 列", "Row \(piece.row + 1) · Column \(col + 1)")
                    label(title, x: 12, y: cursor + 4, width: w - 24)
                    cursor += 26
                }
                let t = run(piece.range, w - 24, grid.align[col])
                t.columns = [grid.rows[piece.row][col]]
                t.setFrameOrigin(NSPoint(x: 12, y: cursor))
                addSubview(t)
                cursor += t.frame.height
                space = piece.last ? 12 : 0
                finish()
                return
            }
            // Data rows have their own padding. Clip the row, not the text,
            // so AppKit can skip offscreen glyphs without cutting overhangs.
            if !piece.first { clipsToBounds = true }
            let columns = reader.columns(for: piece.block, grid: grid)
            if piece.first {
                tableHeader(tableTitle, rows: rows, columns: count, wide: columns.extent > w + 0.5)
            }
            backing(piece.first ? s.green.withAlphaComponent(0.11) : piece.row % 2 == 1 ? s.tint : s.paper)
            let widths = columns.widths
            var x: CGFloat = 0
            var h: CGFloat = 28
            let cells = grid.rows[piece.row]
            // Short columns share a single native run per row.
            // Complex cells keep independent wrapping and alignment.
            let compact = Self.compact(reader, piece, cells, widths)
            if compact {
                let t = RunView.acquire()
                t.columns = cells
                x = columns.extent
                prepareColumns(reader, columns, grid, cells.count)
                configureRow(t, reader, columns, grid, x: reader.horizontal[piece.block] ?? 0, width: w)
                texts.append(t)
                t.setFrameOrigin(NSPoint(x: 12, y: 7))
                h = max(h, t.frame.height + 14)
            } else if cells.count >= 32, cells.count == widths.count {
                var plan = TableSegments(reader, piece, cells, columns)
                h = plan.layout(reader, piece, grid, texts: &texts, parent: nil)
                segments = plan
                x = columns.extent
            } else {
                for (col, cell) in cells.enumerated() {
                    guard widths.indices.contains(col) else { break }
                    let t = run(cell, widths[col] - 24, grid.align[col])
                    t.setFrameOrigin(NSPoint(x: x + 12, y: 7))
                    x += widths[col]
                    h = max(h, t.frame.height + 14)
                }
            }
            if x > w + 0.5 && !piece.first {
                // The header's fixed actions and stacked cells keep independent
                // containers. Ordinary rows share the same horizontal geometry.
                bandWidth = x
                setFrameSize(NSSize(width: x, height: frame.height))
                for t in texts { addSubview(t) }
            } else {
                mount(width: max(x, w), height: h)
            }
            cursor += h
            finish()
            return
        case .code(let lang):
            if piece.block == -1 {
                space = 0
                inset = 70
                if piece.first { label(String(piece.row + 1), x: 0, y: 1, width: 56, align: .right) }
            } else {
                inset = 14
                right = 14
                backing(s.tint)
                if piece.first {
                    var title = lang.isEmpty ? "CODE" : lang.uppercased()
                    if reader.model.plainCode.contains(piece.block)
                        || (!lang.isEmpty && CodeLanguage(label: lang) == nil)
                    {
                        title += s.label(" · 未高亮", " · Plain")
                    }
                    if piece.softWrap && !s.wrap { title += s.label(" · 长行折行", " · Long line wrapped") }
                    header(
                        title, s.label("复制代码", "Copy code"),
                        second: s.wrap ? s.label("不折行", "No wrap") : s.label("折行", "Wrap"),
                        extra: { [weak self] in self?.reader?.onWrap?() })
                }
                if piece.last { space = 26 }
            }
            if !s.wrap { codeWidth = w }
            if !s.wrap && !piece.softWrap {
                let text = reader.model.text.substring(with: piece.range)
                let attributes: [NSAttributedString.Key: Any] = [.font: s.mono]
                var longest: CGFloat = 0
                var previous: Substring?
                for line in text.split(separator: "\n") {
                    if let previous, previous.utf8.elementsEqual(line.utf8) { continue }
                    longest = max(longest, (line as NSString).size(withAttributes: attributes).width)
                    previous = line
                }
                width = max(w, ceil(longest) + inset + right + 6)
                codeWidth = width
            }
        case .diagram(let code):
            mediaBlock = true
            header(
                "MERMAID", s.label("复制源码", "Copy source"), second: s.label("查看源码", "View source"),
                extra: { [weak self] in
                    guard let self else { return }
                    self.reader?.onShowSource?(self.piece.block)
                })
            #if LEAF_BENCH
                if MediaProbe.coreOnly {
                    extras.append(message("Mermaid"))
                    finish()
                    return
                }
            #endif
            media(code, diagram: true)
            finish()
            return
        case .formula(let tex):
            mediaBlock = true
            if let result = Resources.shared.formula(tex, s, true) {
                width = max(w, result.image.size.width + 12)
                inset = max(0, (width - result.image.size.width) / 2)
            } else {
                extras.append(formulaMessage([(tex, piece.range.location)]))
                finish()
                return
            }
        default: break
        }
        inset = min(inset, max(0, width - 100))
        var r = piece.range
        if r.length > 0 && reader.model.text.character(at: NSMaxRange(r) - 1) == 10 {
            r.length -= 1
            if r.length > 0 && reader.model.text.character(at: NSMaxRange(r) - 1) == 13 { r.length -= 1 }
        } else if piece.block == -1 && r.length > 0 && reader.model.text.character(at: NSMaxRange(r) - 1) == 13 {
            r.length -= 1
        }
        let available = max(32, width - inset - right)
        let t: RunView
        if let attached = texts.first {
            t = attached
            t.configure(reader, piece, r, available)
            t.setFrameOrigin(NSPoint(x: inset, y: cursor))
        } else {
            t = run(r, available)
            t.setFrameOrigin(NSPoint(x: inset, y: cursor))
        }
        cursor += t.frame.height
        reusableText = piece.block >= 0 && Self.plainContainer(kind)
        var failed = [(String, Int)]()
        for span in t.spans {
            switch span.style {
            case .math, .image: reusableText = false
            default: break
            }
            if case .image(let url) = span.style, NSLocationInRange(span.range.location, r) {
                media(url, diagram: false, imageWidth: reader.doc.htmlImageWidth(at: span.range.location))
            }
            if case .math(let tex) = span.style,
                NSLocationInRange(span.range.location, r),
                t.original.attribute(.attachment, at: span.range.location - r.location, effectiveRange: nil)
                    == nil
            {
                failed.append((tex, span.range.location))
            }
        }
        if !failed.isEmpty { extras.append(formulaMessage(failed)) }
        if width <= w {
            mountText(t, kind: kind)
            // A completed inline formula has no network callbacks or
            // controls. Only rebind identical expressions within this block.
            if case .paragraph = kind, !reusableText, extras.isEmpty,
                t.spans.contains(where: {
                    if case .math = $0.style { return true }
                    return false
                })
            {
                reusableText = true
            }
        }
        finish()
    }

    // TextKit may draw accents, italics and superscripts beyond the nominal
    // line box. Bound redraws to the measured ink, not the layout rectangle.
    // Keep the same coordinate system so hit testing and anchors do not move.
    private func mountText(_ run: RunView, kind: Kind) {
        if case .paragraph = kind, reusableText, !piece.first || !piece.last,
            run.spans.count >= 8, let manager = run.textLayoutManager
        {
            let host = inkContainer ?? Flipped()
            var extent = run.frame
            manager.enumerateTextLayoutFragments(from: manager.documentRange.location, options: []) { fragment in
                let origin = fragment.layoutFragmentFrame.origin
                let ink = fragment.renderingSurfaceBounds.offsetBy(
                    dx: run.frame.minX + origin.x, dy: run.frame.minY + origin.y)
                if !ink.isEmpty { extent = extent.union(ink) }
                return true
            }
            let frame = extent.integral
            if host.frame != frame {
                host.frame = frame
                host.setBoundsOrigin(frame.origin)
            }
            if inkContainer == nil {
                host.clipsToBounds = true
                host.setAccessibilityElement(false)
                addSubview(host)
                inkContainer = host
                host.addSubview(run)
            }
        } else {
            if run.superview !== self { addSubview(run) }
            inkContainer?.removeFromSuperview()
            inkContainer = nil
        }
    }
    required init?(coder: NSCoder) { fatalError() }
    static func compact(
        _ reader: ReadingView, _ piece: Piece, _ cells: [NSRange], _ widths: [CGFloat]
    ) -> Bool {
        let s = reader.style
        guard cells.count >= 2, cells.count == widths.count,
            Self.simpleSeparators(reader.model.text, piece.range, cells.count)
        else { return false }
        let spans = reader.doc.blocks[piece.block].visibleSpans(in: piece.range)
        if !spans.isEmpty {
            // Short styled cells in a wide grid can share tab stops. Fall back
            // to wrapping cells for attachments, raised text and tight columns.
            guard cells.count >= 32,
                spans.allSatisfy({ span in
                    switch span.style {
                    case .strong, .italic, .mono, .strike, .link: return true
                    default: return false
                    }
                })
            else { return false }
            return cells.enumerated().allSatisfy { col, cell in
                CGFloat(cell.length) * s.size <= widths[col] - 24
            }
        }
        return cells.enumerated().allSatisfy { col, cell in
            let available = widths[col] - 24
            if CGFloat(cell.length) * s.size <= available { return true }
            guard cell.length < 160 else { return false }
            let font = NSFont.systemFont(
                ofSize: s.size * 0.91, weight: piece.first ? .semibold : .regular)
            let value = reader.model.text.substring(with: cell) as NSString
            return ceil(value.size(withAttributes: [.font: font]).width) <= available
        }
    }
    private(set) var reusableText = false
    private static func plainContainer(_ kind: Kind) -> Bool {
        switch kind {
        case .list, .heading, .paragraph, .raw: return true
        default: return false
        }
    }
    func reuseText(at index: Int) -> Bool {
        guard reusableText, let reader, !reader.interacting else { return false }
        let next = reader.model.pieces[index]
        guard next.block >= 0 else { return false }
        let block = reader.doc.blocks[next.block]
        guard Self.plainContainer(block.kind) else { return false }
        let spans = block.visibleSpans(in: next.range)
        // Only scroll within one block. Restyling rebinds at the same index,
        // and end pieces may have different padding.
        if self.index != index, piece.block == next.block, !piece.first, !piece.last,
            !next.first, !next.last, texts.count == 1, texts[0].range == piece.range,
            texts[0].moveIdenticalText(to: next.range, spans: spans)
        {
            self.index = index
            piece = next
            return true
        }
        for span in spans {
            switch span.style {
            case .math, .image: return false
            default: break
            }
        }
        self.index = index
        piece = next
        cursor = 0
        configure(reader)
        return true
    }
    // Data rows have no header actions. Wide rows belong to a table's
    // horizontal scroller. Narrow rows share the page and can be completely
    // reconfigured across tables in the same document.
    var reusableRow: Bool {
        if segments != nil { return bandWidth > 0 && !piece.last }
        return !piece.first && texts.count == 1 && texts[0].columns.count > 1
            && (bandWidth > 0 || slide == nil)
    }
    // A style change keeps the same document, piece indices and folds.
    // Retain native surfaces only if their ownership and wrapping still match.
    func restyle() -> Bool {
        guard let reader, reader.model.pieces.indices.contains(index) else { return false }
        if reusableText {
            if frame.width != reader.model.width {
                setFrameSize(NSSize(width: reader.model.width, height: frame.height))
            }
            return reuseText(at: index)
        }
        if segments != nil { return restyleSegments(at: index) }
        guard !piece.first, texts.count == 1, texts[0].columns.count > 1,
            case .table(let grid) = reader.doc.blocks[piece.block].kind
        else { return false }
        let columns = reader.columns(for: piece.block, grid: grid)
        let wide = columns.extent > reader.model.width + 0.5
        guard wide ? bandWidth > 0 : slide == nil,
            Self.compact(reader, piece, texts[0].columns, columns.widths)
        else { return false }
        bandWidth = wide ? columns.extent : 0
        let width = wide ? columns.extent : reader.model.width
        if frame.width != width { setFrameSize(NSSize(width: width, height: frame.height)) }
        let run = texts[0]
        if run.frame.width != columns.extent - 20 {
            run.setFrameSize(NSSize(width: columns.extent - 20, height: run.frame.height))
        }
        prepareColumns(reader, columns, grid, run.columns.count)
        configureRow(
            run, reader, columns, grid, x: reader.horizontal[piece.block] ?? 0, width: reader.model.width,
            reusing: true)
        cursor = max(28, run.frame.height + 14)
        surface?.layer?.backgroundColor = (piece.row % 2 == 1 ? reader.style.tint : reader.style.paper).cgColor
        finish()
        return true
    }
    private func restyleSegments(at index: Int) -> Bool {
        guard let reader, bandWidth > 0, reader.model.pieces.indices.contains(index) else { return false }
        let next = reader.model.pieces[index]
        guard next.block == piece.block, !next.first, next.stackedColumn == nil,
            case .table(let grid) = reader.doc.blocks[piece.block].kind
        else { return false }
        let columns = reader.columns(for: next.block, grid: grid)
        let cells = grid.rows[next.row]
        guard columns.extent > reader.model.width + 0.5, cells.count == columns.widths.count,
            !Self.compact(reader, next, cells, columns.widths)
        else { return false }
        self.index = index
        piece = next
        bandWidth = columns.extent
        if frame.width != bandWidth { setFrameSize(NSSize(width: bandWidth, height: frame.height)) }
        var plan = TableSegments(reader, next, cells, columns)
        cursor = plan.layout(reader, next, grid, texts: &texts, parent: self)
        segments = plan
        space = next.last ? 13 : 0
        surface?.layer?.backgroundColor = (next.row % 2 == 1 ? reader.style.tint : reader.style.paper).cgColor
        finish()
        return true
    }
    func reuseRow(at index: Int) -> Bool {
        guard let reader, reusableRow, !reader.interacting else { return false }
        if segments != nil { return restyleSegments(at: index) }
        let next = reader.model.pieces[index]
        let sameTable = next.block == piece.block
        guard next.block >= 0, !next.first, next.stackedColumn == nil,
            sameTable || (bandWidth == 0 && slide == nil),
            case .table(let grid) = reader.doc.blocks[next.block].kind
        else { return false }
        let columns = reader.columns(for: next.block, grid: grid)
        guard sameTable || columns.extent <= reader.model.width + 0.5 else { return false }
        let cells = grid.rows[next.row]
        guard Self.compact(reader, next, cells, columns.widths) else { return false }
        let run = texts[0]
        self.index = index
        piece = next
        space = next.last ? 13 : 0
        run.columns = cells
        prepareColumns(reader, columns, grid, cells.count)
        configureRow(
            run, reader, columns, grid, x: reader.horizontal[next.block] ?? 0,
            width: reader.model.width, reusing: true)
        cursor = max(28, run.frame.height + 14)
        let s = reader.style
        surface?.layer?.backgroundColor = (next.row % 2 == 1 ? s.tint : s.paper).cgColor
        finish()
        return true
    }
    private func prepareColumns(_ reader: ReadingView, _ columns: TableColumns, _ grid: Grid, _ count: Int) {
        renderedColumns = 0..<0
        wideColumns = nil
        richRow = !reader.doc.blocks[piece.block].visibleSpans(in: piece.range).isEmpty
        // Only window simple data rows with a stable single-line height.
        if count >= 32, !piece.first, !grid.widths.contains(where: { $0 > 2048 }),
            reader.model.text.substring(with: piece.range).utf8.allSatisfy({
                $0 == 9 || (32...126).contains($0)
            })
        {
            wideColumns = columns
        }
    }
    /// The text container keeps its full width and uses absolute tab stops.
    /// Only the backing string moves. Store every cell's original document
    /// range for selection, search, copy and accessibility.
    private func configureRow(
        _ run: RunView, _ reader: ReadingView, _ columns: TableColumns, _ grid: Grid, x: CGFloat, width: CGFloat,
        reusing: Bool = false
    ) {
        let cells = run.columns
        var window = cells.indices
        if wideColumns != nil {
            let left = min(max(x, 0), max(0, columns.extent - width))
            let first = columns.index(at: left)
            let last = columns.index(at: left + width)
            if renderedColumns.contains(first), renderedColumns.contains(last) { return }
            // Stagger the buffer edges to avoid all rows laying out again on
            // the same trackpad event. A far jump always refreshes immediately.
            let pad = 3 + piece.row % 14
            let ahead = 20 + (piece.row * 7) % 19
            let near = renderedColumns.overlaps(first..<(last + 1))
            let before = near ? (first < renderedColumns.lowerBound ? ahead : 2) : pad
            let after = near ? (last >= renderedColumns.upperBound ? ahead : 2) : pad
            window = max(0, first - before)..<min(cells.count, last + 1 + after)
        }
        let initial = renderedColumns.isEmpty
        renderedColumns = window
        let start = window.lowerBound
        let last = window.upperBound - 1
        let range = NSUnionRange(cells[start], cells[last])
        run.stops = window.count == cells.count ? columns.stops : Array(columns.stops[start..<last])
        run.firstIndent = columns.origins[start]
        let alignment = grid.align[start]
        if alignment != 0 {
            let font = NSFont.systemFont(
                ofSize: reader.style.size * 0.91, weight: piece.first ? .semibold : .regular)
            let str = reader.model.text.substring(with: cells[start]) as NSString
            run.firstIndent +=
                max(0, columns.widths[start] - 24 - str.size(withAttributes: [.font: font]).width)
                * (alignment == 2 ? 1 : 0.5)
        }
        if richRow || !run.spans.isEmpty || (reusing && run.block != piece.block) {
            run.configure(reader, piece, range, columns.extent - 20, 0, keepColumns: true)
            run.isVerticallyResizable = wideColumns == nil
            if wideColumns != nil {
                let label = reader.style.label("表格，第", "Table, row ") + "\(piece.row+1) · "
                run.setAccessibilityLabel(label + reader.model.text.substring(with: piece.range))
            }
            return
        }
        if !initial {
            run.shiftColumns(reader, to: range)
            return
        }
        if reusing {
            run.isVerticallyResizable = wideColumns == nil
            run.replaceRow(reader, piece: piece, range: range)
            return
        }
        run.configure(reader, piece, range, columns.extent - 20, 0)
        if wideColumns != nil {
            run.isVerticallyResizable = false
            let label = reader.style.label("表格，第", "Table, row ") + "\(piece.row+1) · "
            run.setAccessibilityLabel(label + reader.model.text.substring(with: piece.range))
        }
    }
    func showColumns(in rect: NSRect) {
        if segments != nil, let reader, let parent = texts.first?.superview,
            case .table(let grid) = reader.doc.blocks[piece.block].kind
        {
            segments?.pan(reader, piece, grid, rect: rect, texts: &texts, parent: parent)
            return
        }
        guard let columns = wideColumns, let reader, let run = texts.first,
            case .table(let grid) = reader.doc.blocks[piece.block].kind
        else { return }
        configureRow(run, reader, columns, grid, x: rect.minX, width: rect.width)
    }
    private func backing(_ color: NSColor) {
        let backdrop = NSView()
        backdrop.wantsLayer = true
        backdrop.layer?.backgroundColor = color.cgColor
        backdrop.layer?.cornerRadius = piece.first && piece.last ? 7 : 0
        addSubview(backdrop, positioned: .below, relativeTo: nil)
        surface = backdrop
    }
    private func run(_ range: NSRange, _ width: CGFloat, _ align: Int? = nil) -> RunView {
        let t = RunView.acquire()
        t.configure(reader!, piece, range, width, align)
        texts.append(t)
        return t
    }
    // The snapshot puts one tab between adjacent cells. Any additional
    // tabs or line breaks require independent text containers.
    static func simpleSeparators(_ text: NSString, _ range: NSRange, _ count: Int) -> Bool {
        var separators = 0
        for byte in text.substring(with: range).utf8 {
            if byte == 10 || byte == 13 { return false }
            if byte == 9 { separators += 1 }
        }
        return separators == count - 1
    }
    static func columnWidths(_ grid: Grid, size: CGFloat, width: CGFloat) -> [CGFloat] {
        let widths = grid.widths.map { max(96, min(CGFloat($0) * size + 28, max(240, width * 0.63))) }
        let total = widths.reduce(0, +)
        guard total < width, !widths.isEmpty else { return widths }
        let extra = (width - total) / CGFloat(widths.count)
        return widths.map { $0 + extra }
    }
    private func mount(width: CGFloat, height: CGFloat) {
        // A row that fits needs neither a clip layer nor a separate scroll view.
        if width <= frame.width + 0.5 {
            for run in texts {
                run.setFrameOrigin(NSPoint(x: run.frame.minX, y: run.frame.minY + cursor))
                addSubview(run)
            }
            return
        }
        guard let reader else { return }
        let sc = Slide(
            reader, block: piece.block,
            frame: NSRect(x: 0, y: cursor, width: frame.width, height: height), width: width)
        for t in texts { sc.canvas.addSubview(t) }
        addSubview(sc)
        slide = sc
        if previous != nil {
            sc.onEdges = { [weak self] left, right in
                self?.previous?.isEnabled = left
                self?.next?.isEnabled = right
            }
            sc.updateEdges()
        }
    }
    private func label(
        _ title: String, x: CGFloat, y: CGFloat, width: CGFloat, align: NSTextAlignment = .left,
        compact: String? = nil
    ) {
        let f = ReadingLabel(title, font: ReadingLabel.captionFont,
                             color: .secondaryLabelColor, truncation: .byTruncatingTail)
        f.alignment = align
        if let compact, f.frame.width > width {
            f.update(compact)
            f.toolTip = title
            f.setAccessibilityLabel(title)
        }
        f.frame = NSRect(x: x, y: y, width: width, height: 19)
        addSubview(f)
    }
    private func columnButton(_ forward: Bool, right: CGFloat) -> ReadingAction {
        let button = ReadingAction("") { [weak self] in self?.slide?.pageAcross(forward: forward) }
        let title =
            forward
            ? reader?.style.label("向右查看表格", "Scroll table right")
            : reader?.style.label("向左查看表格", "Scroll table left")
        button.symbol = forward ? "chevron.right" : "chevron.left"
        button.color = reader?.style.green ?? .controlAccentColor
        button.setAccessibilityLabel(title)
        button.toolTip = (title ?? "") + (forward ? "  ⌥→" : "  ⌥←")
        button.frame = NSRect(x: frame.width - right - 26, y: 5, width: 26, height: 24)
        addSubview(button)
        return button
    }
    private func header(_ title: String, _ copy: String, second: String, extra: @escaping () -> Void) {
        let copyButton = ReadingAction(copy) { [weak self] in
            guard let self, let reader = self.reader else { return }
            let block = reader.doc.blocks[self.piece.block]
            reader.copyRange(block.range, as: self.mediaBlock ? .diagram : .code)
        }
        let actions = [ReadingAction(second, extra), copyButton]
        let available = frame.width - 22
        let total = actions.reduce(CGFloat(12)) { $0 + $1.frame.width + 6 }
        let separate = available - total < 70
        label(title, x: 12, y: 10, width: separate ? available : available - total - 12)
        var x = separate ? 12 : frame.width - 10 - total
        var y: CGFloat = separate ? 30 : 5
        for action in actions {
            action.color = reader?.style.green ?? .controlAccentColor
            let width = min(action.frame.width + 6, available)
            if x + width > frame.width - 10 {
                x = 12
                y += 28
            }
            action.frame = NSRect(x: x, y: y, width: width, height: 24)
            addSubview(action)
            x += width + 12
        }
        cursor = y + 31
    }
    private func tableHeader(_ title: String, rows: Int, columns: Int, wide: Bool) {
        guard let style = reader?.style else { return }
        let picker = TableFormatPicker(style.label("复制表格", "Copy table"))
        picker.color = style.green
        picker.toolTip = style.label("选择整张表格的复制格式", "Choose a format for the entire table")
        let options: [(String, String, Selector)] = [
            (style.label("复制为电子表格（TSV）", "Copy for spreadsheets (TSV)"), "tablecells", #selector(copySpreadsheet)),
            (style.label("复制为 Markdown 表格", "Copy as Markdown table"), "text.alignleft", #selector(copyMarkdown)),
        ]
        for (label, icon, action) in options {
            let item = NSMenuItem(title: label, action: action, keyEquivalent: "")
            item.representedObject = icon
            item.target = self
            picker.menu?.addItem(item)
        }
        let width = min(max(0, frame.width - 16), max(style.chinese ? 94 : 108, picker.frame.width + 34))
        picker.frame = NSRect(x: frame.width - width - 8, y: 5, width: width, height: 26)
        addSubview(picker)
        var right = width + 14
        if wide && frame.width - right > 120 {
            next = columnButton(true, right: right)
            previous = columnButton(false, right: right + 28)
            right += 64
        }
        let available = max(0, frame.width - right - 14)
        let short = style.language == .english
            ? "\(rows) \(rows == 1 ? "row" : "rows") × \(columns) \(columns == 1 ? "col" : "cols")"
            : style.label("\(rows) 行 × \(columns) 列", "\(rows) rows × \(columns) cols")
        let compact = short.size(withAttributes: [.font: ReadingLabel.captionFont]).width <= available
            ? short : "\(rows) × \(columns)"
        label(title, x: 12, y: 10, width: available, compact: compact)
        cursor = 36
    }
    @objc private func copySpreadsheet() {
        guard let reader else { return }
        reader.copyRange(reader.doc.blocks[piece.block].range, as: .spreadsheet)
    }
    @objc private func copyMarkdown() {
        guard let reader, case .table(let grid) = reader.doc.blocks[piece.block].kind else { return }
        reader.copyTable(grid)
    }
    private func formulaMessage(_ items: [(String, Int)]) -> SourceNotice {
        let style = reader!.style
        let (first, location) = items[0]
        let multiple = items.count > 1
        // Bound the combined TextKit layout too. Many individually small
        // formulas can otherwise be much more costly than one oversized one.
        let compact = multiple && items.reduce(0, { $0 + $1.0.utf8.count + 1 }) >= Resources.formulaLimit
        let limit = compact ? 240 : Resources.formulaLimit
        let truncated = items.contains { $0.0.utf8.count >= limit }
        var excerpt = "", starts = [Int]()
        for (tex, _) in items {
            if !starts.isEmpty { excerpt += "\n" }
            starts.append(excerpt.utf16.count)
            excerpt += Resources.formulaText(tex, limit: limit).trimmingCharacters(in: .newlines)
        }
        let title: String
        if multiple {
            title = style.label("\(items.count) 个公式无法排版", "Couldn’t render \(items.count) formulas")
                + (truncated ? style.label("，仅显示节选", ". Excerpts only.") : "")
        } else if truncated {
            title = style.label("公式过长，仅显示开头", "Formula too long. Showing the start.")
        } else if Resources.excessiveGroups(first) {
            title = style.label("公式超出排版上限", "Formula exceeds layout limits")
        } else {
            title = style.label("无法排版此公式", "Couldn’t render formula")
        }
        let source = ReadingAction(truncated ? style.label("查看完整源码", "View full source")
                                            : style.label("查看源码", "View source")) { [weak self] in
            self?.reader?.onShowFormula?(location)
        }
        let copy = ReadingAction(multiple ? style.label("复制这 \(items.count) 个公式", "Copy \(items.count) formulas") : style.label("复制 TeX", "Copy TeX")) {
            [weak self] in
            self?.reader?.copyFormulas(items.map { $0.0 })
        }
        if multiple {
            source.toolTip = style.label("定位到第一个未排版的公式", "Go to the first unrendered formula")
            source.setAccessibilityHelp(source.toolTip)
        }
        return notice(title, text: excerpt, limit: multiple ? 220 : 500, actions: [source, copy],
                      starts: multiple ? starts : [])
    }

    private func notice(_ title: String, text: String, limit: CGFloat,
                        actions: [ReadingAction], starts: [Int] = []) -> SourceNotice {
        let key = piece.range.location
        let box = SourceNotice(title, preview: message(text, starts: starts), style: reader!.style, actions: actions, starts: starts)
        box.configureExpansion(limit: limit, expanded: reader!.expandedPreviews.contains(key), style: reader!.style) {
            [weak self, weak box] expanded in
            guard let self, let reader = self.reader, let box, box.superview === self else { return }
            if expanded { reader.expandedPreviews.insert(key) }
            else { reader.expandedPreviews.remove(key) }
            reader.navigated()
            let y = box.convert(box.bounds, to: reader.page).minY
            self.finish()
            reader.resized(self)
            if !expanded && y < reader.viewport.minY { reader.move(max(0, y - 12)) }
        }
        return box
    }

    private func message(_ text: String, starts: [Int] = []) -> NSTextView {
        let width = max(1, frame.width - 24 - (starts.isEmpty ? 0 : 22))
        let label = NSTextView(usingTextLayoutManager: true)
        label.isRichText = false
        label.isEditable = false
        label.isSelectable = true
        label.enabledTextCheckingTypes = 0
        label.drawsBackground = false
        label.textContainerInset = NSSize(width: 0, height: 4)
        label.textContainer?.lineFragmentPadding = 0
        label.isVerticallyResizable = false
        label.setFrameSize(NSSize(width: width, height: 30))
        label.textContainer?.size = NSSize(width: width, height: .greatestFiniteMagnitude)
        label.font = reader?.style.mono
        label.textColor = reader?.style.ink
        label.string = text
        if let manager = label.textLayoutManager {
            manager.ensureLayout(for: manager.documentRange)
            let height = ceil(manager.usageBoundsForTextContainer.height) + 8
            label.setFrameSize(NSSize(width: width, height: max(30, height)))
        }
        return label
    }
    // Reuse the same downsample while a window moves a few points. Round
    // up only for decoding. The button still fits the exact available width.
    static func thumbnailWidth(_ width: CGFloat) -> CGFloat {
        min(2400, max(240, ceil(width / 32) * 32))
    }
    private func imageNotice(_ issue: MediaIssue, value: String, index: Int, owner: ReadingView, imageWidth: Int?) -> NSView {
        let s = owner.style
        let url = value.utf8.count <= 16384 ? Paths.resolve(value, relativeTo: owner.doc.source.url) : nil
        // Do not display query strings or credentials for external resources.
        let name = url?.isFileURL == true ? url?.lastPathComponent : url?.host
        let label = name.map { String($0.unicodeScalars.prefix(240)).components(separatedBy: .controlCharacters).joined() }
        let source = ReadingAction(s.label("查看源码", "View source")) { [weak self] in
            guard let self else { return }
            self.reader?.onShowSource?(self.piece.block)
        }
        let retry = ReadingAction(s.label("重试", "Retry")) { [weak self] in
            self?.media(value, diagram: false, retry: true, slot: index, imageWidth: imageWidth)
        }
        let actions: [ReadingAction]
        switch issue {
        case .remoteOff:
            actions = [ReadingAction(s.label("加载本篇外链图片", "Load remote images")) { [weak self] in self?.reader?.onRemote?() }]
        case .local(.permission):
            actions = [ReadingAction(s.label("允许访问文件夹…", "Allow folder access…")) { [weak self] in self?.reader?.onGrant?() }, retry]
        case .local(.unsupported):
            if let url, url.isFileURL, url.pathExtension.lowercased() == "svg" {
                actions = [source, ReadingAction(s.label("在访达中显示", "Show in Finder")) { [weak self] in
                    self?.reader?.onRevealImage?(url)
                }]
            } else { actions = [source] }
        case .invalid: actions = [source]
        default: actions = [source, retry]
        }
        return ImageNotice(issue: issue, name: label, style: s, width: frame.width, actions: actions)
    }

    private func media(_ value: String, diagram: Bool, retry: Bool = false, slot: Int? = nil, imageWidth: Int? = nil) {
        guard let reader else { return }
        let s = reader.style
        let index = slot ?? extras.count
        if slot == nil {
            let title = s.label("正在加载…", "Loading…")
            extras.append(MediaProgress(title, width: frame.width, reserved: piece.pictureSpace))
        }
        guard loadingSlots.insert(index).inserted else { return }
        subscriptions[index]?.cancel()
        if retry, let notice = extras[index] as? SourceNotice { notice.retrying(s) }
        if retry, let notice = extras[index] as? ImageNotice {
            for case let button as ReadingAction in notice.subviews { button.isEnabled = false }
            notice.retrying(s)
        }
        subscriptions[index] = Resources.shared.requestResult(
            value, document: reader.doc, style: s,
            width: diagram ? frame.width : Self.thumbnailWidth(frame.width), diagram: diagram,
            scale: reader.window?.backingScaleFactor ?? 1, retry: retry
        ) { [weak self] result in
            guard let self, let reader = self.reader else { return }
            self.loadingSlots.remove(index)
            self.extras[index].removeFromSuperview()
            switch result {
            case .success(let bitmap):
                let image = bitmap.image
                let b = PictureControl(image) { [weak self] in
                    guard let self, let owner = self.reader else { return }
                    guard let present = owner.onImage else { return }
                    let preview = ImagePreview(bitmap)
                    preview.load(value, owner: owner, diagram: diagram)
                    present(preview)
                }
                let available = min(self.frame.width, imageWidth.map { CGFloat($0) } ?? self.frame.width)
                let scale = min(1, available / image.size.width, 720 / image.size.height)
                b.setFrameSize(NSSize(width: image.size.width * scale, height: image.size.height * scale))
                b.setAccessibilityLabel(
                    diagram ? "Mermaid " + String(value.prefix(100)) : s.label("放大图片", "Zoom image"))
                if !diagram { self.placePicture(b, image: image, reader: reader) }
                self.extras[index] = b
            case .failure(let issue) where !diagram:
                self.extras[index] = self.imageNotice(issue, value: value, index: index, owner: reader, imageWidth: imageWidth)
            case .failure(let issue):
                let reason: DiagramIssue
                if case .diagram(let problem) = issue { reason = problem } else { reason = .service }
                var actions = [ReadingAction]()
                if reason.canRetry {
                    actions.append(ReadingAction(s.label("重试", "Retry")) { [weak self] in
                        self?.media(value, diagram: true, retry: true, slot: index)
                    })
                }
                let preview = Self.diagramPreview(value)
                let title = reason.title(s) + (preview.truncated ? s.label(" · 仅显示开头", " · Excerpt only") : "")
                self.extras[index] = self.notice(title, text: preview.text, limit: 220, actions: actions)
            }
            self.finish()
            reader.resized(self)
        }
    }
    static func diagramPreview(_ value: String) -> (text: String, truncated: Bool) {
        // Keep status text out of the user's selectable Mermaid source.
        let scalars = value.unicodeScalars
        var lines = 1, end = scalars.startIndex
        for scalar in scalars.prefix(768) {
            if scalar == "\n" { lines += 1 }
            scalars.formIndex(after: &end)
            if lines > 12 { break }
        }
        return (String(scalars[..<end]).trimmingCharacters(in: .newlines), end != scalars.endIndex)
    }
    private func placePicture(_ button: PictureControl, image: NSImage, reader: ReadingView) {
        guard texts.count == 1, let run = texts.first, !run.isCell, slide == nil, piece.block >= 0 else { return }
        switch reader.doc.blocks[piece.block].kind {
        case .paragraph, .raw, .list, .quote: break
        default: return
        }
        let pictures = run.spans.filter {
            if case .image = $0.style { return NSLocationInRange($0.range.location, run.range) }
            return false
        }
        guard pictures.count == 1, let label = pictures.first?.range, label.length > 0,
            label.length <= 160, NSIntersectionRange(label, run.range) == label,
            !run.spans.contains(where: {
                if case .link = $0.style { return NSIntersectionRange($0.range, label).length > 0 }
                return false
            }) else { return }
        let text = reader.model.text
        let name = text.substring(with: label)
        let title = reader.style.label("放大图片", "Zoom image") + " · " + name
        button.setAccessibilityLabel(title)
        button.toolTip = title
        if run.range == label {
            // A generated filename helps when the file is missing. Once
            // loaded, keep it in copy, VoiceOver and the tooltip only.
            if reader.doc.isImageFilename(label) && piece.first && piece.last {
                cursor -= run.frame.height
                run.isHidden = true
                mediaBlock = true
            }
            return
        }
        let size = image.size
        guard size.height > 0, size.width > 0, size.height <= 36, size.width <= 144,
            size.width <= run.frame.width / 2, !name.contains("\n"),
            text.rangeOfComposedCharacterSequences(for: label) == label else { return }
        let scale = min(1, (reader.style.size * 1.15) / size.height)
        let box = NSSize(width: size.width * scale, height: size.height * scale)
        let old = run.frame.height
        run.embedIcon(image, size: box, at: label, reader: reader)
        cursor += run.frame.height - old
        // TextKit draws the pixels. Keep the zoom action above the
        // attachment without painting the bitmap or a second row twice.
        button.isInline = true
        embeddedButton = button
    }
    private func finish() {
        var y = cursor
        for view in extras {
            if view === embeddedButton, let run = texts.first, let label = run.inlineImage {
                view.frame = run.rect(at: label.location).offsetBy(dx: run.frame.minX, dy: run.frame.minY)
                addSubview(view, positioned: .above, relativeTo: nil)
                continue
            }
            y += 7
            view.setFrameOrigin(NSPoint(x: (frame.width - view.frame.width) / 2, y: y))
            if view.superview == nil { addSubview(view) }
            y += view.frame.height
        }
        // A stacked cell interrupts the wide rows. The preceding row may
        // need to host the only scrollbar while the rest is offscreen.
        if bandWidth > 0 || (slide != nil && codeWidth == nil), let reader,
            piece.last || (reader.model.pieces.indices.contains(index + 1)
                && reader.model.pieces[index + 1].stackedColumn != nil)
        {
            space = max(space, HorizontalControl.trackHeight)
        }
        let height = max(2, ceil(y + space))
        if frame.height != height { setFrameSize(NSSize(width: frame.width, height: height)) }
        let h = frame.height - (piece.last ? 12 : 0)
        surface?.frame = NSRect(x: 0, y: 0, width: frame.width, height: max(0, h))
        accent?.frame = NSRect(x: 0, y: 0, width: 3, height: max(0, h))
        if mediaBlock { decorateMedia() }
    }
    private func decorateMedia() {
        guard let reader else { return }
        let hits = reader.matches
        let i = hits.floorIndex(NSMaxRange(piece.range) - 1) { $0.location }
        let selected = NSIntersectionRange(reader.selection, piece.range).length > 0
        let matched = hits.indices.contains(i) && NSIntersectionRange(hits[i], piece.range).length > 0
        guard matched || (selected && texts.first?.isHidden == true) else {
            mediaHighlight?.removeFromSuperview()
            mediaHighlight = nil
            return
        }
        let mark = mediaHighlight ?? MediaHighlight()
        mark.current = matched && reader.current == i
        mark.selected = selected
        mark.frame = NSRect(x: 0, y: 0, width: bounds.width, height: max(0, bounds.height - space))
        if subviews.last !== mark { addSubview(mark, positioned: .above, relativeTo: nil) }
        mediaHighlight = mark
        mark.needsDisplay = true
    }
    func offset(_ pos: Int) -> CGFloat {
        guard let text = texts.first(where: { NSLocationInRange(pos, $0.range) }) else { return 0 }
        if piece.range.location == pos { return 0 }
        return text.convert(text.rect(at: pos), to: self).minY
    }
    func prepareReveal(_ pos: Int) {
        if let segments, let slide, !texts.contains(where: { NSLocationInRange(pos, $0.range) }) {
            slide.reveal(segments.center(for: pos))
        }
    }
    func reveal(_ pos: Int, flash: Bool) {
        prepareReveal(pos)
        if let columns = wideColumns, let slide, let run = texts.first, !NSLocationInRange(pos, run.range) {
            let index = run.columns.floorIndex(pos) { $0.location }
            slide.reveal(columns.origins[index] + columns.widths[index] * 0.5)
        }
        // Source rows omit the line terminator from the text storage. A
        // blank row still has a unique offset, including the final EOF row.
        if piece.block == -1, let line = texts.first, line.range == NSRange(location: pos, length: 0) {
            slide?.reveal(0)
            if flash { line.indicate(pos) }
            return
        }
        guard let text = texts.first(where: { NSLocationInRange(pos, $0.range) }) else { return }
        let rect = text.rect(at: pos)
        if let slide, let canvas = slide.documentView {
            let x = text.convert(rect, to: canvas).minX
            if x < slide.bounds.minX || x > slide.bounds.maxX - 24 {
                slide.reveal(x)
            }
        }
        if flash { text.indicate(pos) }
    }
    func detach() {
        if bandWidth == 0 && codeWidth == nil { slide?.owner = nil }
        slide = nil
        for subscription in subscriptions.values { subscription.cancel() }
        subscriptions.removeAll()
        loadingSlots.removeAll()
        reader = nil
        removeFromSuperview()
        for text in texts { text.recycle() }
        texts.removeAll()
    }
    func updateSelection(onlySelection: Bool = false) {
        if let reader {
            if mediaBlock { decorateMedia() }
            for text in texts { text.decorate(reader, onlySelection: onlySelection) }
        }
    }
    #if LEAF_BENCH
        var extraCount: Int { extras.count }
        var diagramReady: Bool { extras.contains { $0 is PictureControl } }
        var formulaReady: Bool {
            texts.contains { run in
                var found = false
                run.original.enumerateAttribute(
                    .attachment, in: NSRange(location: 0, length: run.original.length)
                ) { a, _, stop in
                    if a != nil {
                        found = true
                        stop.pointee = true
                    }
                }
                return found
            }
        }
    #endif
}
