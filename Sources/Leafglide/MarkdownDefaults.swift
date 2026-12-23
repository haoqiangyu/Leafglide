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
    @Published var showAssociations = false {
        didSet { refresh() }
    }

    var isDefault: Bool { !rows.isEmpty && rows.allSatisfy(\.isReader) }
    var canSetDefault: Bool { rows.contains { $0.group.type != nil && !$0.isReader } }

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

    static func shouldSuggestDefaultReader() -> Bool {
        guard let type = type(for: "md"),
              let current = NSWorkspace.shared.urlForApplication(toOpen: type) else { return false }
        return !matches(current, Bundle.main.bundleURL)
    }

    private static func matches(_ url: URL?, _ target: URL) -> Bool {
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
                  !Self.matches(current, url), !Self.matches(url, application) else { return false }
            return seen.insert(Bundle(url: url)?.bundleIdentifier ?? url.standardizedFileURL.path).inserted
        }
    }

    func refresh() {
        // Resolve an app icon once per distinct app, outside SwiftUI body.
        var icons = [URL: NSImage]()
        rows = groups().map { group in
            let url = group.type.flatMap(current)
            if showAssociations, let url, icons[url] == nil { icons[url] = NSWorkspace.shared.icon(forFile: url.path) }
            let choices = showAssociations ? (group.type.map { alternatives(for: $0, current: url) } ?? []) : []
            return Row(group: group, application: url, isReader: Self.matches(url, application),
                       icon: url.flatMap { icons[$0] }, alternatives: choices)
        }
        if let requested, rows.contains(where: { $0.group.type == requested.type && Self.matches($0.application, requested.target) }) {
            self.requested = nil
            outcome = nil
        }
    }

    // macOS confirms one content type at a time. Keep the original snapshot
    // so a changed association cannot silently become the next request.
    func makeDefault() async {
        guard changing == nil else { return }
        let pending = rows.filter { $0.group.type != nil && !$0.isReader }
        for row in pending {
            guard !Task.isCancelled else { return }
            await choose(row)
            guard outcome == nil else { return }
        }
    }

    func choose(_ row: Row, other: URL? = nil) async {
        let target = other ?? application
        guard changing == nil, let type = row.group.type, !Self.matches(row.application, target) else { return }
        requested = nil
        outcome = nil
        // The user may install another editor while this sheet is open.
        // Do not assign a different group from the one shown at click time.
        refresh()
        guard let latest = rows.first(where: { $0.group == row.group }) else {
            outcome = .changedTypes
            return
        }
        guard !Self.matches(latest.application, target) else { return }
        guard latest.application == row.application,
              other == nil || (row.alternatives.contains(target) && latest.alternatives.contains(target))
        else {
            outcome = .changedApp
            return
        }
        guard target.pathExtension.lowercased() == "app" else { outcome = .notApplied; return }
        changing = row.id
        requested = (type, target)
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

struct MarkdownSetupHint: View {
    @ObservedObject var desk: Desk
    @AppStorage("setup.nextReminder") private var nextReminder = 0.0
    @State private var suggestDefault = false
    @State private var now = Date()

    private func refresh() {
        now = Date()
        guard now.timeIntervalSince1970 >= nextReminder, !desk.defaultsOpen else { return }
        suggestDefault = MarkdownDefaults.shouldSuggestDefaultReader()
    }

    var body: some View {
        VStack(spacing: 0) {
            if suggestDefault, now.timeIntervalSince1970 >= nextReminder {
                HStack(spacing: 10) {
                    Image(systemName: "doc.text")
                        .foregroundStyle(desk.library.tint).accessibilityHidden(true)
                    Text(L("将 Leafglide 设为默认 Markdown 阅读器。", "Make Leafglide your default Markdown reader."))
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button(L("设置…", "Set up…")) { desk.showMarkdownDefaults() }
                        .buttonStyle(ReaderAction(.primary)).controlSize(.small).fixedSize()
                    Tool("xmark", nextReminder == 0 ? L("一周后提醒我", "Remind me in a week")
                        : L("不再提醒", "Don’t show again")) {
                        let next = nextReminder == 0 ? Date().addingTimeInterval(7 * 86400) : Date.distantFuture
                        nextReminder = next.timeIntervalSince1970
                    }
                }
                .font(.callout)
                .padding(.horizontal, 16).padding(.vertical, 6)
                .background(desk.library.tint.opacity(0.075))
            }
        }
        .frame(maxWidth: .infinity)
        .onAppear(perform: refresh)
        .onChange(of: desk.defaultsOpen) { _, open in if !open { refresh() } }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refresh()
        }
    }
}

