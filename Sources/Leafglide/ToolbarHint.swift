import SwiftUI

// Keep the labels in the hover hints and the actual menu equivalents together.
struct ToolbarKey: Equatable {
    let key: String
    let modifiers: NSEvent.ModifierFlags

    init(_ key: String, _ modifiers: NSEvent.ModifierFlags = .command) {
        self.key = key
        self.modifiers = modifiers
    }

    static let sidebar = Self("s", [.shift, .command])
    static let back = Self("[")
    static let forward = Self("]")
    static let open = Self("o")
    static let changes = Self("r", [.option, .command])
    static let cancel = Self(".")
    static let find = Self("f")
    static let source = Self("/")
    static let settings = Self(",")
    static let more = Self("m", [.control, .command])
    static let tab = Self("t")
    static let outline = Self("1", [.option, .command])
    static let files = Self("2", [.option, .command])
    static let marks = Self("3", [.option, .command])
    static let bookmark = Self("d")
    static let note = Self("n", [.shift, .command])
    static let outlineSearch = Self("j")
    static let outlineCase = Self("c", [.control, .command])
    static let clearFilter = Self("\u{7f}", [.option, .command])
    static let openFolder = Self("o", [.shift, .command])
    static let folderActions = Self("o", [.control, .command])
    static let findScope = Self("/", [.option, .command])
    static let matchCase = Self("c", [.option, .command])
    static let results = Self("g", [.option, .command])
    static let previous = Self("g", [.shift, .command])
    static let next = Self("g")
    static let previousPage = Self("[", [.control, .command])
    static let nextPage = Self("]", [.control, .command])
    static let literal = Self("\r", .option)
    static let submit = Self("\r", [])
    static let escape = Self("\u{1b}", [])
    static let globalScan = Self("r", [.control, .command])

    var keyboardShortcut: KeyboardShortcut {
        var flags: EventModifiers = []
        if modifiers.contains(.control) { flags.insert(.control) }
        if modifiers.contains(.option) { flags.insert(.option) }
        if modifiers.contains(.shift) { flags.insert(.shift) }
        if modifiers.contains(.command) { flags.insert(.command) }
        return KeyboardShortcut(KeyEquivalent(Character(key)), modifiers: flags)
    }

    var label: String {
        var text = ""
        if modifiers.contains(.control) { text += "⌃" }
        if modifiers.contains(.option) { text += "⌥" }
        if modifiers.contains(.shift) { text += "⇧" }
        if modifiers.contains(.command) { text += "⌘" }
        switch key {
        case "\u{7f}": return text + "⌫"
        case "\r": return text + "↩"
        case "\u{1b}": return text + "Esc"
        default: return text + key.uppercased()
        }
    }
}

private struct HoverHint {
    let title: String
    let shortcut: String
    let bounds: Anchor<CGRect>
}

private struct HintPreference: PreferenceKey {
    static let defaultValue: HoverHint? = nil
    static func reduce(value: inout HoverHint?, nextValue: () -> HoverHint?) {
        if let next = nextValue() { value = next }
    }
}

private struct ToolbarHint: ViewModifier {
    let title: String
    let shortcut: String
    let highlight: Bool
    @Environment(\.isEnabled) private var enabled
    @State private var hovered = false
    @State private var dismissed = false

    func body(content: Content) -> some View {
        content
            .background {
                if highlight && hovered && enabled {
                    RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.07))
                }
            }
            .onHover { [binding = $hovered, dismissed = $dismissed] inside in
                binding.wrappedValue = inside
                dismissed.wrappedValue = false
            }
            .simultaneousGesture(TapGesture().onEnded { [binding = $dismissed] in binding.wrappedValue = true })
            .anchorPreference(key: HintPreference.self, value: .bounds) { bounds in
                hovered && !dismissed ? HoverHint(title: title, shortcut: shortcut, bounds: bounds) : nil
            }
    }
}

