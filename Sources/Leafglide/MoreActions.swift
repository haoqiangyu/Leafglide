import SwiftUI

// SwiftUI Menu does not open in response to a keyboardShortcut on macOS.
// Let the window route the key equivalent to the same button used by the mouse.
struct MoreActions: NSViewRepresentable {
    enum Kind {
        case document, folder, findScope

        var shortcut: ToolbarKey {
            switch self {
            case .document: return .more
            case .folder: return .folderActions
            case .findScope: return .findScope
            }
        }
    }

    var kind: Kind = .document
    let desk: Desk
    let title: String

    func makeNSView(context: Context) -> MenuButton {
        let button = MenuButton(frame: .zero)
        button.isBordered = false
        button.title = ""
        button.imagePosition = .imageOnly
        button.kind = kind
        if kind != .findScope {
            button.image = NSImage(systemSymbolName: kind == .folder ? "ellipsis" : "ellipsis.circle",
                                   accessibilityDescription: nil)
            button.symbolConfiguration = .init(pointSize: kind == .folder ? 14 : 15,
                                               weight: kind == .folder ? .semibold : .regular)
        }
        button.contentTintColor = .labelColor
        button.keyEquivalent = kind.shortcut.key
        button.keyEquivalentModifierMask = kind.shortcut.modifiers
        button.setAccessibilityRole(.menuButton)
        button.target = button
        button.action = #selector(MenuButton.showActions)
        button.sendAction(on: .leftMouseDown)
        return button
    }

    func updateNSView(_ button: MenuButton, context: Context) {
        button.desk = desk
        button.isEnabled = context.environment.isEnabled
        button.setAccessibilityLabel(title)
    }

    final class MenuButton: NSButton {
        weak var desk: Desk?
        var kind = Kind.document

        @objc func showActions() {
            guard let desk, isEnabled, desk.jump == nil, window?.attachedSheet == nil else { return }
            let menu = Actions()
            menu.autoenablesItems = false
            switch kind {
            case .document:
                guard desk.active.url != nil else { return }
                menu.document(desk, tab: desk.active)
            case .folder:
                guard desk.folderVisible, let root = desk.folder.ref?.url else { return }
                menu.folder(desk, root: root)
            case .findScope:
                guard desk.find, desk.displayedURL != nil else { return }
                menu.findScope(desk)
            }
            let leading = (kind == .findScope) != desk.library.language.rightToLeft
            let x = leading ? bounds.minX : bounds.maxX - menu.size.width
            menu.popUp(positioning: nil, at: NSPoint(x: x, y: isFlipped ? bounds.maxY : bounds.minY), in: self)
        }
    }

    struct TabMenu: NSViewRepresentable {
        let desk: Desk
        let id: UUID

        func makeNSView(context: Context) -> Surface { Surface(frame: .zero) }

        func updateNSView(_ view: Surface, context: Context) {
            view.desk = context.environment.isEnabled ? desk : nil
            view.id = id
            desk.tabSurfaces.add(view)
        }

        final class Surface: NSView {
            weak var desk: Desk?
            var id: UUID?

            private var press: NSPoint?
            override var mouseDownCanMoveWindow: Bool { false }
            override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
            override func hitTest(_ point: NSPoint) -> NSView? {
                guard let desk else { return nil }
                if let event = NSApp.currentEvent,
                    event.type == .rightMouseDown || (event.type == .leftMouseDown && event.modifierFlags.contains(.control))
                {
                    return super.hitTest(point)
                }
                // Reserve the trailing control for the SwiftUI close button.
                let x = convert(point, from: superview).x
                guard desk.library.language.rightToLeft ? x > 26 : x < bounds.width - 26 else { return nil }
                return super.hitTest(point)
            }

            override func mouseDown(with event: NSEvent) {
                press = event.locationInWindow
            }
            override func mouseUp(with event: NSEvent) {
                defer { press = nil }
                guard press != nil, let desk, bounds.contains(convert(event.locationInWindow, from: nil)),
                      let tab = desk.tabs.first(where: { $0.id == id }) else { return }
                desk.activate(tab)
            }
            override func mouseDragged(with event: NSEvent) {
                guard let press, let desk, let tab = desk.tabs.first(where: { $0.id == id }),
                      hypot(event.locationInWindow.x - press.x, event.locationInWindow.y - press.y) >= 4
                else { return }
                self.press = nil
                TabDrag(origin: desk, tab: tab).begin(in: self, event: event)
            }

            override func menu(for event: NSEvent) -> NSMenu? {
                guard let desk, desk.jump == nil, window?.attachedSheet == nil,
                    let tab = desk.tabs.first(where: { $0.id == id }), let url = tab.url else { return nil }
                let menu = Actions()
                menu.autoenablesItems = false
                menu.add(L("复制路径", "Copy path")) { [weak desk, weak tab] in
                    guard let desk, let tab, tab.url == url, desk.tabs.contains(where: { $0 === tab }),
                          desk.jump == nil, desk.window?.attachedSheet == nil else { return }
                    desk.copy(url.path, kind: .path)
                }
                menu.document(desk, tab: tab)
                return menu
            }
        }
    }