struct MarkdownDefaultsView: View {
    static var title: String { L("默认应用与快速查看", "Default app & Quick Look") }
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
    init(model: MarkdownDefaults? = nil) {
        _model = StateObject(wrappedValue: model ?? MarkdownDefaults())
    }
    @State private var settingsUnavailable = false
    private var tint: Color { Library.shared.tint }

    var body: some View {
        preferences
            .frame(width: Library.shared.compactSettings ? 534 : 610)
            .fixedSize(horizontal: false, vertical: true)
            .background(Color(nsColor: .windowBackgroundColor))
            .tint(tint)
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                model.refresh()
            }
            .interactiveDismissDisabled(model.changing != nil)
            .onExitCommand { if model.changing == nil { dismiss() } }
    }

    private var preferences: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(Self.title).font(.title2.bold())
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 12) {
                    symbol("doc.text")
                    VStack(alignment: .leading, spacing: 1) {
                        Text(L("Markdown 文件", "Markdown files")).font(.headline)
                        Button {
                            model.showAssociations.toggle()
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: model.showAssociations ? "chevron.down" : "chevron.forward")
                                    .font(.caption.bold()).frame(width: 10).accessibilityHidden(true)
                                Text(L("按扩展名设置", "Set by file extension"))
                            }
                        }
                        .buttonStyle(ReaderAction(.quiet)).padding(.leading, -7)
                        .accessibilityAddTraits(model.showAssociations ? .isSelected : [])
                        .disabled(model.changing != nil)
                    }
                    Spacer(minLength: 0)
                    if model.changing != nil {
                        confirming
                    } else if model.isDefault {
                        defaultLabel
                    } else if model.canSetDefault {
                        Button(L("设为默认", "Set as default")) {
                            Task { await model.makeDefault() }
                        }
                        .buttonStyle(ReaderAction(.primary)).fixedSize()
                    } else {
                        Text(L("请在访达中设置", "Set in Finder")).foregroundStyle(.secondary)
                    }
                }
                if model.showAssociations {
                    VStack(spacing: 0) {
                        ForEach(model.rows) { row in
                            if row.id != model.rows.first?.id { Divider().padding(.horizontal, 12) }
                            association(row)
                        }
                    }
                    .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.1), lineWidth: 1))
                }
                status.font(.callout).fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            HStack(alignment: .top, spacing: 12) {
                symbol("eye")
                VStack(alignment: .leading, spacing: 5) {
                    Text(L("快速查看", "Quick Look")).font(.headline)
                    Text(L("在访达选中 Markdown 文件，按空格即可预览。", "Select a Markdown file in Finder and press Space."))
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Button(L("打开系统设置…", "Quick Look settings…"), action: openSettings)
                    .buttonStyle(ReaderAction(.secondary)).fixedSize()
                    .disabled(model.changing != nil)
                    .help(Self.previewInstructions)
            }
            .padding(.bottom, -10)
            Text(Self.previewInstructions).font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true).padding(.leading, 36)
            if settingsUnavailable {
                Text(L("请手动打开系统设置。", "Open System Settings manually.")).foregroundStyle(.secondary)
            }
            Divider()
            HStack {
                Spacer()
                Button(L("完成", "Done")) { dismiss() }
                    .buttonStyle(ReaderAction(model.canSetDefault ? .secondary : .primary))
                    .keyboardShortcut(.defaultAction)
                    .disabled(model.changing != nil)
            }
        }.padding(22)
    }

    private func symbol(_ name: String) -> some View {
        Image(systemName: name).font(.system(size: 18)).frame(width: 24)
            .foregroundStyle(tint).accessibilityHidden(true)
    }

    @ViewBuilder private var confirming: some View {
        ActivityIndicator(operation: .refresh).accessibilityHidden(true)
        Text(L("等待确认…", "Confirming…")).foregroundStyle(.secondary)
    }

    private var defaultLabel: some View {
        Label(L("已设为默认", "Default"), systemImage: "checkmark.circle.fill")
            .foregroundStyle(tint).fixedSize()
    }

    private func association(_ row: MarkdownDefaults.Row) -> some View {
        HStack(spacing: 12) {
            Text(verbatim: row.extensions)
                .environment(\.layoutDirection, .leftToRight)
                .font(.system(size: 12, weight: .medium, design: .monospaced))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if row.group.type == nil {
                Text(L("请在访达中设置", "Set in Finder")).foregroundStyle(.secondary)
            } else if row.isReader && row.alternatives.isEmpty {
                defaultLabel
            } else {
                Menu {
                    if row.application != nil {
                        Label(row.name, systemImage: "checkmark")
                    }
                    if !row.isReader {
                        Button("Leafglide") { Task { await model.choose(row) } }
                    }
                    ForEach(row.alternatives, id: \.self) { url in
                        Button(url.deletingPathExtension().lastPathComponent) {
                            Task { await model.choose(row, other: url) }
                        }.help(url.path)
                    }
                } label: {
                    HStack(spacing: 6) {
                        if let icon = row.icon {
                            Image(nsImage: icon).resizable().frame(width: 17, height: 17).accessibilityHidden(true)
                        }
                        Text(row.name).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.up.chevron.down").font(.caption.bold())
                            .foregroundStyle(.secondary).accessibilityHidden(true)
                    }.frame(width: 174)
                }
                .menuStyle(.button).menuIndicator(.hidden)
                .buttonStyle(ReaderAction(.secondary)).controlSize(.small)
                .disabled(model.changing != nil)
                .accessibilityLabel(L("更改 \(row.extensions) 的默认应用", "Default app for \(row.extensions)"))
                .accessibilityValue(row.name)
                .help(row.application?.path ?? row.name)
            }
        }.padding(.horizontal, 12).padding(.vertical, 4).frame(minHeight: 38)
    }

    @ViewBuilder private var status: some View {
        if model.outcome == .notApplied {
            Label(L("未能更改。请在访达选中文件按 ⌘I，通过「打开方式」→「全部更改」设置。",
                    "Couldn’t change the default. In Finder, select a file, press ⌘I and use Open with → Change All."),
                  systemImage: "exclamationmark.triangle")
        } else if model.rows.contains(where: { $0.group.type == nil }) && model.outcome == nil && (model.showAssociations || !model.canSetDefault) {
            Text(L("在访达选中文件按 ⌘I，在「打开方式」中选择 Leafglide，再点「全部更改」。",
                   "Select a file in Finder and press ⌘I. Under Open with, choose Leafglide, then Change All."))
        } else if model.outcome == .cancelled {
            Text(L("已取消。已确认的更改仍然有效。", "Cancelled. Confirmed changes still apply.")).foregroundStyle(.secondary)
        } else if model.outcome == .changedApp {
            Text(L("默认应用刚刚更改，请确认后再设置。", "The default app changed. Check it before trying again."))
        } else if model.outcome == .changedTypes {
            Text(L("系统文件类型已变化，请确认新的分组后再设置。", "File types changed. Check the updated groups before trying again."))
        } else if model.showAssociations && model.rows.count > 1 {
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
    }
}
