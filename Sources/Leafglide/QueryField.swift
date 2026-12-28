import SwiftUI

struct QueryField: NSViewRepresentable {
    let desk: Desk
    let request: Int
    let visible: Bool
    let query: String
    let hint: String
    var outline = false
    final class Field: NSTextField {
        var pendingFocus: (() -> Void)?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil { scheduleFocus() }
        }
        func scheduleFocus() {
            DispatchQueue.main.async { [weak self] in
                guard let self, self.window != nil, let request = self.pendingFocus else { return }
                self.pendingFocus = nil
                request()
            }
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator(desk, outline: outline) }
    func makeNSView(context: Context) -> Field {
        let field = Field(string: "")
        field.isBordered = false
        field.drawsBackground = false
        field.usesSingleLineMode = true
        field.focusRingType = .none
        field.delegate = context.coordinator
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }
    static func dismantleNSView(_ field: Field, coordinator: Coordinator) {
        field.pendingFocus = nil
        field.delegate = nil
        field.abortEditing()
        field.stringValue = ""
        coordinator.desk = nil
    }
    func updateNSView(_ field: Field, context: Context) {
        field.isHidden = !visible
        if !visible {
            field.pendingFocus = nil
            field.abortEditing()
            field.stringValue = ""
            return
        }
        field.placeholderString = hint
        field.alignment = desk.library.language.rightToLeft ? .right : .left
        if outline {
            field.setAccessibilityLabel(hint)
        } else if desk.lineInput != nil {
            field.setAccessibilityLabel(L("源码行", "Source line"))
        } else {
            field.setAccessibilityLabel(desk.source ? L("查找源码", "Find in source") : L("查找正文", "Find in document"))
        }
        let editor = field.currentEditor() as? NSTextView
        if editor?.hasMarkedText() != true && (editor?.string ?? field.stringValue) != query {
            field.stringValue = query
            editor?.string = query
        }
        if context.coordinator.last != request {
            context.coordinator.last = request
            field.pendingFocus = { [weak field, weak coordinator = context.coordinator] in
                guard let field, let coordinator, coordinator.current != nil,
                    coordinator.last == request, let window = field.window
                else { return }
                window.makeFirstResponder(field)
                if !coordinator.outline, coordinator.current?.lineInput == ":" {
                    field.currentEditor()?.selectedRange = NSRange(location: 1, length: 0)
                } else {
                    field.selectText(nil)
                }
            }
            field.scheduleFocus()
        }
    }
    final class Coordinator: NSObject, NSTextFieldDelegate {
        weak var desk: Desk?
        var last = -1
        private let tab: UUID
        let outline: Bool
        init(_ desk: Desk, outline: Bool) {
            self.outline = outline
            self.desk = desk
            tab = desk.active.id
        }
        var current: Desk? {
            guard let desk, desk.active.id == tab, desk.jump == nil, desk.displayedURL != nil,
                  outline ? desk.outlineSearchVisible : desk.find else {
                return nil
            }
            return desk
        }
        func controlTextDidBeginEditing(_ note: Notification) {
            current?.searchOrder.used(outline ? .outline : .document)
        }
        func controlTextDidChange(_ note: Notification) {
            guard let field = note.object as? NSTextField,
                (field.currentEditor() as? NSTextView)?.hasMarkedText() != true
            else { return }
            if outline { current?.filterOutline(field.stringValue) }
            else { current?.editFind(field.stringValue) }
        }
        func controlTextDidEndEditing(_ note: Notification) {
            if outline { desk?.cancelOutlineSubmit() }
        }
        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            guard !textView.hasMarkedText() else { return false }
            if outline, let desk = current {
                switch commandSelector {
                case #selector(NSResponder.moveDown(_:)): desk.moveOutlineMatch(.shift(1))
                case #selector(NSResponder.moveUp(_:)): desk.moveOutlineMatch(.shift(-1))
                case #selector(NSResponder.scrollToBeginningOfDocument(_:)),
                     #selector(NSResponder.moveToBeginningOfDocument(_:)): desk.moveOutlineMatch(.first)
                case #selector(NSResponder.scrollToEndOfDocument(_:)),
                     #selector(NSResponder.moveToEndOfDocument(_:)): desk.moveOutlineMatch(.last)
                case #selector(NSResponder.insertNewline(_:)): desk.chooseOutlineMatch()
                case #selector(NSResponder.cancelOperation(_:)): desk.closeOutlineSearch()
                default: return false
                }
                return true
            }
            if let desk = current, desk.showingResults, desk.searching || desk.resultCount > 0 {
                switch commandSelector {
                case #selector(NSResponder.moveDown(_:)):
                    desk.next(1)
                    return true
                case #selector(NSResponder.moveUp(_:)):
                    desk.next(-1)
                    return true
                default: break
                }
            }
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                if let desk = current, desk.lineInput != nil { desk.confirmLine() }
                else { current?.next(NSEvent.modifierFlags.contains(.shift) ? -1 : 1) }
                return true
            }
            if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
                current?.showFind(false)
                return true
            }
            return false
        }
    }
}
