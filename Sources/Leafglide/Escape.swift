import AppKit

/// Only remember the order of the inline search surfaces. The live window
/// determines which ones are still visible when focus returns to the reader.
struct SearchOrder {
    enum Surface { case document, outline }
    private(set) var recent: [Surface] = [.document, .outline]

    mutating func used(_ surface: Surface) {
        guard recent.first != surface else { return }
        recent.removeAll { $0 == surface }
        recent.insert(surface, at: 0)
    }
}

extension Desk {
    func cancelSettings() {
        if confirmingHistoryClear { confirmingHistoryClear = false }
        else { settings = false }
    }

    /// Return immediately after one action. Do not consult the application's
    /// current desk: this window may be receiving a key during a focus change.
    @MainActor func handleEscape() -> Bool {
        guard let window, window.attachedSheet == nil, !defaultsOpen else { return false }
        let responder = window.firstResponder
        let editor = responder as? NSTextView
        guard editor?.hasMarkedText() != true else { return false }

        if settings { cancelSettings(); return true }
        if review != nil { review = nil; return true }
        if let jump { jump.dismiss(); return true }

        let field = (editor?.delegate as? NSTextField) ?? (responder as? NSTextField)
        if let query = field?.delegate as? QueryField.Coordinator, query.current === self {
            if query.outline { closeOutlineSearch() } else { showFind(false) }
            return true
        }
        if let outline = responder as? OutlineTable, outline.desk === self, outlineVisible {
            outline.cancelNavigation()
            return true
        }
        if responder is FolderTable && folderVisible { reader.takeFocus(); return true }
        if showingResults { showFind(false); return true }
        guard editor?.isFieldEditor != true else { return false }

        for surface in searchOrder.recent {
            switch surface {
            case .document where find: showFind(false)
            case .outline where outlineSearchVisible: closeOutlineSearch()
            default: continue
            }
            return true
        }

        if cancelReadingSelection() { return true }
        if copying { Transfer.shared.cancel(for: self); return true }
        if preparing { cancelOpening(); return true }
        if loading && userInitiatedRead && parseJob != nil { cancel(); return true }
        if active.followState.visible && doc != nil { setFollowing(false); return true }
        return false
    }
}
