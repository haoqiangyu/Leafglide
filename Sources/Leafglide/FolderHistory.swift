import AppKit
import ReaderCore

extension Desk {
    func recordVisit(_ ref: Reference) {
        if let root = folder.ref?.url, RecentFolder.contains(ref.url, in: root) {
            active.place?.inFolder = true
            library.note([ref], in: root)
        } else if active.place?.inFolder != true {
            library.note(ref)
        }
    }

    func openFolder(_ reference: Reference, selecting file: URL? = nil, focus: Bool = true) {
        openingIntent = UUID()
        if startup { start() }
        library.captureFolder(session)
        let same = folder.ref.map { Paths.displayPath($0.url) == Paths.displayPath(reference.url) } ?? false
        if !same { folder.open(reference) }
        guard let root = folder.ref else { return }
        let history = library.openedFolder(root, previous: reference.url)
        updateWindowTitle()
        if let history {
            let requested = file.flatMap { url in
                history.visits.first { Paths.displayPath($0.url) == Paths.displayPath(url) }
            }
            if !same {
                restoreFolder(history, focus: focus && requested == nil)
            } else if focus, requested == nil,
                active.url.map({ RecentFolder.contains($0, in: root.url) }) != true, let index = history.selected,
                history.tabs.indices.contains(index) {
                open(history.tabs[index].ref)
            }
            if let requested, RecentFolder.contains(requested.url, in: root.url) {
                let blank = active.url == nil ? active : nil
                open(Reference(requested.url))
                if !same, let blank { tabs.removeAll { $0 === blank } }
            }
        }
        showFolder()
        library.save()
    }

    private func restoreFolder(_ history: RecentFolder, focus: Bool) {
        // Consume existing tabs one at a time so intentional duplicate views
        // survive, without multiplying them each time we switch folders.
        var existing = [String: [Tab]]()
        for tab in tabs.reversed() {
            if let url = tab.url { existing[Paths.displayPath(url), default: []].append(tab) }
        }
        var restored = [Tab]()
        var reused = Set<UUID>()
        var selected: Tab?
        for (i, place) in history.tabs.enumerated() {
            guard RecentFolder.contains(place.ref.url, in: history.root.url) else { continue }
            let key = Paths.displayPath(place.ref.url)
            let tab: Tab
            if let live = existing[key]?.popLast() {
                tab = live
                reused.insert(live.id)
            } else {
                tab = Tab(place)
            }
            restored.append(tab)
            if i == history.selected { selected = tab }
        }
        guard !restored.isEmpty else { return }
        // Reinsert the group in saved order even when only some members
        // were still open. Keep unrelated tabs in their existing order.
        var updated = tabs
        if focus, selected != nil, active.url == nil { updated.removeAll { $0 === active } }
        let index = updated.firstIndex { reused.contains($0.id) }
        updated.removeAll { reused.contains($0.id) }
        updated.insert(contentsOf: restored, at: index ?? updated.endIndex)
        tabs = updated
        if focus, let selected { activate(selected) }
    }
}
