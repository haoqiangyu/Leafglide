import ReaderCore
import SwiftUI

// Host the production toolbar in a transparent nonactivating panel. It must
// join the window list for an external AX client to query the SwiftUI tree.
private final class MenuPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func order(_ place: NSWindow.OrderingMode, relativeTo otherWin: Int) {
        if place != .above { super.order(place, relativeTo: otherWin) }
    }
}

@main struct MenuStateProbe {
    @MainActor static func main() throws {
        guard ProcessInfo.processInfo.environment["LEAF_MENU_AX"] == "1" else { exit(64) }
        let application = NSApplication.shared
        application.setActivationPolicy(.accessory)
        application.finishLaunching()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("菜单测试.md")
        try Data("# 菜单\n\n阅读窗口".utf8).write(to: file)
        let d = Desk()
        app.desks = [d]
        let panel = MenuPanel(contentRect: NSRect(x: 0, y: 0, width: 710, height: 460),
                              styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.alphaValue = 0
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.transient, .ignoresCycle]
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.contentView = NSHostingView(rootView: Root(d: d))
        d.window = panel
        panel.orderBack(nil)
        defer {
            d.stop(retainForSwitch: false)
            panel.close()
            app.desks = []
        }
        for language in [1, 2] {
            d.library.options.language = language
            for enabled in [false, true] {
                if enabled { d.open(Reference(file)) }
                let deadline = Date(timeIntervalSinceNow: 0.85)
                repeat {
                    RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.02))
                    panel.contentView?.layoutSubtreeIfNeeded()
                    guard !application.isActive, !panel.isKeyWindow, !panel.isMainWindow else { exit(67) }
                } while Date() < deadline
                guard (d.doc != nil) == enabled else { exit(66) }
                if enabled { d.close(d.active) }
            }
        }
        print("MENU_STATES", 4, panel.isVisible, application.isActive, panel.isKeyWindow, panel.isMainWindow)
    }
}
