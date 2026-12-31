import AppKit
import ReaderCore
import ReaderRendering
import SwiftUI
import os

final class ReaderWindow: NSWindow {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.keyCode == 53, event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty,
            let desk = app.desks.first(where: { $0.window === self }) {
            // Holding Escape must not dismiss every layer in the window.
            if event.isARepeat || desk.handleEscape() { return true }
            return super.performKeyEquivalent(with: event)
        }
        if event.modifierFlags.intersection([.command, .shift, .control, .option]) == .command,
            let key = event.charactersIgnoringModifiers, key.count == 1, let number = Int(key),
            (1...9).contains(number), attachedSheet == nil,
            (firstResponder as? NSTextView)?.hasMarkedText() != true,
            let desk = app.desks.first(where: { $0.window === self }), desk.tabs.count > 1 {
            let index = number == 9 ? desk.tabs.count - 1 : number - 1
            if desk.tabs.indices.contains(index) {
                desk.jump?.dismiss(restore: false)
                desk.activate(desk.tabs[index])
                return true
            }
        }
        if event.modifierFlags.contains(.command), event.charactersIgnoringModifiers == "+" {
            app.resize(1)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}
final class App: NSObject, NSApplicationDelegate {
    var desks = [Desk]()
    var current: Desk? {
        // There need not be a main/key window yet during startup, when
        // deactivated, or when an accessory panel is in front.
        if let key = NSApp.keyWindow, let desk = desks.first(where: { $0.window === key }) { return desk }
        if let main = NSApp.mainWindow, let desk = desks.first(where: { $0.window === main }) { return desk }
        for window in NSApp.orderedWindows {
            if let desk = desks.first(where: { $0.window === window }) { return desk }
        }
        return desks.last
    }
    var ready = false, incoming = [URL]()
    var observation: NSKeyValueObservation?
    var windows = [NSWindow]()
    var noticesWindow: NSWindow?
    var imageWindow: ImageWindow?
    func applicationWillFinishLaunching(_ notification: Notification) {
        NSWindow.allowsAutomaticWindowTabbing = false
        Library.shared.menuUpdate = { [weak self] in self?.menus() }
        menus()
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        #if LEAF_BENCH
            Bench.shared.launch()
            return
        #else
            finishOpening()
            observation = NSApp.observe(\.effectiveAppearance, options: [.new]) { [weak self] _, _ in
                DispatchQueue.main.async {
                    self?.desks.forEach {
                        $0.objectWillChange.send()
                        $0.render()
                    }
                }
            }
            // Launch Services handles activation. Respect background opens and
            // users who switched away while session windows were being restored.
        #endif
    }
    #if LEAF_BENCH
        var openEvents = [[URL]]()
        var submitTime = 0.0
    #endif
    func finishOpening() {
        prepareWindows()
        // Launch Services may send the first URL before applicationDidFinishLaunching
        // and the rest as the first window is being constructed. Drain the list
        // once on the next main queue turn, ahead of any restored document reads.
        DispatchQueue.main.async {
            let requested = self.incoming
            self.incoming.removeAll()
            self.ready = true
            self.loadWindows(requested)
        }
    }
    func restoreWindows(_ requested: [URL]) {
        prepareWindows()
        loadWindows(requested)
    }
    private func prepareWindows() {
        // Register every restored tab before routing an incoming file.
        let sessions = Library.shared.restoring
        for session in sessions { _ = make(session, load: false) }
        if desks.isEmpty { _ = make(nil, load: false) }
        desks.first?.window?.makeKeyAndOrderFront(nil)
    }
    private func loadWindows(_ requested: [URL]) {
        guard let target = current else { return }
        #if LEAF_BENCH
            let start = CACurrentMediaTime()
            defer { submitTime += (CACurrentMediaTime() - start) * 1000 }
        #endif
        open(requested, in: target) { [weak self] in
            for desk in self?.desks ?? [] where desk.startup { desk.start() }
        }
    }
    func application(_ sender: NSApplication, open urls: [URL]) {
        #if LEAF_BENCH
            if ProcessInfo.processInfo.environment["LEAF_OPEN_TEST"] != nil { openEvents.append(urls) }
        #endif
        if ready {
            #if LEAF_BENCH
                let start = CACurrentMediaTime()
                defer { submitTime += (CACurrentMediaTime() - start) * 1000 }
            #endif
            open(urls, in: current ?? make())
        } else {
            incoming.append(contentsOf: urls)
        }
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if desks.isEmpty { _ = make() } else { current?.window?.makeKeyAndOrderFront(nil) }
        return true
    }
    func readerDidClose() {
        guard desks.isEmpty else { return }
        // Keep independent start pages and folder windows alive. Finder may
        // also have opened a new window while windowWillClose was finishing.
        DispatchQueue.main.async {
            guard self.incoming.isEmpty, self.desks.isEmpty else { return }
            NSApp.terminate(nil)
        }
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        desks.allSatisfy { $0.marks.mayClose(nil) } ? .terminateNow : .terminateCancel
    }
    func applicationWillTerminate(_ notification: Notification) {
        Desk.recoveryWrites.sync {}
        Library.shared.flush()
    }
    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }
    @discardableResult func make(_ session: Session? = nil, load: Bool = true) -> Desk {
        let previous = current?.window
        let desk = Desk(session)
        desks.append(desk)
        let w = ReaderWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1200, height: 800),
            styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView],
            backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.minSize = NSSize(width: 710, height: 460)
        w.isMovableByWindowBackground = true
        let used = Set(windows.map(\.frameAutosaveName))
        var slot = 1
        while used.contains("Leafglide-\(slot)") { slot += 1 }
        w.setFrameAutosaveName("Leafglide-\(slot)")
        w.delegate = desk
        desk.window = w
        desk.updateWindowTitle()
        w.contentView = NSHostingView(rootView: Root(d: desk))
        if let previous {
            w.cascadeTopLeft(from: NSPoint(x: previous.frame.minX + 20, y: previous.frame.maxY - 22))
        } else {
            w.center()
        }
        windows.append(w)
        if !desk.tabs.isEmpty { refreshDocumentSearches() }
        w.makeKeyAndOrderFront(nil)
        if load { desk.start() }
        return desk
    }
    func open(_ url: URL) {
        guard url.isFileURL else { return }
        open(url, in: current ?? make())
    }
    func resize(_ delta: Double) {
        let lib = Library.shared
        lib.options.size = delta == 0 ? 16 : min(28, max(12, lib.options.size + delta))
    }
    func menus() {
        let main = NSMenu()
        func menu(_ name: String) -> NSMenu {
            let sub = NSMenu(title: name)
            main.addItem(withTitle: name, action: nil, keyEquivalent: "").submenu = sub
            return sub
        }
        func item(
            _ m: NSMenu, _ text: String, _ key: String = "", _ action: String,
            _ mods: NSEvent.ModifierFlags = .command
        ) {
            let system = action.hasSuffix(":")
            let button = m.addItem(
                withTitle: text, action: system ? NSSelectorFromString(action) : #selector(run(_:)),
                keyEquivalent: key)
            button.keyEquivalentModifierMask = mods
            if !system {
                button.target = self
                button.representedObject = action
            }
        }
        func toolbarItem(_ menu: NSMenu, _ title: String, _ key: ToolbarKey, _ command: String) {
            item(menu, title, key.key, command, key.modifiers)
        }
        let a = menu("Leafglide")
        item(a, L("关于 Leafglide", "About Leafglide"), "", "orderFrontStandardAboutPanel:")
        toolbarItem(a, L("阅读设置…", "Reading settings…"), .settings, "settings")
        item(a, MarkdownDefaultsView.commandTitle, "", "defaults")
        a.addItem(.separator())
        item(a, L("隐藏 Leafglide", "Hide Leafglide"), "h", "hide:")
        item(a, L("隐藏其他", "Hide others"), "h", "hideOtherApplications:", [.command, .option])
        item(a, L("全部显示", "Show all"), "", "unhideAllApplications:")
        a.addItem(.separator())
        item(a, L("退出 Leafglide", "Quit Leafglide"), "q", "terminate:")
        let f = menu(L("文件", "File"))
        item(f, L("新建窗口", "New window"), "n", "window")
        toolbarItem(f, L("新建标签页", "New tab"), .tab, "tab")
        item(f, L("重新打开关闭的标签页", "Reopen closed tab"), "t", "reopenTab", [.command, .shift])
        toolbarItem(f, L("打开文件…", "Open file…"), .open, "open")
        toolbarItem(f, L("打开文件夹…", "Open folder…"), .openFolder, "folder")
        item(f, L("搜索最近文件…", "Search recent files…"), "o", "recentSearch", [.command, .option])
        let recent = NSMenu()
        f.addItem(withTitle: L("最近打开", "Open recent"), action: nil, keyEquivalent: "").submenu = recent
        for entry in Library.shared.recentFolders {
            let url = entry.root.url
            item(recent, url.lastPathComponent + " — " + url.readerFolder(), "", "recentFolder")
            recent.items.last?.representedObject = url
            recent.items.last?.image = NSImage(systemSymbolName: "folder", accessibilityDescription: nil)
            recent.items.last?.toolTip = url.path
        }
        if !Library.shared.recentFolders.isEmpty { recent.addItem(.separator()) }
        let parents = Paths.tabParents(Library.shared.recent.map(\.url))
        for ref in Library.shared.recent {
            let parent = parents[ref.url] ?? ref.url.readerFolder()
            item(recent, ref.url.lastPathComponent + " — " + parent, "", "recent")
            recent.items.last?.representedObject = ref
            recent.items.last?.toolTip = ref.url.path
        }
        recent.addItem(.separator())
        item(recent, L("清空最近列表", "Clear recent list"), "", "clear")
        f.addItem(.separator())
        item(f, L("在新窗口打开", "Open in new window"), "", "duplicate")
        item(f, Library.shared.editorTitle, "e", "editor", [.command, .shift])
        if Library.shared.editor != nil {
            item(f, L("选择其他编辑器…", "Choose another editor…"), "", "chooseEditor")
            item(f, L("忘记已选编辑器", "Forget saved editor"), "", "forgetEditor")
        }
        item(f, L("在 Finder 中显示", "Reveal in Finder"), "", "reveal")
        item(f, L("重新载入", "Reload"), "r", "refresh")
        toolbarItem(f, L("查看最近改动", "Review recent changes"), .changes, "changes")
        f.addItem(.separator())
        item(f, L("关闭标签页", "Close tab"), "w", "close")
        item(f, L("关闭窗口", "Close window"), "w", "performClose:", [.command, .shift])
        let edit = menu(L("编辑", "Edit"))
        item(edit, L("撤销", "Undo"), "z", "undo:")
        item(edit, L("重做", "Redo"), "z", "redo:", [.command, .shift])
        item(edit, L("剪切", "Cut"), "x", "cut:")
        item(edit, L("复制", "Copy"), "c", "copy:")
        item(edit, L("粘贴", "Paste"), "v", "paste:")
        item(edit, L("全选", "Select all"), "a", "selectAll:")
        item(edit, L("选择整个文档", "Select entire document"), "a", "all", [.command, .shift])
        item(edit, L("复制原始 Markdown", "Copy original Markdown"), "", "raw")
        toolbarItem(edit, L("切换书签", "Toggle bookmark"), .bookmark, "markBook")
        toolbarItem(edit, L("添加批注", "Add note"), .note, "markNote")
        let table = ReadingView.tableMenu(language: Library.shared.language)
        edit.addItem(withTitle: table.title, action: nil, keyEquivalent: "").submenu = table
        edit.addItem(.separator())
        toolbarItem(edit, L("查找", "Find"), .find, "find")
        item(edit, L("查找所选文本", "Find selected text"), "e", "findSelection")
        item(edit, L("全局搜索", "Global search") + "…", "f", "findResults", [.command, .shift])
        toolbarItem(edit, L("区分大小写", "Match case"), .matchCase, "matchCase")
        toolbarItem(edit, L("查找下一个", "Find next"), .next, "next")
        toolbarItem(edit, L("查找上一个", "Find previous"), .previous, "previous")
        let view = menu(L("显示", "View"))
        toolbarItem(view, L("切换侧栏", "Toggle sidebar"), .sidebar, "side")
        // Keep the shortcut from earlier versions and their user guides.
        item(view, L("切换侧栏", "Toggle sidebar"), "s", "side", [.command, .control])
        view.items.last?.allowsKeyEquivalentWhenHidden = true
        view.items.last?.isHidden = true
        toolbarItem(view, L("目录", "Outline"), .outline, "outlinePane")
        toolbarItem(view, L("文件", "Files"), .files, "filesPane")
        toolbarItem(view, L("标记", "Marks"), .marks, "markPane")
        toolbarItem(view, L("查找结果侧栏", "Find results sidebar"), .results, "resultsPane")
        view.addItem(.separator())
        toolbarItem(view, L("阅读 / 源码", "Reader / source"), .source, "source")
        item(view, L("跟随新增内容", "Follow new content"), "l", "follow", [.command, .option])
        item(view, L("放大", "Zoom in"), "=", "plus")
        item(view, L("缩小", "Zoom out"), "-", "minus")
        item(view, L("实际大小", "Actual size"), "0", "reset")
        item(view, L("全屏", "Full screen"), "f", "toggleFullScreen:", [.command, .control])
        let go = menu(L("前往", "Go"))
        toolbarItem(go, L("后退", "Back"), .back, "back")
        toolbarItem(go, L("前进", "Forward"), .forward, "forward")
        item(go, L("跳转历史…", "Navigation history…"), "y", "jumpHistory")
        go.addItem(.separator())
        item(go, L("搜索已打开的标签页…", "Search open tabs…"), "p", "tabSearch")
        toolbarItem(go, L("搜索目录", "Search outline"), .outlineSearch, "outlineSearch")
        item(go, L("定位当前章节目录", "Focus document outline"), "j", "focusOutline", [.command, .option])
        item(go, L("跳转到源码行…", "Go to source line…"), "l", "sourceLine")
        item(go, L("下一标题", "Next heading"), "]", "down", [.command, .option])
        item(go, L("上一标题", "Previous heading"), "[", "up", [.command, .option])
        let win = menu(L("窗口", "Window"))
        item(win, L("最小化", "Minimize"), "m", "performMiniaturize:")
        item(win, L("缩放", "Zoom"), "", "performZoom:")
        item(win, L("下一个标签", "Next tab"), "]", "nextTab", [.shift, .command])
        item(win, L("上一个标签", "Previous tab"), "[", "prevTab", [.shift, .command])
        NSApp.windowsMenu = win
        let help = menu(L("帮助", "Help"))
        item(help, L("使用指南", "User guide"), "", "guide")
        item(help, L("第三方声明", "Third-party notices"), "", "notices")
        NSApp.mainMenu = main
    }
    @objc func run(_ sender: NSMenuItem) {
        // A background open may reorder the recent list while a menu is up.
        if let root = sender.representedObject as? URL {
            recentFolder(root, in: current ?? make())
            return
        }
        if let ref = sender.representedObject as? Reference {
            guard let live = Library.shared.recent.first(where: { $0.url == ref.url }) else { return }
            recent(live, in: current ?? make())
            return
        }
        guard let key = sender.representedObject as? String else { return }
        guard enabled(key, in: current) else { return }
        if let viewer = activeImage, viewer.handle(key) { return }
        if key == "notices" {
            showNotices()
            return
        }
        if let panel = activeNotices {
            switch key {
            case "find": panel.filter.selectText(nil); return
            case "next", "previous": panel.step(key == "next" ? 1 : -1); return
            default: break
            }
        }
        if key == "clear" {
            Library.shared.remove()
            return
        }
        if key == "forgetEditor" {
            Library.shared.editor = nil
            return
        }
        if key == "window" {
            make()
            return
        }
        if key == "close", NSApp.keyWindow !== current?.window {
            NSApp.keyWindow?.performClose(nil)
            return
        }
        let d = current ?? make()
        if ["outlineSearch", "focusOutline", "sourceLine", "findResults", "matchCase",
            "outlinePane", "filesPane", "resultsPane"].contains(key),
            (d.window?.firstResponder as? NSTextView)?.hasMarkedText() == true { return }
        if key == "matchCase" {
            if let jump = d.jump { jump.toggleCase() } else { d.exact.toggle() }
            return
        }
        if key == "findResults" {
            d.openGlobalSearch()
            return
        }
        if !["tabSearch", "recentSearch", "jumpHistory"].contains(key) {
            d.jump?.dismiss(restore: false)
        }
        switch key {
        case "outlinePane":
            d.active.findResults = false
            d.sidebar = true
            d.files = false
        case "filesPane": d.showFolder()
        case "markPane": d.showMarks()
        case "markBook": d.marks.bookmark()
        case "markNote": d.marks.annotate()
        case "resultsPane": d.toggleResults()
        case "outlineSearch": d.openOutlineSearch()
        case "sourceLine": d.beginLineInput()
        case "jumpHistory": d.openJumpHistory()
        case "focusOutline": d.focusOutline()
        case "tabSearch": d.openTabSearch()
        case "recentSearch": d.openRecentSearch()
        case "open": d.panel(includingFolders: true)
        case "folder": d.panel(folder: true)
        case "tab": d.newTab()
        case "reopenTab": d.reopenTab()
        case "duplicate": if let ref = d.active.place?.ref { make().open(ref) }
        case "close": d.closeTab(d.active)
        case "settings": d.settings.toggle()
        case "editor": d.editor()
        case "chooseEditor": d.editor(choose: true)
        case "reveal": d.reveal()
        case "refresh": d.load(manual: true)
        case "changes": d.openChanges()
        case "raw": d.copyOriginal()
        case "all": d.selectDocument()
        case "find": if d.displayedURL != nil { d.showFind(true) }
        case "findSelection": d.findSelection()
        case "next", "previous": d.next(key == "next" ? 1 : -1)
        case "side": d.toggleSidebar()
        case "source": d.toggleMode()
        case "follow": d.setFollowing(!d.active.follow)
        case "plus", "minus", "reset": resize(key == "reset" ? 0 : key == "plus" ? 1 : -1)
        case "back", "forward": d.history(key == "back")
        case "up", "down":
            let headings = d.headings
            let index = (d.headingIndex ?? -1) + (key == "up" ? -1 : 1)
            if headings.indices.contains(index) {
                d.visit(headings[index])
            }
        case "nextTab", "prevTab":
            let i = d.tabs.firstIndex(where: { $0 === d.active }) ?? 0
            d.activate(d.tabs[(i + d.tabs.count + (key == "nextTab" ? 1 : -1)) % d.tabs.count])
        case "defaults": d.showMarkdownDefaults()
        case "guide":
            if let url = Library.shared.language.guide { open(url, in: d) }
        default: break
        }
    }
}