    private final class Actions: NSMenu {
        func add(_ title: String, enabled: Bool = true, checked: Bool = false,
                 _ action: @escaping () -> Void) {
            let item = addItem(withTitle: title, action: #selector(choose(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = action
            item.isEnabled = enabled
            item.state = checked ? .on : .off
        }

        func document(_ desk: Desk, tab: Tab) {
            guard let url = tab.url else { return }
            func command(_ title: String, enabled: Bool = true, checked: Bool = false,
                         needsDocument: Bool = false, supportsStream: Bool = false, _ action: @escaping (Desk) -> Void) {
                let ready = !needsDocument || tab !== desk.active || desk.doc != nil || (supportsStream && desk.stream != nil)
                add(title, enabled: enabled && ready, checked: checked) { [weak desk, weak tab] in
                    guard let desk, let tab, tab.url == url, desk.jump == nil, desk.window?.attachedSheet == nil
                    else { return }
                    desk.performTabAction(on: tab, needsDocument: needsDocument) { owner in
                        if !needsDocument || supportsStream || owner.doc != nil { action(owner) }
                    }
                }
            }

            command(L("复制原始 Markdown", "Copy original Markdown"), needsDocument: true, supportsStream: true) { $0.copyOriginal() }
            command(L("选择整个文档", "Select entire document"), needsDocument: true, supportsStream: true) { $0.selectDocument() }
            if tab === desk.active, desk.stream != nil {
                command(L("另存为…", "Save As…")) { $0.saveStream(raw: $0.source) }
            }
            addItem(.separator())
            command(L("跳转历史…", "Navigation history…"), enabled: tab.hasJumpHistory) { $0.openJumpHistory() }
            command(L("切换书签", "Toggle bookmark"), needsDocument: true, supportsStream: true) { $0.marks.bookmark() }
            command(L("添加批注", "Add note"), enabled: tab === desk.active && desk.marks.selection != nil, needsDocument: true, supportsStream: true) { $0.marks.annotate() }
            command(L("标记", "Marks")) { $0.showMarks() }
            command(desk.marks.hidden ? L("显示正文标记", "Show marks in text") : L("隐藏正文标记", "Hide marks in text")) { $0.marks.hidden.toggle() }
            command(L("在新窗口打开", "Open in new window")) { desk in
                if let ref = desk.active.place?.ref { app.make().open(ref) }
            }
            add(L("移至新窗口", "Move to new window"), enabled: desk.tabs.count > 1 || desk.folder.ref != nil) {
                [weak desk, weak tab] in
                guard let desk, let tab, desk.tabs.contains(where: { $0 === tab }),
                      desk.window?.attachedSheet == nil else { return }
                desk.moveTab(tab, to: app.make(), slot: 0)
            }
            command(desk.library.editorTitle, enabled: desk.editorRequest == nil) { $0.editor() }
            if desk.library.editor != nil {
                command(L("选择其他编辑器…", "Choose another editor…"), enabled: desk.editorRequest == nil) {
                    $0.editor(choose: true)
                }
            }
            command(L("在 Finder 中显示", "Reveal in Finder")) { $0.reveal() }
            addItem(.separator())
            command(L("允许访问文件夹…", "Allow folder access…")) { $0.panel(folder: true, grant: true) }
            command(L("外链图片…", "Remote images…"), needsDocument: true) { $0.showImageSites() }
            command(L("刷新", "Reload")) { $0.load(manual: true) }
            command(tab.followTitle, checked: tab.follow, needsDocument: true) { $0.setFollowing(!$0.active.follow) }
        }

        func folder(_ desk: Desk, root: URL) {
            add(L("打开其他文件夹…", "Open another folder…")) { desk.panel(folder: true) }
            add(L("在 Finder 中显示", "Reveal in Finder")) {
                NSWorkspace.shared.activateFileViewerSelecting([root])
            }
            let tree = desk.folder
            if tree.loading {
                add(L("停止扫描", "Stop scanning")) { if tree.loading { tree.stopLoading() } }
            } else {
                add(L("刷新文件夹", "Refresh folder")) { tree.refresh() }
            }
            addItem(.separator())
            add(L("关闭文件夹", "Close folder")) { desk.closeFolder() }
        }

        func findScope(_ desk: Desk) {
            add(L("正文", "Text"), checked: !desk.source && desk.lineInput == nil) { desk.findInSource(false) }
            add(L("仅搜索目录", "Search outline only"), enabled: desk.hasHeadings) {
                desk.openOutlineSearch(fromFind: true)
            }
            add(L("源码", "Source"), checked: desk.source && desk.lineInput == nil) { desk.findInSource(true) }
            addItem(.separator())
            add(L("跳转到源码行…", "Go to source line…"), enabled: desk.doc != nil) { desk.beginLineInput() }
        }

        @objc private func choose(_ sender: NSMenuItem) {
            (sender.representedObject as? () -> Void)?()
        }
    }
}