extension View {
    func toolbarHint(_ title: String, _ shortcut: ToolbarKey, highlight: Bool = false) -> some View {
        modifier(ToolbarHint(title: title, shortcut: shortcut.label, highlight: highlight))
    }

    // Keep the native segmented control in charge of clicks and keyboard navigation.
    func sidebarModeHints() -> some View {
        modifier(SidebarModeHints())
    }

    func hideHints(_ hidden: Bool) -> some View {
        transformPreference(HintPreference.self) { if hidden { $0 = nil } }
    }

    func toolbarHints(enabled: Bool) -> some View {
        overlayPreferenceValue(HintPreference.self) { hint in
            if let hint, enabled {
                GeometryReader { geometry in
                    let button = geometry[hint.bounds]
                    let width = geometry.size.width
                    let above = button.maxY + 56 > geometry.size.height
                    HintBubble(title: hint.title, shortcut: hint.shortcut)
                        .fixedSize()
                        .visualEffect { content, proxy in
                            let margin = proxy.size.width / 2 + 8
                            let center = min(max(button.midX, margin), width - margin)
                            return content.offset(x: center - button.midX)
                        }
                        .position(x: button.midX, y: above ? button.minY - 19 : button.maxY + 19)
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
    }
}

private struct SidebarModeHints: ViewModifier {
    @Environment(\.layoutDirection) private var direction
    @State private var files: Int?
    @State private var width: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .onContinuousHover { [binding = $files, width, direction] phase in
                switch phase {
                case .active(let point):
                    let index = min(2, max(0, Int(point.x * 3 / max(1, width))))
                    let value = direction == .rightToLeft ? 2 - index : index
                    if binding.wrappedValue != value { binding.wrappedValue = value }
                case .ended: binding.wrappedValue = nil
                }
            }
            .overlay {
                HStack(spacing: 0) {
                    ForEach(0..<3, id: \.self) { mode in
                        Color.clear.anchorPreference(key: HintPreference.self, value: .bounds) { bounds in
                            guard files == mode else { return nil }
                            return HoverHint(title: [L("目录", "Outline"), L("文件", "Files"), L("标记", "Marks")][mode],
                                             shortcut: [ToolbarKey.outline, .files, .marks][mode].label, bounds: bounds)
                        }
                    }
                }.allowsHitTesting(false)
            }
    }
}

private struct HintBubble: View {
    let title: String
    let shortcut: String
    @Environment(\.accessibilityReduceMotion) private var reducedMotion
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var visible = false
    @State private var dismissed = false

    var body: some View {
        let dark = scheme == .dark
        let accent = Library.shared.tint
        let surface = dark ? Color(red: 0.16, green: 0.22, blue: 0.21)
                           : Color(red: 0.969, green: 0.986, blue: 0.979)
        let border = accent.opacity(contrast == .increased ? 0.65 : dark ? 0.26 : 0.18)
        HStack(spacing: 8) {
            Text(verbatim: title).font(.system(size: 12, weight: .medium)).foregroundStyle(.primary)
            Text(verbatim: shortcut)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(accent)
                .environment(\.layoutDirection, .leftToRight)
                .padding(.horizontal, 6).frame(height: 18)
                .background(accent.opacity(dark ? 0.12 : 0.10), in: Capsule())
                .fixedSize()
        }
        .padding(.leading, 12).padding(.trailing, 6).padding(.vertical, 6)
        .background(surface, in: Capsule(style: .circular))
        .overlay { Capsule(style: .circular).strokeBorder(border, lineWidth: 0.75) }
        .compositingGroup()
        .shadow(color: .black.opacity(dark ? 0.26 : 0.13), radius: 6, y: 3)
        .opacity(visible && !dismissed ? 1 : 0)
        .task(id: shortcut) {
            visible = false
            dismissed = false
            do { try await Task.sleep(for: .milliseconds(330)) } catch { return }
            withAnimation(reducedMotion ? nil : .easeOut(duration: 0.10)) { visible = true }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSMenu.didBeginTrackingNotification)) { _ in dismissed = true }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in dismissed = true }
    }
}
