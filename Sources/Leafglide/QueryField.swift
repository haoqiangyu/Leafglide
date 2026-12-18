import SwiftUI

struct QueryField: NSViewRepresentable {
    let desk: Desk
    let request: Int
    let visible: Bool
    let query: String
    let hint: String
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
    func makeCoordinator() -> Coordinator { Coordinator(desk) }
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
        field.setAccessibilityLabel(desk.source ? L("查找源码", "Find in source") : L("查找正文", "Find in document"))
        if field.currentEditor() == nil && field.stringValue != query { field.stringValue = query }
        if context.coordinator.last != request {
            context.coordinator.last = request
            field.pendingFocus = { [weak field, weak coordinator = context.coordinator] in
                guard let field, let coordinator, coordinator.current != nil,
                    coordinator.last == request, let window = field.window
                else { return }
                window.makeFirstResponder(field)
                field.selectText(nil)
            }
            field.scheduleFocus()
        }
    }
    final class Coordinator: NSObject, NSTextFieldDelegate {
        weak var desk: Desk?
        var last = -1
        private let tab: UUID
        init(_ desk: Desk) {
            self.desk = desk
            tab = desk.active.id
        }
        var current: Desk? {
            guard let desk, desk.active.id == tab, desk.jump == nil, desk.find, desk.doc != nil else {
                return nil
            }
            return desk
        }
        func controlTextDidChange(_ note: Notification) {
            guard let field = note.object as? NSTextField,
                (field.currentEditor() as? NSTextView)?.hasMarkedText() != true
            else { return }
            current?.query = field.stringValue
        }
        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            guard !textView.hasMarkedText() else { return false }
            if let desk = current, desk.showingResults, desk.searching || !desk.hits.isEmpty {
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
                current?.next(NSEvent.modifierFlags.contains(.shift) ? -1 : 1)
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
