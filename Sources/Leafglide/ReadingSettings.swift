import ReaderCore
import ReaderRendering
import SwiftUI

struct ReadingSettings: View {
    enum Pane { case reading, general, startup }
    @ObservedObject var library: Library
    @ObservedObject var desk: Desk
    @State var pane = Pane.reading
    @State private var cleared = false
    @State private var hovered: LaunchMode?
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(L("阅读设置", "Reading settings")).font(.headline)
                Spacer()
                if pane != .startup {
                    Button(L("还原默认值", "Reset")) { library.options = Options() }
                        .buttonStyle(ReaderAction(.quiet))
                        .help(L("保留外部编辑器、启动与记录偏好，重置其余设置", "Keep the editor, startup and history preferences. Reset other options."))
                }
            }.frame(height: 26)
            Picker(L("设置类别", "Preferences"), selection: $pane) {
                Text(L("阅读", "Reading")).tag(Pane.reading)
                Text(L("通用", "General")).tag(Pane.general)
                Text(L("启动与记录", "Startup & history")).tag(Pane.startup)
            }.pickerStyle(.segmented).labelsHidden().frame(maxWidth: .infinity, alignment: .leading)
                .onChange(of: pane) { _, _ in desk.confirmingHistoryClear = false }
            switch pane {
            case .reading: reading
            case .general: general
            case .startup: startup
            }
        }.padding(18).frame(width: library.compactSettings ? 376 : 436).frame(minHeight: 362, alignment: .top)
            .onExitCommand { desk.cancelSettings() }
    }
    private var reading: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker(L("外观", "Appearance"), selection: $library.options.theme) {
                Text(L("跟随系统", "System")).tag(0)
                Text(L("浅色", "Light")).tag(1)
                Text(L("深色", "Dark")).tag(2)
            }.labelsHidden().pickerStyle(.segmented).frame(maxWidth: .infinity, alignment: .leading)
            Picker(L("字体", "Font"), selection: $library.options.font) {
                Text(L("系统默认", "System")).tag("")
                ForEach(NSFontManager.shared.availableFontFamilies.sorted(), id: \.self) { Text($0).tag($0) }
            }
            row(L("字号", "Size"), $library.options.size, 12...28, 1, "\(Int(library.options.size)) pt")
            row(
                L("行高", "Line height"), $library.options.spacing, 1.3...2, 0.1,
                library.options.spacing.formatted(.number.locale(Locale(identifier: library.language.code)).precision(.fractionLength(1))))
            row(
                L("正文宽度", "Text width"), $library.options.width, 560...1200, 20,
                library.options.fullWidth ? L("自动", "Auto") : "\(Int(library.options.width))")
                .disabled(library.options.fullWidth)
            Toggle(L("正文铺满可用宽度", "Use full reading width"), isOn: $library.options.fullWidth)
                .help(L("源码始终使用可用宽度", "Source always uses the available width"))
            Divider()
            Toggle(L("保留源码换行", "Preserve soft breaks"), isOn: $library.options.preserve)
            Toggle(L("代码自动折行", "Wrap code"), isOn: $library.options.wrap)
        }
    }
    private var general: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle(L("显示隐藏文件", "Show hidden files"), isOn: $library.options.hidden)
            Toggle(L("在文件夹中显示并搜索 TXT 文件", "Show and search TXT files in folders"), isOn: $library.options.includeTXT)
            VStack(alignment: .leading, spacing: 4) {
                Toggle(L("自动加载外部 HTTPS 图片", "Load remote HTTPS images"), isOn: $library.options.remote)
                Text(L("开启后，图片服务器会收到请求并获知你的网络地址。",
                    "Image servers receive requests and your network address when enabled."))
                    .font(.callout).foregroundStyle(.secondary).padding(.leading, 22)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Picker(L("语言", "Language"), selection: $library.options.language) {
                Text(L("系统", "System")).tag(0)
                ForEach(ReaderLanguage.allCases, id: \.self) { language in
                    Text(verbatim: language.name).tag(language.rawValue)
                }
            }
            Picker(L("打开文件夹", "Open folder"), selection: $library.options.folderWindow) {
                Text(L("每次询问", "Ask every time")).tag(nil as FolderWindow?)
                Text(FolderWindow.current.title).tag(FolderWindow?.some(.current))
                Text(FolderWindow.new.title).tag(FolderWindow?.some(.new))
            }
            HStack {
                Text(L("外部编辑器", "External editor"))
                Text("⇧⌘E").font(.callout).foregroundStyle(.secondary)
                Spacer(minLength: 8)
                let name = library.editor?.name ?? L("每次询问", "Ask every time")
                Menu {
                    Button(L("选择应用…", "Choose application…")) {
                        desk.settings = false
                        DispatchQueue.main.async { desk.chooseEditor(for: .preference) }
                    }
                    if library.editor != nil {
                        Button(L("恢复每次询问", "Ask every time")) { library.editor = nil }
                    }
                } label: {
                    Text(name).lineLimit(1).truncationMode(.middle)
                }
                .frame(maxWidth: 168, alignment: .trailing).disabled(desk.editorRequest != nil)
                .accessibilityLabel(L("外部编辑器", "External editor")).accessibilityValue(name)
                .help(library.editor?.application.url.path ?? L("按 ⇧⌘E 时选择编辑器", "Choose an app when pressing ⇧⌘E"))
            }
            if !library.canSavePreferences {
                Text(L("设置文件只读，编辑器选择仅本次有效。", "Settings are read-only. The editor choice is temporary."))
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else if library.editorSave == .failed {
                HStack {
                    Label(L("未能保存编辑器设置", "Couldn’t save editor preference"), systemImage: "exclamationmark.triangle")
                    Spacer()
                    Button(L("重试", "Retry")) { library.persistEditor() }.buttonStyle(ReaderAction(.secondary))
                }.font(.callout)
            }
            Divider()
            HStack {
                Button(cleared ? L("已清理", "Cleared") : L("清理缓存", "Clear cache")) {
                    ReadingView.clearCaches()
                    SnapshotCache.shared.clear()
                    cleared = true
                }
                Spacer()
                Button(L("清除目录授权", "Forget folder grants")) { library.revoke() }
                    .help(
                        L(
                            "关闭所有文件夹树并清除目录授权，保留已打开的文档。",
                            "Close folder trees and forget folder grants. Open documents stay available."))
            }.buttonStyle(ReaderAction(.secondary)).controlSize(.small)
            Text(L("清除目录授权会关闭所有文件夹树。已打开的文档仍可阅读。",
                   "Forgetting folder grants closes all folder trees. Open documents stay available."))
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
    func row(
        _ name: String, _ value: Binding<Double>, _ range: ClosedRange<Double>, _ step: Double, _ title: String
    ) -> some View {
        HStack {
            Text(name).frame(width: library.compactSettings ? 68 : 110, alignment: .leading)
            Slider(
                value: Binding(
                    get: { max(range.lowerBound, value.wrappedValue) }, set: { value.wrappedValue = $0 }),
                in: range, step: step
            ).accessibilityLabel(name).disabled(value.wrappedValue == 0)
            Text(title).monospacedDigit().frame(width: 46, alignment: .trailing)
        }
    }
    @ViewBuilder private var startup: some View {
        if desk.confirmingHistoryClear {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        .accessibilityHidden(true)
                    Text(L("清除历史并停止记录？", "Clear history and stop saving?")).font(.headline)
                }
                Text(L("将清除所有窗口的最近列表、已存阅读位置、上次会话和最近关闭的标签。此操作无法撤销。",
                       "This clears recent files, saved reading positions, previous sessions and recently closed tabs in all windows. You can’t undo this."))
                Text(L("原文件、当前打开的标签、目录授权和编辑器选择会保留。",
                       "Your files, open tabs, folder grants and editor preference stay intact."))
                Text(L("以后重新开启记录时，仍然打开的文档会再次保存阅读位置。",
                       "If you turn history back on, reading positions for documents still open will be saved again."))
                    .foregroundStyle(.secondary).font(.callout)
                // Keep confirmation below the previous row, out of the path
                // of a double click on the history preference.
                Spacer(minLength: 8)
                Divider()
                HStack {
                    Spacer()
                    Button(L("取消", "Cancel")) { desk.confirmingHistoryClear = false }
                        .buttonStyle(ReaderAction(.secondary)).keyboardShortcut(.cancelAction)
                    Button(L("清除并停止记录", "Clear and stop saving"), role: .destructive) {
                        desk.confirmingHistoryClear = false
                        library.setLaunchMode(.noHistory)
                    }.buttonStyle(ReaderAction(.primary))
                }
            }.frame(minHeight: 256, alignment: .top)
        } else {
            VStack(alignment: .leading, spacing: 4) {
                choice(.resume, L("继续上次阅读", "Restore windows and tabs"),
                       L("恢复窗口、标签和文件夹，只加载活动文档。", "Restore folders too. Only active documents load."))
                choice(.start, L("显示起始页", "Show the start page"),
                       L("保留最近列表和阅读位置，不重开窗口和标签。", "Keep recent files and reading positions without reopening tabs."))
                choice(.noHistory, L("不保存阅读历史", "Don’t save reading history"),
                       L("不记录最近文件、阅读位置和会话。关闭标签后无法用 ⇧⌘T 恢复。", "Skip recent files, positions and sessions. Closed tabs can’t be reopened with ⇧⌘T."))
            }.disabled(library.launchSave == .saving || !library.canSavePreferences)
            Divider()
            if !library.canSavePreferences {
                Text(L("阅读记录只读，无法更改启动设置。", "The history file is read-only. Startup settings can’t be changed."))
                    .font(.callout)
            } else if library.launchSave == .failed {
                HStack {
                    Text(L("保存失败，旧记录可能仍在磁盘上。", "Save failed. Previous history may still be on disk."))
                        .foregroundStyle(.primary)
                    Spacer()
                    Button(L("重试", "Retry")) { library.setLaunchMode(library.launchMode) }.buttonStyle(ReaderAction(.secondary))
                }
            } else {
                Text(library.launchSave == .saving ? L("正在保存…", "Saving…") :
                    L("从 Finder 打开文件时，优先显示所选文件。", "Files opened from Finder always take priority."))
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
    }
    private func choice(_ mode: LaunchMode, _ title: String, _ detail: String) -> some View {
        let selected = mode == library.launchMode
        return Button {
            if mode == .noHistory && !selected {
                desk.confirmingHistoryClear = true
            } else {
                library.setLaunchMode(mode)
            }
        } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 16)).foregroundStyle(selected ? library.tint : Color.secondary)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).fontWeight(.medium)
                    Text(detail).font(.callout).foregroundStyle(Color.primary.opacity(0.74))
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }.padding(10).contentShape(Rectangle())
                .background(selected ? library.tint.opacity(0.1) : Color.primary.opacity(hovered == mode ? 0.055 : 0),
                            in: RoundedRectangle(cornerRadius: 7))
        }.buttonStyle(.plain).help(detail)
            .onHover { [binding = $hovered] inside in
                if inside { binding.wrappedValue = mode }
                else if binding.wrappedValue == mode { binding.wrappedValue = nil }
            }
            .accessibilityLabel(title).accessibilityValue(detail)
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
