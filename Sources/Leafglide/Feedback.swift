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
    var atTop = false
    var actionLabel: String? {
        if findTerm != nil { return L("文内查找", "Find in document") }
        return editorAction?.label
    }
    var dismissible: Bool {
        if case .choose = editorAction { return true }
        return findTerm != nil
    }
    var symbol: String {
        switch tone {
        case .success: "checkmark.circle.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .info: "info.circle.fill"
        }
    }
    var duration: Double {
        if findTerm != nil { return 7 }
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
                    if notice.findTerm != nil { desk.findMissingTarget(notice) }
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

struct QuietAction: ButtonStyle {
    var prominent = false
    @State private var hover = false
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 7).frame(minHeight: 26)
            .foregroundStyle(hover || configuration.isPressed ? Library.shared.tint : (prominent ? Color.primary : Color.primary.opacity(0.68)))
            .background(Library.shared.tint.opacity(configuration.isPressed ? 0.16 : hover ? 0.09 : 0),
                        in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
            .opacity(enabled ? 1 : 0.55)
            .onHover { [binding = $hover] in binding.wrappedValue = $0 }
    }
}
