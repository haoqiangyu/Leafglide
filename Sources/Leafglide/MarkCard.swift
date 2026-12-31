import ReaderMarks
import ReaderRendering
import SwiftUI

final class NoteDraft: ObservableObject, Identifiable {
    var previous: ReadingMark?
    var mark: ReadingMark
    var id: UUID { mark.id }
    @Published var text: String
    var edited: Bool { text != (previous?.note ?? "") }
    var valid: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    init(_ mark: ReadingMark) {
        self.mark = mark
        previous = mark.note == nil ? nil : mark
        text = mark.note ?? ""
    }
}

extension Desk {
    func windowShouldClose(_ sender: NSWindow) -> Bool { marks.mayClose(nil) }
    func windowWillReturnUndoManager(_ window: NSWindow) -> UndoManager? { markUndo }
}

extension MarkController {
    func mayClose(_ url: URL?) -> Bool {
        for draft in Array(drafts.values) where draft.edited && (url == nil || draft.mark.path == url?.path) {
            let alert = NSAlert()
            alert.messageText = L("保存批注草稿？", "Save note draft?")
            alert.informativeText = String(draft.text.prefix(160))
            alert.addButton(withTitle: L("保存", "Save")).isEnabled = draft.valid
            alert.addButton(withTitle: L("放弃", "Discard"))
            alert.addButton(withTitle: L("取消", "Cancel"))
            switch alert.runModal() {
            case .alertFirstButtonReturn: if !save(draft) { return false }
            case .alertSecondButtonReturn: drafts[draft.id] = nil
            default: return false
            }
        }
        return true
    }

    @discardableResult func save(_ draft: NoteDraft) -> Bool {
        guard draft.valid else { return false }
        var mark = draft.mark
        mark.note = draft.text.trimmingCharacters(in: .whitespacesAndNewlines)
        mark.updated = Date()
        return replace(draft.previous, with: mark)
    }

    func dismissCard() {
        notePreview?.removeFromSuperview()
        notePreview = nil
        popover?.close()
    }

    func preview(_ values: [ReadingMark], in rail: MarkRail, at rect: NSRect) {
        guard let desk, let window = desk.window, rail.window === window,
              let first = values.first else { return }
        dismissCard()
        let area = rail.bounds.insetBy(dx: 10, dy: 10)
        let gap: CGFloat = 18
        let room = floor(max(rect.minY - area.minY, area.maxY - rect.maxY) - gap)
        // Constrain the scrollable content before measuring the card. Leave
        // the title, quote and controls readable even in a very short pane.
        let root = MarkCard(owner: self, items: values, missing: false, draft: NoteDraft(first), editing: false,
                            compact: room < 188)
            .frame(maxHeight: max(132, room))
            .tint(desk.library.tint)
            .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(.primary.opacity(0.12)))
        let card = NotePreview(rootView: AnyView(root))
        card.owner = self
        card.anchor = rect
        let size = card.fittingSize
        let p = rect
        // Pick the side with more room from the text hit, not from the
        // current card height. A shorter detail stays on the list's side.
        let below = NSRect(x: p.midX - size.width / 2, y: p.maxY + gap, width: size.width, height: size.height)
        let above = NSRect(x: p.midX - size.width / 2, y: p.minY - size.height - gap, width: size.width, height: size.height)
        let preferAbove = p.midY > area.midY
        let candidates = [
            preferAbove ? above : below,
            preferAbove ? below : above,
            NSRect(x: p.maxX + gap, y: p.midY - size.height / 2, width: size.width, height: size.height),
            NSRect(x: p.minX - gap - size.width, y: p.midY - size.height / 2, width: size.width, height: size.height)
        ]
        let frames = candidates.map { box in
            NSRect(x: max(area.minX, min(box.minX, area.maxX - size.width)),
                   y: max(area.minY, min(box.minY, area.maxY - size.height)),
                   width: size.width, height: size.height)
        }
        let frame = frames.first { !$0.intersects(card.exclusion) } ?? frames[0]
        card.frame = frame.integral
        card.wantsLayer = true
        let shadow = NSShadow()
        shadow.shadowBlurRadius = 10
        shadow.shadowOffset = NSSize(width: 0, height: -3)
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.22)
        card.shadow = shadow
        rail.addSubview(card, positioned: .above, relativeTo: nil)
        notePreview = card
        rail.notePreview = card
    }

    // A row belongs to the original text hit, even when the list is
    // scrolled or the new card has a different height.
    fileprivate func showDetail(_ mark: ReadingMark, editing: Bool = false) {
        if let card = notePreview as? NotePreview, let rail = card.superview as? MarkRail {
            if editing {
                present([mark], editing: true, view: rail, rect: card.anchor)
            } else {
                preview([mark], in: rail, at: card.anchor)
            }
        } else if let popup = popover, popup.isShown, let controller = cardController([mark], editing: editing) {
            // The margin and context menu use a native popover. Keep
            // its positioning view and rect while changing the content.
            popup.contentViewController = controller
        }
    }

    private func cardController(_ values: [ReadingMark], editing: Bool, missing: Bool = false) -> NSViewController? {
        guard let desk, let first = values.first else { return nil }
        let root = MarkCard(owner: self, items: values, missing: missing,
                            draft: drafts[first.id] ?? NoteDraft(first), editing: editing)
            .tint(desk.library.tint)
        let vc = NSHostingController(rootView: root)
        vc.sizingOptions = [.preferredContentSize]
        return vc
    }

    func present(_ values: [ReadingMark], editing: Bool = false, missing: Bool = false,
                 view: NSView? = nil, rect: NSRect? = nil) {
        guard let desk, let host = desk.window?.contentView,
              let controller = cardController(values, editing: editing, missing: missing) else { return }
        dismissCard()
        let popup = NSPopover()
        popup.behavior = .transient
        popup.delegate = self
        popup.animates = !editing && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        popup.contentViewController = controller
        popover = popup
        let position: NSRect
        if let view, let rect, view.window === desk.window { position = view.convert(rect, to: host) }
        else {
            let x = min(host.bounds.width - 32, (desk.sidebarVisible ? desk.sidebarWidth : 0) + 32)
            position = NSRect(x: x, y: host.bounds.midY, width: 2, height: 2)
        }
        let below: NSRectEdge = host.isFlipped ? .maxY : .minY
        let edge: NSRectEdge = view != nil && editing ? below : (position.midX < host.bounds.midX ? .maxX : .minX)
        popup.show(relativeTo: position, of: host, preferredEdge: edge)
    }
}

