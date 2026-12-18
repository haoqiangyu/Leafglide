import SwiftUI

/// Leave text editing and marked-text composition on AppKit's responder chain.
struct FolderSearch: NSViewRepresentable {
    let desk: Desk
    let visible: Bool
    let filter: String
    let request: UUID?
    func makeCoordinator() -> Coordinator { Coordinator(desk) }
    func makeNSView(context: Context) -> QueryField.Field {
        let field = QueryField.Field(string: "")
        field.isBordered = false
        field.drawsBackground = false
        field.usesSingleLineMode = true
        field.focusRingType = .none
        field.delegate = context.coordinator
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }
    func updateNSView(_ field: QueryField.Field, context: Context) {
        if !visible {
            if !field.isHidden {
                field.pendingFocus = nil
                field.abortEditing()
                desk.folder.cancelSubmit()
                field.isHidden = true
            }
            return
        }
        field.isHidden = false
        let label = L("按文件名查找", "Find file by name")
        field.placeholderString = label
        field.setAccessibilityLabel(label)
        field.setAccessibilityHelp(
            L("上下键选择，回车打开，Esc 清除", "Use arrows to choose, Return to open, Escape to clear"))
        let editor = field.currentEditor() as? NSTextView
        if editor?.hasMarkedText() != true && (editor?.string ?? field.stringValue) != filter {
            field.stringValue = filter
            editor?.string = filter
        }
        guard let request, context.coordinator.last != request else { return }
        context.coordinator.last = request
        field.pendingFocus = { [weak desk, weak field] in
            guard let field, let desk, desk.folderVisible, desk.folder.requestFocus == request else { return }
            desk.folder.requestFocus = nil
            field.window?.makeFirstResponder(field)
            field.selectText(nil)
        }
        field.scheduleFocus()
    }
    static func dismantleNSView(_ field: QueryField.Field, coordinator: Coordinator) {
        coordinator.desk?.folder.cancelSubmit()
        coordinator.desk = nil
        field.pendingFocus = nil
        field.delegate = nil
        field.abortEditing()
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        weak var desk: Desk?
        var last: UUID?
        init(_ desk: Desk) { self.desk = desk }
        func controlTextDidChange(_ note: Notification) {
            guard let field = note.object as? NSTextField, let desk, desk.folderVisible else { return }
            desk.folder.cancelSubmit()
            if (field.currentEditor() as? NSTextView)?.hasMarkedText() != true {
                desk.folder.filter = field.stringValue
            }
        }
        func controlTextDidEndEditing(_ note: Notification) { desk?.folder.cancelSubmit() }
        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard !textView.hasMarkedText(), let desk, desk.folderVisible else { return false }
            let tree = desk.folder
            switch selector {
            case #selector(NSResponder.moveDown(_:)): tree.step(1)
            case #selector(NSResponder.moveUp(_:)): tree.step(-1)
            case #selector(NSResponder.insertNewline(_:)):
                let tab = desk.active.id
                tree.submit { [weak self] in
                    guard let desk = self?.desk, desk.active.id == tab, desk.folderVisible,
                        let row = desk.folder.cursor
                    else { return }
                    desk.openEntry(row, version: desk.folder.version)
                }
            case #selector(NSResponder.cancelOperation(_:)):
                desk.cancelFolderSearch()
            default: return false
            }
            return true
        }
    }
}
