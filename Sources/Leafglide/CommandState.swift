import AppKit
import ReaderCore
import ReaderRendering

extension App: NSMenuItemValidation {
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if let ref = menuItem.representedObject as? Reference {
            return Library.shared.recent.contains { $0.url == ref.url }
        }
        guard let command = menuItem.representedObject as? String else { return true }
        let desk = current
        if command == "source" {
            menuItem.title = desk?.source == true ? L("返回阅读", "Back to reader") : L("查看源码", "View source")
        } else if command == "follow" {
            menuItem.title = desk?.followTitle ?? L("跟随新增内容", "Follow new content")
            menuItem.state = desk?.active.follow == true ? .on : .off
        } else if command == "findResults" {
            menuItem.state = desk?.showingResults == true ? .on : .off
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
        case "clear": return !Library.shared.recent.isEmpty
        case "forgetEditor": return Library.shared.editor != nil
        case "close": return desk != nil || NSApp.keyWindow != nil
        case "plus": return Library.shared.options.size < 28
        case "minus": return Library.shared.options.size > 12
        case "reset": return Library.shared.options.size != 16
        default: break
        }
        if desk?.window?.attachedSheet != nil { return false }
        switch key {
        case "settings", "defaults", "tab", "open", "folder": return true
        case "recentSearch": return !Library.shared.recent.isEmpty
        default: break
        }
        guard let desk else { return false }
        switch key {
        case "focusOutline": return !desk.outline.isEmpty
        case "folderSearch": return desk.folder.ref != nil
        case "changes": return desk.visibleChanges != nil
        case "duplicate", "reveal", "refresh": return desk.active.url != nil
        case "editor", "chooseEditor": return desk.active.url != nil && desk.editorRequest == nil
        case "side": return desk.active.url != nil || desk.folder.ref != nil
        case "nextTab", "prevTab", "tabSearch": return desk.tabs.count > 1
        case "reopenTab": return desk.canReopen
        case "back": return !desk.active.back.isEmpty
        case "forward": return !desk.active.forward.isEmpty
        case "jumpHistory": return desk.hasJumpHistory
        case "up", "down":
            let index = (desk.headingIndex ?? -1) + (key == "up" ? -1 : 1)
            return desk.doc?.headings.indices.contains(index) == true
        case "all": return desk.doc.map { desk.source ? !$0.source.text.isEmpty : $0.body.length > 0 } ?? false
        case "findSelection": return desk.canFindSelection
        case "raw", "follow", "find", "findResults", "next", "previous", "source", "jump": return desk.doc != nil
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
        let panel = ThirdPartyView(chinese: Library.shared.chinese)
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
