import AppKit
import ReaderCore
import ReaderRendering

extension App {
    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.addItem(withTitle: L("新建窗口", "New window"), action: #selector(newDockWindow(_:)),
                     keyEquivalent: "").target = self
        let tab = menu.addItem(withTitle: L("新建标签页", "New tab"), action: #selector(newDockTab(_:)),
                               keyEquivalent: "")
        tab.target = self
        tab.isEnabled = current?.window?.attachedSheet == nil
        return menu
    }

    // Dock actions can arrive without a sender, unlike File menu commands.
    @objc private func newDockWindow(_ sender: Any?) {
        if NSApp.isHidden { NSApp.unhide(nil) }
        make()
        NSApp.activate()
    }

    @objc private func newDockTab(_ sender: Any?) {
        guard let desk = current, let window = desk.window else {
            newDockWindow(sender)
            return
        }
        guard window.attachedSheet == nil else { return }
        if NSApp.isHidden { NSApp.unhide(nil) }
        if window.isMiniaturized { window.deminiaturize(nil) }
        desk.newTab()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }
}

extension App: NSMenuItemValidation {
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if let url = menuItem.representedObject as? URL {
            return Library.shared.recentFolders.contains { $0.root.url == url }
        }
        if let ref = menuItem.representedObject as? Reference {
            return Library.shared.recent.contains { $0.url == ref.url }
        }
        guard let command = menuItem.representedObject as? String else { return true }
        let desk = current
        if command == "source" {
            menuItem.title = desk?.source == true ? L("返回阅读", "Back to reader") : L("查看源码", "View source")
        } else if command == "follow" {
            menuItem.title = desk?.active.followTitle ?? L("跟随新增内容", "Follow new content")
            menuItem.state = desk?.active.follow == true ? .on : .off
        } else if command == "findResults" {
            menuItem.state = desk?.globalSearchVisible == true ? .on : .off
        } else if command == "matchCase" {
            menuItem.state = (desk?.jump?.exact ?? desk?.exact) == true && enabled(command, in: desk) ? .on : .off
        } else if command == "resultsPane" {
            menuItem.state = desk?.showingResults == true ? .on : .off
        } else if command == "outlinePane" || command == "filesPane" || command == "markPane" {
            let selected = desk?.sidebar == true && desk?.showingResults == false &&
                desk?.sidebarMode == (command == "markPane" ? 2 : command == "filesPane" ? 1 : 0)
            menuItem.state = selected && enabled(command, in: desk) ? .on : .off
        } else if command == "side" {
            menuItem.state = (desk?.sidebar == true || desk?.showingResults == true) && enabled("side", in: desk) ? .on : .off
        }
        return enabled(command, in: desk)
    }

    // Validate again at dispatch. A document can change while a menu is up.
    // Standard editing selectors stay on AppKit's responder chain.
    func enabled(_ key: String, in desk: Desk?) -> Bool {
        if let image = activeImage {
            switch key {
            case "window", "close", "notices": return true
            default: return image.canHandle(key)
            }
        }
        if let panel = activeNotices {
            switch key {
            case "find", "close", "window", "notices": return true
            case "next", "previous": return panel.canStep
            default: return false
            }
        }
        switch key {
        case "window", "notices": return true
        case "clear": return Library.shared.hasRecent
        case "forgetEditor": return Library.shared.editor != nil
        case "close": return desk != nil || NSApp.keyWindow != nil
        case "plus": return Library.shared.options.size < 28
        case "minus": return Library.shared.options.size > 12
        case "reset": return Library.shared.options.size != 16
        default: break
        }
        if desk?.window?.attachedSheet != nil { return false }
        switch key {
        case "guide": return Library.shared.language.guide != nil
        case "settings", "defaults", "tab", "open", "folder": return true
        case "recentSearch": return Library.shared.hasRecentFiles
        default: break
        }
        guard let desk else { return false }
        switch key {
        case "focusOutline", "outlineSearch": return desk.hasHeadings
        case "findResults": return desk.canSearchGlobally
        case "matchCase": return desk.jump != nil || (desk.find && desk.displayedURL != nil && desk.lineInput == nil)
        case "resultsPane": return desk.displayedURL != nil && desk.lineInput == nil && desk.jump == nil
        case "next", "previous": return desk.displayedURL != nil && desk.lineInput == nil
        case "changes": return desk.visibleChanges != nil
        case "duplicate", "reveal", "refresh": return desk.active.url != nil
        case "editor", "chooseEditor": return desk.active.url != nil && desk.editorRequest == nil
        case "side", "outlinePane", "filesPane": return desk.sidebarAvailable
        case "nextTab", "prevTab", "tabSearch": return desk.tabs.count > 1
        case "reopenTab": return desk.canReopen
        case "back": return !desk.active.back.isEmpty
        case "forward": return !desk.active.forward.isEmpty
        case "jumpHistory": return desk.active.hasJumpHistory
        case "up", "down":
            let index = (desk.headingIndex ?? -1) + (key == "up" ? -1 : 1)
            return desk.headings.indices.contains(index)
        case "all": return desk.stream != nil || (desk.doc.map { desk.source ? !$0.source.text.isEmpty : $0.body.length > 0 } ?? false)
        case "findSelection": return desk.canFindSelection
        case "markPane": return true
        case "markBook", "markNote":
            if let text = desk.window?.firstResponder as? NSTextView, text.isEditable { return false }
            return desk.displayedURL != nil && (key == "markBook" || desk.marks.selection != nil)
        case "source", "raw", "find": return desk.displayedURL != nil
        case "follow", "sourceLine": return desk.doc != nil
        default: return false
        }
    }
}

extension App: NSWindowDelegate {
    var activeNotices: ThirdPartyView? {
        guard let window = noticesWindow, NSApp.keyWindow === window else { return nil }
        return window.contentView as? ThirdPartyView
    }

    func showNotices() {
        if let existing = noticesWindow {
            existing.makeKeyAndOrderFront(nil)
            return
        }
        let panel = ThirdPartyView(language: Library.shared.language)
        let window = NSWindow(contentRect: panel.frame,
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.title = L("第三方声明", "Third-party notices")
        window.isReleasedWhenClosed = false
        window.contentMinSize = NSSize(width: 640, height: 360)
        window.contentView = panel
        window.initialFirstResponder = panel.filter
        window.delegate = self
        noticesWindow = window
        window.center()
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        if let window = notification.object as? ImageWindow, window === imageWindow {
            window.contentView = nil
            imageWindow = nil
        }
        if notification.object as? NSWindow === noticesWindow { noticesWindow = nil }
    }
}
