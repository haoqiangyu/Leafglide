import ReaderCore
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

extension Desk {
    func showMarkdownDefaults() {
        guard !defaultsOpen, window?.attachedSheet == nil else { return }
        if settings {
            settings = false
            DispatchQueue.main.async { [weak self] in self?.defaultsOpen = true }
        } else {
            defaultsOpen = true
        }
    }
}

@MainActor final class MarkdownDefaults: ObservableObject {
    typealias Assignment = (URL, UTType) async throws -> Void
    enum Outcome: Equatable { case changedTypes, changedApp, cancelled, notApplied }
    struct Row: Identifiable {
        let group: MarkdownFileType
        let application: URL?
        let isReader: Bool
        let icon: NSImage?
        let alternatives: [URL]
        var id: String { group.id }
        var extensions: String { group.suffixes.map { "." + $0 }.joined(separator: "  ") }
        var name: String {
            application?.deletingPathExtension().lastPathComponent ?? L("未设置", "Not set")
        }
    }

    private let application: URL
    private let groups: () -> [MarkdownFileType]
    private let current: (UTType) -> URL?
    private let candidates: (UTType) -> [URL]
    private let assign: Assignment
    @Published private(set) var rows = [Row]()
    @Published private(set) var changing: String?
    @Published private(set) var outcome: Outcome?
    @Published var tryingPreview = false
    private var requested: (type: UTType, target: URL)?

    init(application: URL = Bundle.main.bundleURL,
         groups: @escaping () -> [MarkdownFileType] = { MarkdownFileType.groups() },
         current: @escaping (UTType) -> URL? = { NSWorkspace.shared.urlForApplication(toOpen: $0) },
         candidates: @escaping (UTType) -> [URL] = { NSWorkspace.shared.urlsForApplications(toOpen: $0) },
         assign: @escaping Assignment = { try await NSWorkspace.shared.setDefaultApplication(at: $0, toOpen: $1) })
    {
        self.application = application
        self.groups = groups
        self.current = current
        self.candidates = candidates
        self.assign = assign
        refresh()
    }

    static func type(for ext: String) -> UTType? { MarkdownFileType.resolve(ext) }

    private func matches(_ url: URL?, _ target: URL) -> Bool {
        guard let url else { return false }
        if Paths.same(url, target) { return true }
        guard let identifier = Bundle(url: target)?.bundleIdentifier else { return false }
        return Bundle(url: url)?.bundleIdentifier == identifier
    }

    // Launch Services can list several copies of the same app. Keep the
    // preferred copy and never submit a path from a stale menu.
    private func alternatives(for type: UTType, current: URL?) -> [URL] {
        var seen = Set<String>()
        return candidates(type).filter { url in
            guard url.isFileURL, url.pathExtension.lowercased() == "app",
                  !matches(current, url), !matches(url, application) else { return false }
            return seen.insert(Bundle(url: url)?.bundleIdentifier ?? url.standardizedFileURL.path).inserted
        }
    }

    func refresh() {
        // Resolve an app icon once per distinct app, outside SwiftUI body.
        var icons = [URL: NSImage]()
        rows = groups().map { group in
            let url = group.type.flatMap(current)
            if let url, icons[url] == nil { icons[url] = NSWorkspace.shared.icon(forFile: url.path) }
            let choices = group.type.map { alternatives(for: $0, current: url) } ?? []
            return Row(group: group, application: url, isReader: matches(url, application),
                       icon: url.flatMap { icons[$0] }, alternatives: choices)
        }
        if let requested, rows.contains(where: { $0.group.type == requested.type && matches($0.application, requested.target) }) {
            self.requested = nil
            outcome = nil
        }
    }

