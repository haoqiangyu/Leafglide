import ReaderRendering
import SwiftUI

struct Notice: Identifiable {
    enum Tone { case info, success, warning }
    enum EditorAction {
        case choose(Desk.EditorPurpose)
        case stop(UUID, sent: Bool)
        var label: String {
            switch self {
            case .choose: return L("重新选择…", "Choose another…")
            case .stop(_, true): return L("停止等待", "Stop waiting")
            case .stop(_, false): return L("取消", "Cancel")
            }
        }
    }
    let id = UUID()
    let text: String
    let tone: Tone
    var editorAction: EditorAction?
    var findTerm: String?
    var linkAddress: String?
    var atTop = false
    var actionLabel: String? {
        if linkAddress != nil { return L("复制链接地址", "Copy Link Address") }
        if findTerm != nil { return L("文内查找", "Find in document") }
        return editorAction?.label
    }
    var dismissible: Bool {
        if case .choose = editorAction { return true }
        return findTerm != nil || linkAddress != nil
    }
    var symbol: String {
        switch tone {
        case .success: "checkmark.circle.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .info: "info.circle.fill"
        }
    }
    var duration: Double {
        if findTerm != nil || linkAddress != nil { return 7 }
        if tone == .warning || text.count > 44 { return 4 }
        return 2.6
    }
}

extension ReadingView.CopyKind {
    var confirmation: String {
        switch self {
        case .text: L("已复制文本", "Text copied")
        case .spreadsheet: L("已复制整表，可粘贴到 Excel 或 Numbers", "Table copied for Excel or Numbers")
        case .markdownTable: L("已复制 Markdown 表格", "Markdown table copied")
        case .row: L("已复制整行", "Row copied")
        case .cell: L("已复制单元格", "Cell copied")
        case .code: L("已复制代码", "Code copied")
        case .diagram: L("已复制 Mermaid 源码", "Mermaid source copied")
        case .formula: L("已复制 TeX 公式", "TeX formula copied")
        case .path: L("已复制文件路径", "File path copied")
        case .link: L("已复制链接地址", "Link address copied")
        case .source: L("已复制 Markdown 原文", "Markdown source copied")
        case .metadata: L("已复制文档属性", "Document properties copied")
        }
    }
}

struct NoticeView: View {
    let notice: Notice
    let desk: Desk
    @Environment(\.colorScheme) private var scheme
    private var dark: Bool { scheme == .dark }
    private var ink: Color { dark ? Color(white: 0.09) : .white }
    private var icon: Color {
        if notice.tone == .warning {
            return dark ? Color(red: 0.63, green: 0.27, blue: 0.04) : Color(red: 1, green: 0.76, blue: 0.4)
        }
        return dark ? Color(red: 0.04, green: 0.37, blue: 0.29) : Color(red: 0.53, green: 0.92, blue: 0.78)
    }
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: notice.symbol).font(.system(size: 18)).foregroundStyle(icon).accessibilityHidden(true)
            Text(notice.text).font(.system(size: 14, weight: .semibold))
                .lineLimit(notice.actionLabel == nil ? nil : 3)
                .fixedSize(horizontal: false, vertical: true)
                .layoutPriority(-1)
            if let label = notice.actionLabel {
                Button {
                    if let address = notice.linkAddress {
                        if desk.notice?.id == notice.id { desk.copy(address, kind: .link) }
                    } else if notice.findTerm != nil { desk.findMissingTarget(notice) }
                    else { desk.performEditorAction(notice) }
                } label: {
                    Text(label).font(.system(size: 13, weight: .semibold))
                        .padding(.horizontal, 9).frame(minHeight: 28)
                        .background(ink.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).fixedSize()
                if notice.dismissible {
                    Button {
                        if desk.notice?.id == notice.id { desk.notice = nil }
                    } label: {
                        Image(systemName: "xmark").frame(width: 24, height: 24)
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel(L("关闭提示", "Dismiss message"))
                }
            }
        }
        .foregroundStyle(ink)
        .padding(.horizontal, 16).padding(.vertical, 12)
        .background(dark ? Color(white: 0.96) : Color(red: 0.08, green: 0.16, blue: 0.15),
                    in: RoundedRectangle(cornerRadius: 10))
        .shadow(color: .black.opacity(0.2), radius: 9, y: 3)
        .accessibilityElement(children: .contain)
        .allowsHitTesting(notice.actionLabel != nil)
    }
}

// Use one filled action for the main task, neutral buttons for other commands,
// and quiet labels for inline controls. Destructive actions keep their role.
// Keyboard shortcuts are independent of emphasis (e.g. Return dismisses a sheet).
struct ReaderAction: ButtonStyle {
    enum Emphasis { case primary, secondary, quiet, toolbar }
    let emphasis: Emphasis
    init(_ emphasis: Emphasis) { self.emphasis = emphasis }

    @State private var hover = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.colorScheme) private var scheme
    @Environment(\.controlSize) private var size
    @Environment(\.colorSchemeContrast) private var contrast

    func makeBody(configuration: Configuration) -> some View {
        let quiet = emphasis == .quiet || emphasis == .toolbar
        let filled = emphasis == .primary
        let small = quiet || size == .small || size == .mini
        let pressed = enabled && configuration.isPressed
        let active = enabled && (hover || pressed)
        let destructive = configuration.role == .destructive
        let accent = destructive ? Color(red: 0.76, green: 0.13, blue: 0.15) : Library.shared.tint
        let ink: Color = filled ? (scheme == .dark && !destructive ? .black : .white)
            : active ? accent : emphasis == .quiet ? .primary.opacity(0.72) : .primary
        let background: Color = filled ? accent : active ? accent.opacity(pressed ? 0.18 : 0.10)
            : quiet ? .clear : .primary.opacity(scheme == .dark ? 0.12 : 0.06)
        let shape = RoundedRectangle(cornerRadius: small ? 6 : 7, style: .continuous)
        return configuration.label
            .font(.system(size: small ? 12 : 13, weight: filled ? .semibold : .medium))
            .foregroundStyle(ink)
            .padding(.horizontal, small ? 7 : 12)
            .frame(minHeight: small ? 26 : 30)
            .background(background, in: shape)
            .overlay {
                if filled && active {
                    shape.fill(ink.opacity(pressed ? 0.18 : 0.08))
                } else if !filled && !quiet {
                    shape.strokeBorder(Color.primary.opacity(contrast == .increased ? 0.45 : 0.09))
                }
            }
            .contentShape(Rectangle())
            .opacity(enabled ? 1 : 0.5)
            .onHover { [binding = $hover] in binding.wrappedValue = $0 }
    }
}