extension Desk {
    func closeFolder() {
        openingIntent = UUID()
        if globalSearchVisible { jump?.dismiss() }
        library.captureFolder(session)
        folder.close()
        updateWindowTitle()
        setFolderPane(open: false)
        library.save()
    }
    func openFolder(_ url: URL) {
        openFolder(Reference(url))
    }
    func panel(folder: Bool = false, grant: Bool = false, includingFolders: Bool = false, image: URL? = nil) {
        guard let window else { return }
        let p = NSOpenPanel()
        if folder {
            p.canChooseDirectories = true
            p.canChooseFiles = false
            p.allowsMultipleSelection = false
        } else {
            DocumentPicker.configure(p, multiple: true, directories: includingFolders)
        }
        if grant, let image, image.isFileURL {
            let directory = image.deletingLastPathComponent()
            let name = Paths.linkPreview(image.lastPathComponent)
            p.directoryURL = directory
            p.prompt = L("允许并重试", "Allow and retry")
            p.message = L("要加载「\(name)」，请允许访问以下文件夹。", "To load “\(name)”, allow access to this folder.")
                + "\n" + Paths.linkPreview(directory.path, limit: 1024)
        } else if grant {
            p.directoryURL = active.url?.deletingLastPathComponent()
            p.message = L(
                "选择包含相关图片或文档的文件夹。",
                "Select the folder containing linked documents or images.")
        }
        let tab = active.id
        let document = active.url
        p.beginSheetModal(for: window) { [weak self] result in
            guard result == .OK, let self else { return }
            if !grant && !folder {
                let accepts = includingFolders ? DocumentPicker.acceptsFileOrDirectory : DocumentPicker.accepts
                app.open(p.urls.filter(accepts), in: self)
                return
            }
            for url in p.urls {
                if grant {
                    self.allowFolder(url, for: tab, document: document)
                } else {
                    app.open(url, in: self)
                }
            }
        }
    }
    func reveal() { if let url = active.url { NSWorkspace.shared.activateFileViewerSelecting([url]) } }

}

#if LEAF_BENCH
    // Even an accessory app can steal focus. Stop before initializing AppKit.
    guard ProcessInfo.processInfo.environment["LEAF_ALLOW_FOREGROUND"] == "1" else {
        fputs("LeafglideBench needs an available desktop. Set LEAF_ALLOW_FOREGROUND=1 for attended runs.\n", stderr)
        exit(64)
    }
#endif

let app = App()
let application = NSApplication.shared
#if LEAF_BENCH
    application.setActivationPolicy(.accessory)
#else
    application.setActivationPolicy(.regular)
#endif
application.delegate = app
application.run()