    func choose(_ row: Row, other: URL? = nil) async {
        let target = other ?? application
        guard changing == nil, let type = row.group.type, !matches(row.application, target) else { return }
        // The user may install another editor while this sheet is open.
        // Do not assign a different group from the one shown at click time.
        refresh()
        guard let latest = rows.first(where: { $0.group == row.group }) else {
            outcome = .changedTypes
            return
        }
        guard !matches(latest.application, target) else { return }
        guard latest.application == row.application,
              other == nil || (row.alternatives.contains(target) && latest.alternatives.contains(target))
        else {
            outcome = .changedApp
            return
        }
        guard target.pathExtension.lowercased() == "app" else { outcome = .notApplied; return }
        changing = row.id
        requested = (type, target)
        outcome = nil
        var cancelled = false
        do {
            try await assign(target, type)
        } catch {
            let e = error as NSError
            cancelled = error is CancellationError || (e.domain == NSCocoaErrorDomain && e.code == NSUserCancelledError)
                || (e.domain == NSOSStatusErrorDomain && e.code == -128)
        }
        changing = nil
        refresh()
        if requested != nil { outcome = cancelled ? .cancelled : .notApplied }
    }
}

struct MarkdownDefaultsView: View {
    static var title: String { L("默认打开与空格预览", "Default app and Quick Look") }
    static var commandTitle: String { title + "…" }
    static var previewInstructions: String {
        if #available(macOS 15, *) {
            return L("在「通用 → 登录项与扩展 → 快速查看」中开启 Leafglide。",
                     "Enable Leafglide under General → Login Items & Extensions → Quick Look.")
        }
        return L("在「隐私与安全性 → 扩展 → 快速查看」中开启 Leafglide。",
                 "Enable Leafglide under Privacy & Security → Extensions → Quick Look.")
    }
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model: MarkdownDefaults
    private let guide: URL?
    init(model: MarkdownDefaults? = nil,
         guide: URL? = Bundle.main.url(forResource: Library.shared.chinese ? "使用指南" : "Getting Started", withExtension: "md"))
    {
        _model = StateObject(wrappedValue: model ?? MarkdownDefaults())
        self.guide = guide
    }
    @State private var settingsUnavailable = false
    private var tint: Color { Library.shared.tint }

    var body: some View {
        Group {
            if model.tryingPreview {
                SystemPreviewDemo(back: { model.tryingPreview = false }, settings: openSettings, guide: guide)
            } else {
                preferences
            }
        }
        .frame(width: 534)
        .background(Color(nsColor: .windowBackgroundColor))
        .tint(tint)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.refresh()
        }
        .onExitCommand {
            if model.tryingPreview { model.tryingPreview = false } else { dismiss() }
        }
    }

    private var preferences: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(Self.title).font(.title2.bold())
            VStack(alignment: .leading, spacing: 7) {
                Label(L("双击打开", "Double-click in Finder"), systemImage: "doc").font(.headline)
                VStack(spacing: 0) {
                    ForEach(model.rows) { row in
                        if row.id != model.rows.first?.id { Divider().padding(.horizontal, 12) }
                        association(row)
                    }
                }
                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.1), lineWidth: 1))
                status.font(.callout).fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            VStack(alignment: .leading, spacing: 8) {
                Label(L("空格预览", "Quick Look with Space"), systemImage: "eye").font(.headline)
                Text(Self.previewInstructions).fixedSize(horizontal: false, vertical: true)
                Text(L("预览可单独开启，不会更改双击打开的应用。",
                       "Quick Look works independently of your default app."))
                    .font(.callout).foregroundStyle(.secondary)
            }
            HStack {
                Button(L("配置快速查看…", "Quick Look settings…"), action: openSettings)
                    .help(Self.previewInstructions)
                Button(L("试用预览", "Try Quick Look")) { model.tryingPreview = true }
                    .disabled(model.changing != nil)
                Spacer()
                Button(L("完成", "Done")) { dismiss() }.keyboardShortcut(.defaultAction)
            }
            if settingsUnavailable {
                Text(L("请手动打开系统设置。", "Open System Settings manually.")).foregroundStyle(.secondary)
            }
        }.padding(22)
    }

    private func association(_ row: MarkdownDefaults.Row) -> some View {
        HStack(spacing: 8) {
            Text(row.extensions).font(.system(size: 13, weight: .medium, design: .monospaced))
                .frame(minWidth: 134, alignment: .leading).fixedSize()
            if row.group.type == nil {
                Spacer()
                Text(L("请在访达中设置", "Set in Finder")).foregroundStyle(.secondary)
            } else {
                if let icon = row.icon {
                    Image(nsImage: icon).resizable()
                        .frame(width: 20, height: 20).accessibilityHidden(true)
                }
                if row.alternatives.isEmpty {
                    Text(row.name).lineLimit(1).truncationMode(.middle)
                        .help(row.application?.path ?? row.name)
                } else {
                    Menu {
                        Text(L("更改默认打开应用", "Change default application"))
                        if row.application != nil {
                            Label(row.name, systemImage: "checkmark")
                        }
                        if !row.isReader {
                            Button("Leafglide") { Task { await model.choose(row) } }
                        }
                        Divider()
                        ForEach(row.alternatives, id: \.self) { url in
                            Button(url.deletingPathExtension().lastPathComponent) {
                                Task { await model.choose(row, other: url) }
                            }.help(url.path)
                        }
                    } label: {
                        Text(row.name).lineLimit(1).truncationMode(.middle)
                    }
                    .frame(maxWidth: 194, alignment: .leading)
                    .disabled(model.changing != nil)
                    .accessibilityLabel(L("更改 \(row.extensions) 的默认应用", "Default app for \(row.extensions)"))
                    .accessibilityValue(row.name)
                    .help(row.application?.path ?? row.name)
                }
                Spacer(minLength: 0)
                if model.changing == row.id {
                    ActivityIndicator(operation: .refresh).accessibilityHidden(true)
                    Text(L("等待确认…", "Confirming…")).foregroundStyle(.secondary)
                } else if row.isReader {
                    Label(L("已设为默认", "Default"), systemImage: "checkmark.circle.fill")
                        .foregroundStyle(tint).fixedSize()
                } else {
                    Button(L("设为 Leafglide", "Use Leafglide")) { Task { await model.choose(row) } }
                        .disabled(model.changing != nil).fixedSize()
                        .accessibilityLabel(L("将 \(row.extensions) 设为用 Leafglide 打开",
                                              "Use Leafglide for \(row.extensions)"))
                }
            }
        }.padding(.horizontal, 12).frame(height: 38)
    }

    @ViewBuilder private var status: some View {
        if model.outcome == .notApplied {
            Label(L("未能更改。请在访达选中文件按 ⌘I，通过「打开方式」→「全部更改」设置。",
                    "Couldn’t change the default. In Finder, select a file, press ⌘I and use Open with → Change All."),
                  systemImage: "exclamationmark.triangle")
        } else if model.rows.contains(where: { $0.group.type == nil }) && model.outcome == nil {
            Text(L("在访达选中文件按 ⌘I，在「打开方式」中选择 Leafglide，再点「全部更改」。",
                   "Select a file in Finder and press ⌘I. Under Open with, choose Leafglide, then Change All."))
        } else if model.outcome == .cancelled {
            Text(L("已取消，默认应用未更改。", "Cancelled. Your default app is unchanged.")).foregroundStyle(.secondary)
        } else if model.outcome == .changedApp {
            Text(L("默认应用刚刚更改，请确认后再设置。", "The default app changed. Check it before trying again."))
        } else if model.outcome == .changedTypes {
            Text(L("系统文件类型已变化，请确认新的分组后再设置。", "File types changed. Check the updated groups before trying again."))
        } else {
            Text(L("同一行的扩展名会一起更改，不影响 .txt 文件。",
                   "Extensions on the same row change together. This leaves .txt files alone.")).foregroundStyle(.secondary)
        }
    }

    private func openSettings() {
        settingsUnavailable = false
        if #available(macOS 15, *) {
            SMAppService.openSystemSettingsLoginItems()
            return
        }
        let workspace = NSWorkspace.shared
        if let url = URL(string: "x-apple.systempreferences:com.apple.ExtensionsPreferences"),
            workspace.open(url) { return }
        settingsUnavailable = workspace.urlForApplication(withBundleIdentifier: "com.apple.systempreferences")
            .map { !workspace.open($0) } ?? true
        if settingsUnavailable { model.tryingPreview = false }
    }
}