/// Read-only cards live in the reader's window. The dismissing click
/// continues to its original target, including a slow double click.
private final class NotePreview: NSHostingView<AnyView> {
    private var monitor: Any?
    weak var owner: MarkController?
    var anchor: NSRect = .zero
    var exclusion: NSRect { anchor.insetBy(dx: -12, dy: -12) }

    override func hitTest(_ point: NSPoint) -> NSView? {
        exclusion.contains(point) ? nil : super.hitTest(point)
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
        let center = NotificationCenter.default
        for name in [NSWindow.didResignKeyNotification, NSWindow.didResizeNotification, NSWindow.willCloseNotification] {
            center.removeObserver(self, name: name, object: window)
            if let newWindow { center.addObserver(self, selector: #selector(dismiss), name: name, object: newWindow) }
        }
        super.viewWillMove(toWindow: newWindow)
        guard newWindow != nil else {
            if owner?.notePreview === self { owner?.notePreview = nil }
            return
        }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel, .keyDown]) { [weak self] event in
            guard let self else { return event }
            if event.type == .keyDown {
                if event.keyCode == 53 { self.removeFromSuperview(); return nil }
            } else if event.window !== self.window || !self.bounds.contains(self.convert(event.locationInWindow, from: nil)) {
                self.removeFromSuperview()
            }
            return event
        }
    }

    @objc private func dismiss(_ notification: Notification) { removeFromSuperview() }
}

extension MarkController: NSPopoverDelegate {
    func popoverDidShow(_ notification: Notification) {
        guard let popup = notification.object as? NSPopover, popup === popover,
              let window = popup.contentViewController?.view.window,
              let editor = window.initialFirstResponder as? NoteTextView, editor.window === window else { return }
        editor.focusForEditing()
    }

    func popoverDidClose(_ notification: Notification) {
        if let closed = notification.object as? NSPopover, closed === popover { popover = nil }
    }
}

/// Only the note field changes Return handling. The input manager gets
/// the whole event when a composition is active, including its commit key.
private final class NoteTextView: NSTextView {
    var changed: ((String) -> Void)?
    var save: (() -> Void)?

    override func didChangeText() {
        super.didChangeText()
        changed?(string)
    }

    override func keyDown(with event: NSEvent) {
        let modifiers = event.modifierFlags.intersection([.shift, .control, .option, .command])
        guard (event.keyCode == 36 || event.keyCode == 76), !hasMarkedText(),
              modifiers.isEmpty || modifiers == .shift || modifiers == .command else {
            super.keyDown(with: event)
            return
        }
        if modifiers == .shift { insertNewline(nil) }
        else if !event.isARepeat { save?() }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window else { return }
        window.initialFirstResponder = self
        // Editing an existing detail inserts the field after didShow.
        DispatchQueue.main.async { [weak self, weak window] in
            guard let self, let window, self.window === window else { return }
            self.focusForEditing()
        }
    }

    func focusForEditing() {
        guard let window else { return }
        // A transient popover can have a local first responder while
        // keystrokes still go to the reader's window.
        if window.isVisible && !window.isKeyWindow && window.canBecomeKey { window.makeKey() }
        if window.firstResponder !== self { window.makeFirstResponder(self) }
        guard window.firstResponder === self else { return }
        scrollRangeToVisible(selectedRange())
        updateInsertionPointStateAndRestartTimer(true)
    }
}

