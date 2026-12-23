import ReaderCore
import SwiftUI

/// Keep only a reading position and a small find bookmark in this window.
/// Never keep a closed reader, selection, security scope or parsed document.
struct ClosedTab {
    let place: Place
    let index: Int
    private let query: String
    private let exact: Bool
    private let checkpoint: ReaderCore.Anchor?

    init(tab: Tab, place: Place, index: Int) {
        self.place = place
        self.index = index
        query = tab.find && tab.query.utf8.count <= 4096 ? tab.query : ""
        exact = tab.exact
        if !query.isEmpty, let saved = tab.matchAnchor, saved.url == place.ref.url,
            saved.query == query, saved.exact == exact
        {
            checkpoint = saved.anchor
        } else {
            checkpoint = nil
        }
    }

    func restore(_ ref: Reference, in desk: Desk) {
        var destination = place
        destination.ref = ref
        let tab = Tab(destination)
        if !query.isEmpty {
            tab.find = true
            tab.query = query
            tab.exact = exact
            if let checkpoint { tab.matchAnchor = (ref.url, query, exact, checkpoint) }
        }
        if desk.tabs.count == 1 && desk.active.url == nil {
            desk.tabs = [tab]
        } else {
            desk.tabs.insert(tab, at: min(index, desk.tabs.count))
        }
        desk.activate(tab)
    }
}

/// Construct the native menu only when requested, never on a scroll update.
struct TabSwitcher: NSViewRepresentable {
    let desk: Desk

    final class Button: NSButton {
        weak var desk: Desk?
        @objc func showTabs() {
            guard let desk else { return }
            if desk.tabs.count > 7 {
                desk.openTabSearch()
                return
            }
            let list = desk.tabMenu()
            list.popUp(positioning: nil, at: NSPoint(x: bounds.maxX, y: bounds.minY), in: self)
        }
    }

    func makeNSView(context: Context) -> Button {
        let button = Button(frame: .zero)
        button.image = NSImage(systemSymbolName: "chevron.down", accessibilityDescription: nil)
        button.imagePosition = .imageOnly
        button.isBordered = false
        button.target = button
        button.action = #selector(Button.showTabs)
        return button
    }

    func updateNSView(_ button: Button, context: Context) {
        let visible = desk.tabs.count > 1
        button.isHidden = !visible
        button.isEnabled = visible
        button.desk = visible ? desk : nil
        let title = L("显示所有标签页", "Show all tabs") + " (\(desk.tabs.count))"
        button.toolTip = title + "   ⌘P"
        button.setAccessibilityLabel(title)
    }
}

// Bundled guides live in Resources or a language-specific .lproj directory.
// Keep implementation paths out of document lists, but retain the URL for Finder.
extension URL {
    func readerFolder(fullPath: Bool = false) -> String {
        if path.hasPrefix(Bundle.main.bundlePath + "/") { return "Leafglide" }
        let folder = deletingLastPathComponent()
        return fullPath ? folder.path : folder.lastPathComponent
    }
}

// SwiftUI can keep lazy rows after removal. A row must not retain a Tab's
// query, history, selections or the entire prior array of open documents.
struct TabLabel: Identifiable {
    let id: UUID
    let url: URL?
    let parent: String?
    let position: String?
    var name: String {
        guard let url else { return L("起始页", "Start") }
        return url.lastPathComponent + (position.map { " · " + $0 } ?? "")
    }
    var title: String { parent.map { name + " — " + $0 } ?? name }
}

extension Desk {
    func updateTabNames() {
        let contexts = Paths.tabContexts(tabs.map(\.url))
        tabLabels = zip(tabs, contexts).map { tab, context in
            TabLabel(id: tab.id, url: tab.url, parent: context.parent, position: context.position)
        }
        jump?.refreshTabs()
        if app.desks.contains(where: { $0 === self }) { app.refreshDocumentSearches() }
    }

    func tabMenu() -> NSMenu {
        let menu = NSMenu()
        for (index, tab) in tabLabels.enumerated() {
            let key = index < 8 ? String(index + 1) : (index == tabLabels.count - 1 ? "9" : "")
            let item = menu.addItem(withTitle: tab.title, action: #selector(chooseTab(_:)), keyEquivalent: key)
            item.target = self
            item.representedObject = tab.id
            item.toolTip = tab.url?.path
            item.state = active.id == tab.id ? .on : .off
        }
        return menu
    }

    @objc func chooseTab(_ item: NSMenuItem) {
        guard let id = item.representedObject as? UUID, let tab = tabs.first(where: { $0.id == id }) else {
            return
        }
        activate(tab)
    }
}
