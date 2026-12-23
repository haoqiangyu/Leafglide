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
                menu.document(desk)
            case .folder:
                guard desk.folderVisible, let root = desk.folder.ref?.url else { return }
                menu.folder(desk, root: root)
            case .findScope:
                guard desk.find, desk.doc != nil else { return }
                menu.findScope(desk)
            }
            let leading = (kind == .findScope) != desk.library.language.rightToLeft
            let x = leading ? bounds.minX : bounds.maxX - menu.size.width
            menu.popUp(positioning: nil, at: NSPoint(x: x, y: isFlipped ? bounds.maxY : bounds.minY), in: self)
        }
    }

    private final class Actions: NSMenu {
        private func add(_ title: String, enabled: Bool = true, checked: Bool = false,
                         _ action: @escaping () -> Void) {
            let item = addItem(withTitle: title, action: #selector(choose(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = action
            item.isEnabled = enabled
            item.state = checked ? .on : .off
        }

        func document(_ desk: Desk) {
            add(L("复制原始 Markdown", "Copy original Markdown"), enabled: desk.doc != nil) {
                if let text = desk.doc?.source.text { desk.copy(text, kind: .source) }
            }
            add(L("选择整个文档", "Select entire document"), enabled: desk.doc != nil) { desk.reader.selectAll(true) }
            addItem(.separator())
            add(L("跳转历史…", "Navigation history…"), enabled: desk.hasJumpHistory) { desk.openJumpHistory() }
            add(L("在新窗口打开", "Open in new window")) {
                if let ref = desk.active.place?.ref { app.make().open(ref) }
            }
            add(desk.library.editorTitle, enabled: desk.editorRequest == nil) { desk.editor() }
            if desk.library.editor != nil {
                add(L("选择其他编辑器…", "Choose another editor…"), enabled: desk.editorRequest == nil) {
                    desk.editor(choose: true)
                }
            }
            add(L("在 Finder 中显示", "Reveal in Finder")) { desk.reveal() }
            addItem(.separator())
            add(L("允许访问文件夹…", "Allow folder access…")) { desk.panel(folder: true, grant: true) }
            add(L("加载本篇外链图片", "Load remote images"), enabled: desk.doc != nil) { desk.loadRemote() }
            add(L("刷新", "Reload")) { desk.load(manual: true) }
            add(desk.followTitle, enabled: desk.doc != nil, checked: desk.active.follow) {
                desk.setFollowing(!desk.active.follow)
            }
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
            add(L("跳转到源码行…", "Go to source line…")) { desk.beginLineInput() }
        }

        @objc private func choose(_ sender: NSMenuItem) {
            (sender.representedObject as? () -> Void)?()
        }
    }
}