private struct NoteEditor: NSViewRepresentable {
    let owner: MarkController
    let draft: NoteDraft

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        let editor = NoteTextView(frame: scroll.contentView.bounds)
        editor.isRichText = false
        editor.importsGraphics = false
        editor.allowsUndo = true
        editor.font = .preferredFont(forTextStyle: .body)
        editor.textColor = .labelColor
        editor.drawsBackground = false
        editor.isVerticallyResizable = true
        editor.isHorizontallyResizable = false
        editor.autoresizingMask = [.width]
        editor.textContainer?.widthTracksTextView = true
        editor.textContainer?.containerSize = NSSize(width: scroll.contentSize.width, height: CGFloat.greatestFiniteMagnitude)
        editor.setAccessibilityLabel(L("批注", "Note"))
        editor.string = draft.text
        editor.setSelectedRange(NSRange(location: (draft.text as NSString).length, length: 0))
        editor.changed = { [weak owner, weak draft] text in
            guard let draft, draft.text != text else { return }
            draft.text = text
            owner?.drafts[draft.id] = draft.edited ? draft : nil
        }
        editor.save = { [weak owner, weak draft] in
            guard let draft, draft.valid else { return }
            owner?.save(draft)
        }
        scroll.documentView = editor
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let editor = scroll.documentView as? NoteTextView, !editor.hasMarkedText(),
              editor.string != draft.text else { return }
        editor.string = draft.text
    }
}

private struct MarkCard: View {
    let owner: MarkController
    let items: [ReadingMark]
    let missing: Bool
    @ObservedObject var draft: NoteDraft
    @State var editing: Bool
    var compact = false
    private var value: ReadingMark { draft.mark }

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 7 : 12) {
            HStack {
                Label(missing ? L("待定位", "Unlinked") :
                        items.count > 1 ? L("标记", "Marks") :
                        editing || value.note != nil ? L("批注", "Note") : L("书签", "Bookmark"),
                      systemImage: missing ? "link.badge.plus" : editing || value.note != nil ? "text.bubble" : "bookmark.fill")
                    .font(.headline)
                Spacer()
                Button { owner.dismissCard() } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary).frame(width: 22, height: 22)
                }.buttonStyle(.plain).accessibilityLabel(L("关闭", "Close")).keyboardShortcut(.cancelAction)
            }
            if items.count > 1 {
                let listHeight = min(230, CGFloat(items.count * 50))
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 9) {
                        ForEach(items) { mark in
                            Button { owner.showDetail(mark) } label: {
                                Text(mark.note ?? mark.point.quote).lineLimit(2)
                                    .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                            Divider()
                        }
                    }
                }.frame(idealHeight: listHeight, maxHeight: listHeight)
            } else {
                Text(value.point.quote).font(.callout).foregroundStyle(.secondary).lineLimit(compact ? 1 : 3)
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 9).overlay(alignment: .leading) { Rectangle().fill(Library.shared.tint.opacity(0.6)).frame(width: 2) }
                if editing {
                    NoteEditor(owner: owner, draft: draft).id(draft.id)
                        .frame(height: 94).padding(5)
                        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(.secondary.opacity(0.3)))
                    HStack {
                        Text("⇧↩ " + L("换行", "New line")).font(.caption).foregroundStyle(.secondary)
                            .lineLimit(1).minimumScaleFactor(0.85)
                        Spacer()
                        Button(L("取消", "Cancel")) { owner.drafts[draft.id] = nil; owner.dismissCard() }
                        Button { owner.save(draft) } label: {
                            HStack(spacing: 5) {
                                Text(L("保存", "Save"))
                                Image(systemName: "return").imageScale(.small).accessibilityHidden(true)
                            }
                        }.keyboardShortcut(.return, modifiers: .command).buttonStyle(.borderedProminent)
                            .disabled(!draft.valid)
                    }
                } else {
                    if let note = value.note {
                        ViewThatFits(in: .vertical) {
                            Text(note).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                            ScrollView { Text(note).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                                .frame(idealHeight: 150, maxHeight: 150)
                        }.frame(maxHeight: 152, alignment: .topLeading)
                    }
                    HStack {
                        Button(L("删除", "Delete"), role: .destructive) { owner.replace(value, with: nil) }
                        Spacer()
                        if value.note != nil {
                            Button(L("编辑", "Edit")) {
                                if owner.notePreview != nil { owner.showDetail(value, editing: true) }
                                else { editing = true }
                            }
                        }
                        if missing {
                            Button(L("重新关联", "Relink")) {
                                owner.dismissCard()
                                owner.desk?.showMarks()
                                owner.across = false
                                owner.repair = value
                            }.buttonStyle(.borderedProminent)
                        }
                    }
                }
            }
        }.frame(width: 286).padding(.horizontal, 15).padding(.vertical, compact ? 9 : 15)
    }
}
