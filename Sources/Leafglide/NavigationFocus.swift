import AppKit

/// A field editor is shared across the window. Remember its actual control,
/// never the editor, its document or a copy of the search text.
struct NavigationFocus {
    private(set) weak var control: NSView?
    private var range: NSRange?
    private var length: Int?
    private var resultsVersion: UInt?

    init(_ desk: Desk) {
        let responder = desk.window?.firstResponder
        if let editor = responder as? NSTextView, editor.isFieldEditor,
            let field = editor.delegate as? NSTextField, field.currentEditor() === editor, !(field is JumpField)
        {
            control = field
            range = editor.selectedRange()
            length = editor.textStorage?.length
            if !(field is QueryField.Field) { resultsVersion = desk.resultsVersion }
        } else if responder is OutlineTable || responder is FolderTable || responder is FindResultTable {
            control = responder as? NSView
        }
    }

    func restore(in desk: Desk) -> Bool {
        guard let control, let window = desk.window, window === control.window,
            !control.isHiddenOrHasHiddenAncestor, window.attachedSheet == nil
        else { return false }
        if let field = control as? NSTextField {
            guard field.isEnabled && field.isEditable else { return false }
            switch field.delegate {
            case is FolderSearch.Coordinator:
                guard desk.folderVisible else { return false }
            case let query as QueryField.Coordinator:
                guard query.current === desk else { return false }
            default:
                guard desk.showingResults, resultsVersion == desk.resultsVersion else { return false }
            }
            guard window.makeFirstResponder(field) else { return false }
            if let editor = field.currentEditor() as? NSTextView, let range, let length,
                editor.textStorage?.length == length, NSMaxRange(range) <= length, !editor.hasMarkedText()
            {
                editor.setSelectedRange(range)
                editor.scrollRangeToVisible(range)
            }
            return true
        }
        switch control {
        case let outline as OutlineTable:
            guard outline.desk === desk, desk.sidebar, !desk.files, !desk.showingResults, !desk.outline.isEmpty
            else { return false }
        case let table as FolderTable:
            guard table.desk === desk, desk.folderVisible else { return false }
        case let table as FindResultTable:
            guard table.desk === desk, desk.showingResults, !desk.searching, !desk.hits.isEmpty else { return false }
        default: return false
        }
        return window.makeFirstResponder(control)
    }
}
