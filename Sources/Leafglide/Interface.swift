import ReaderCore
import ReaderRendering
import SwiftUI
import UniformTypeIdentifiers

extension View {
    // The borderless AppKit menu button accumulates observations on
    // reattachment and filtered images while disabled. Keep Menu semantics
    // and render the label using the same plain button style as nearby tools.
    func iconMenuStyle() -> some View {
        menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
    }

    func presented(_ visible: Bool) -> some View {
        opacity(visible ? 1 : 0).disabled(!visible).allowsHitTesting(visible).accessibilityHidden(!visible)
    }
}

struct Root: View {
    @ObservedObject var d: Desk
    @ObservedObject var library = Library.shared
    @State private var dragging = false
    @State private var mountedWelcome = false
    @State private var mountedSidebar = false
    @State private var retiringOutline = false
    @State private var mountedJump = false
    @State private var mountedTabs = false
    @Environment(\.accessibilityReduceMotion) private var reducedMotion
    var body: some View {
        VStack(spacing: 0) {
            Toolbar(d: d)
            Divider()
            let available = d.sidebarAvailable
            let visible = d.sidebar || d.showingResults
            let side = available && d.sidebarVisible && !d.showingResults
            let outline = side || (available && retiringOutline && !visible && !reducedMotion)
            SidebarSplit(available: available, visible: visible, preferredWidth: $d.sidebarWidth,
                         preview: $d.sidebarPreview, canPreview: d.jump == nil && !dragging && !d.defaultsOpen && !d.settings,
                         collapse: d.toggleSidebar) {
                // Keep the segmented control attached across document closes.
                // Rebuilding it leaves AppKit observation contexts on macOS 27.
                ZStack {
                    if outline || mountedSidebar {
                        Sidebar(d: d, visible: outline).presented(outline).hideHints(!side)
                            .onAppear { mountedSidebar = true }
                    }
                    if d.usedResults {
                        FindResults(d: d).presented(d.showingResults).hideHints(!d.showingResults)
                    }
                }
                .task(id: side) {
                    if side {
                        retiringOutline = true
                    } else {
                        if !reducedMotion && available { try? await Task.sleep(for: .milliseconds(210)) }
                        if !Task.isCancelled { retiringOutline = false }
                    }
                }
            } detail: {
                VStack(spacing: 0) {
                    // Keep the native scroll container attached after first
                    // use. Repeatedly removing it leaves AppKit observers.
                    let showsTabs = d.showsTabs
                    if showsTabs || mountedTabs {
                        Tabs(d: d).presented(showsTabs)
                            .frame(height: showsTabs ? 44 : 0).clipped()
                            .onAppear { mountedTabs = true }
                    }
                    if showsTabs { Divider() }
                    if d.displayedURL != nil && (d.find || d.active.usedFind) {
                        FindBar(d: d).id(d.active.id).presented(d.find).hideHints(!d.find)
                            .frame(height: d.find ? (d.lineInput == nil ? 42 : 80) : 0).clipped()
                        if d.find { Divider() }
                    }
                    if d.doc == nil && d.needsBanner {
                        Banner(d: d)
                    }
                    if let doc = d.doc {
                        RemoteImageBar(desk: d, library: library, document: doc)
                    }
                    documentArea
                    if d.doc != nil && d.needsBanner && !d.statusInTitle {
                        Banner(d: d)
                    }
                    if d.doc != nil && d.active.followState.visible {
                        Divider()
                        FollowBar(desk: d)
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(library.dark ? Color(white: 0.112) : Color.white)
        .toolbarHints(enabled: d.jump == nil && !d.settings && !d.defaultsOpen && d.review == nil && !dragging)
        .accessibilityHidden(d.jump != nil)
        .overlay(alignment: .top) {
            if d.jump != nil || mountedJump {
                JumpOverlay(session: d.jump ?? .inactive)
                    .toolbarHints(enabled: d.jump != nil)
                    .presented(d.jump != nil)
                    .onAppear { mountedJump = true }
            }
        }
        .overlay {
            if dragging { FileDropTarget().allowsHitTesting(false) }
        }
        .onDrop(of: [UTType.fileURL], isTargeted: $dragging) { providers in
            d.drop(providers)
            return true
        }
        .onChange(of: library.options) { old, new in
            d.window?.appearance = new.theme == 0 ? nil : NSAppearance(named: new.theme == 1 ? .aqua : .darkAqua)
            if old.showSelectionToolbar != new.showSelectionToolbar {
                d.reader.setSelectionToolbarEnabled(new.showSelectionToolbar)
                d.stream?.viewer?.setSelectionToolbarEnabled(new.showSelectionToolbar)
            }
            if old.imagePolicy != new.imagePolicy {
                // Don't let a superseded one-time grant survive revoking trust.
                for tab in d.tabs where !tab.imageSites.isEmpty {
                    tab.imageSites = tab.imageSites.filter { !old.imagePolicy.allows($0) && !new.imagePolicy.allows($0) }
                }
            }
            if old.preserve != new.preserve { d.load(reparse: true) }
            if old.hidden != new.hidden || old.includeTXT != new.includeTXT { d.folder.schedule() }
            if d.globalSearchVisible && (old.hidden != new.hidden || old.includeTXT != new.includeTXT || old.preserve != new.preserve || old.language != new.language) {
                d.jump?.refreshGlobalSearch()
            }
            // Mounted file, outline and results panes observe the desk.
            // Their native views also need fresh appearance inputs.
            if old.language != new.language || old.theme != new.theme { d.objectWillChange.send() }
            d.render()
        }
        .onAppear {
            d.window?.appearance =
                library.options.theme == 0
                ? nil : NSAppearance(named: library.options.theme == 1 ? .aqua : .darkAqua)
        }
        .sheet(isPresented: $d.defaultsOpen) { MarkdownDefaultsView() }
        .tint(library.tint)
        .environment(\.colorScheme, library.dark ? .dark : .light)
        .environment(\.locale, Locale(identifier: library.language.code))
        .environment(\.layoutDirection, library.language.rightToLeft ? .rightToLeft : .leftToRight)
        .ignoresSafeArea()
    }
    // Keep notices centered on the reading pane, clear of the sidebar,
    // tabs and bottom actions. Only the notice fades during a copy.
    private var documentArea: some View {
        VStack(spacing: 0) {
            let home = d.active.url == nil
            if home || mountedWelcome {
                // Reuse the scroll container only after its first appearance.
                // Hidden rows must release their bookmarks and menu actions.
                if home { MarkdownSetupHint(desk: d) }
                Welcome(d: d, visible: home).presented(home)
                    .frame(height: home ? nil : 0).clipped()
                    .onAppear { mountedWelcome = true }
            }
            if let doc = d.doc {
                if !d.source, let front = doc.metadata { Metadata(d: d, text: front) }
                if doc.source.size == 0 {
                    empty("doc", L("此文档为空", "This document is empty"))
                } else if !d.source && doc.blocks.isEmpty {
                    empty("text.alignleft", L("没有可显示的正文", "No visible text"))
                }
            } else if let stream = d.stream {
                StreamPage(document: stream, desk: d).id(stream.id)
                    .frame(maxWidth: .infinity, maxHeight: .infinity).clipped()
            } else if !d.error.isEmpty {
                VStack(spacing: 16) {
                    Image(systemName: "doc.badge.ellipsis").font(.system(size: 44, weight: .light))
                        .foregroundStyle(.secondary)
                    Text(d.active.name).font(.title2.bold())
                    HStack {
                        if d.canLocate { Button(L("重新定位…", "Locate…")) { d.locate() } }
                        if d.accessIssue != .missing {
                            Button(library.editorTitle) { d.editor() }.disabled(d.editorRequest != nil)
                        }
                        Button(L("关闭标签", "Close tab")) { d.closeTab(d.active) }
                    }.buttonStyle(ReaderAction(.secondary))
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if !home {
                Spacer().frame(maxWidth: .infinity)
            }
            let readable = d.doc.map { $0.source.size > 0 && (d.source || !$0.blocks.isEmpty) } ?? false
            NativePage(scroll: d.reader.scrollView)
                .id(ObjectIdentifier(d.reader.scrollView))
                .presented(readable).frame(height: readable ? nil : 0).clipped()
        }
        .overlay {
            ZStack {
                if let notice = d.editorWait ?? d.notice {
                    NoticeView(notice: notice, desk: d).id(notice.id)
                        .frame(maxWidth: 470).padding(.horizontal, 24).padding(.vertical, 22)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: notice.atTop ? .top : .bottom)
                        .transition(.opacity)
                }
            }
            .animation(reducedMotion ? nil : .easeOut(duration: 0.14), value: (d.editorWait ?? d.notice)?.id)
            // Fade messages within a reader. A new document, including
            // history navigation in the same tab, drops the previous layer.
            .id(ObjectIdentifier(d.reader))
        }
    }
    func empty(_ icon: String, _ title: String) -> some View {
        VStack(spacing: 14) {
            Image(systemName: icon).font(.largeTitle)
            Text(title)
        }
        .foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Keep the destination visible even if the pointer is carrying a stack of files.
struct FileDropTarget: View {
    var body: some View {
        let accent = Library.shared.tint
        RoundedRectangle(cornerRadius: 11)
            .strokeBorder(accent, lineWidth: 3)
            .background(accent.opacity(0.045))
            .overlay(alignment: .bottom) {
                HStack(spacing: 12) {
                    Image(systemName: "tray.and.arrow.down.fill")
                        .font(.system(size: 22)).foregroundStyle(accent)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(L("松开以打开", "Drop to open")).font(.system(size: 14, weight: .semibold))
                        Text(L("支持 Markdown、TXT 和文件夹", "Markdown, TXT, and folders"))
                            .font(.callout).foregroundStyle(.primary.opacity(0.75))
                    }
                }
                .padding(.horizontal, 18).padding(.vertical, 12)
                .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
                .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(accent.opacity(0.38)) }
                .shadow(color: .black.opacity(0.15), radius: 9, y: 3)
                .accessibilityElement(children: .combine)
                .padding(.bottom, 42)
            }
    }
}

private struct NativePage: NSViewRepresentable {
    let scroll: ReaderScroller
    func makeNSView(context: Context) -> ReaderScroller { scroll }
    func updateNSView(_ nsView: ReaderScroller, context: Context) {}
    // The reader fills the space remaining below the toolbar. Its intrinsic
    // size must never be derived from transient TextKit views while scrolling.
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: ReaderScroller, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions(by: CGSize(width: 640, height: 480))
    }
}
// Hover responders can survive a removed control. Capture only the
// binding so they cannot retain a button action and its search session.
struct Tool: View {
    let icon: String, title: String, action: () -> Void
    let shortcut: ToolbarKey?
    @State private var hover = false
    @Environment(\.isEnabled) private var enabled
    init(_ icon: String, _ title: String, shortcut: ToolbarKey? = nil, _ action: @escaping () -> Void) {
        self.shortcut = shortcut
        self.icon = icon
        self.title = title
        self.action = action
    }
    var body: some View {
        let button = Button(action: action) {
            Group {
                if icon == "textformat.size" {
                    Text("Aa").font(.system(size: 15, weight: .medium, design: .serif))
                } else {
                    Image(systemName: icon).font(.system(size: 14, weight: .medium))
                }
            }.frame(width: 29, height: 28)
                .background(
                    hover && enabled ? Color.primary.opacity(0.07) : .clear, in: RoundedRectangle(cornerRadius: 6)
                )
                .contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { [binding = $hover] in binding.wrappedValue = $0 }.accessibilityLabel(title)
        if let shortcut {
            button.toolbarHint(title, shortcut)
        } else {
            button.help(title)
        }
    }
}
struct MatchCaseButton: View {
    let selected: Bool
    var shortcut: ToolbarKey = .matchCase
    let action: () -> Void

    var body: some View {
        Tool("textformat.size", L("区分大小写", "Match case"), shortcut: shortcut, action)
            .foregroundStyle(selected ? Library.shared.tint : Color.secondary)
            .background(selected ? Library.shared.tint.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 6))
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct SidebarGlyph: View {
    let pinned: Bool

    var body: some View {
        RoundedRectangle(cornerRadius: 3, style: .continuous)
            .stroke(lineWidth: 1.3)
            .frame(width: 16, height: 13)
            .overlay(alignment: .leading) {
                let bar = RoundedRectangle(cornerRadius: 1.25, style: .continuous)
                Group {
                    if pinned { bar.fill() }
                    else { bar.strokeBorder(lineWidth: 1) }
                }
                .frame(width: 3.5, height: 8)
                .padding(.leading, 2.5)
            }
    }
}

// Use the window's standard zoom so AppKit remembers the unzoomed frame
// independently for every window, including changes via the Window menu.
private struct WindowDragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> Surface { Surface(frame: .zero) }
    func updateNSView(_ view: Surface, context: Context) {}

    final class Surface: NSView {
        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func hitTest(_ point: NSPoint) -> NSView? {
            // Let SwiftUI handle the filename's context menu.
            if let event = NSApp.currentEvent,
               event.type == .rightMouseDown || (event.type == .leftMouseDown && event.modifierFlags.contains(.control)) {
                return nil
            }
            return super.hitTest(point)
        }

        override func mouseDown(with event: NSEvent) {
            guard let window, window.attachedSheet == nil, !window.styleMask.contains(.fullScreen) else { return }
            if event.clickCount == 2 {
                window.zoom(nil)
            } else if event.clickCount == 1 {
                window.performDrag(with: event)
            }
        }
    }
}

private struct Toolbar: View {
    @ObservedObject var d: Desk
    @ObservedObject var library = Library.shared
    var body: some View {
        HStack(spacing: 5) {
            let available = d.sidebarAvailable
            let pinned = available && (d.sidebar || d.showingResults)
            let toggleTitle = L("显示/隐藏侧边栏", "Toggle sidebar")
            Button { d.toggleSidebar() } label: {
                SidebarGlyph(pinned: pinned).frame(width: 29, height: 28).contentShape(Rectangle())
            }.buttonStyle(.plain)
                .toolbarHint(toggleTitle, .sidebar, highlight: true)
                .accessibilityLabel(toggleTitle)
                .disabled(!available)
                .accessibilityAddTraits(pinned ? .isSelected : [])
            Tool("chevron.backward", L("后退", "Back"), shortcut: .back) { d.history(true) }
                .disabled(d.active.back.isEmpty)
                .contextMenu {
                    Button(L("查看后退历史…", "Show back history…")) { d.openJumpHistory(.back) }
                        .disabled(d.active.back.isEmpty)
                }
                .accessibilityHint(L("后退 (⌘[) · 跳转历史 (⌘Y)", "Back (⌘[) · Navigation history (⌘Y)"))
            Tool("chevron.forward", L("前进", "Forward"), shortcut: .forward) { d.history(false) }
                .disabled(d.active.forward.isEmpty)
                .contextMenu {
                    Button(L("查看前进历史…", "Show forward history…")) { d.openJumpHistory(.forward) }
                        .disabled(d.active.forward.isEmpty)
                }
                .accessibilityHint(L("前进 (⌘]) · 跳转历史 (⌘Y)", "Forward (⌘]) · Navigation history (⌘Y)"))
            Divider().frame(height: 16).padding(.horizontal, 6)
            Button { d.panel(includingFolders: true) } label: {
                Label(L("打开", "Open"), systemImage: "folder").labelStyle(.titleAndIcon)
            }
            .buttonStyle(ReaderAction(.toolbar))
            .toolbarHint(L("打开文件或文件夹", "Open files or a folder"), .open)
            .accessibilityLabel(L("打开文件或文件夹", "Open files or a folder"))
            Spacer(minLength: 6)
            if d.statusInTitle {
                let message = d.showsUpdate ? L("文档已更新", "Document updated")
                    : d.copying ? L("正在准备复制…", "Preparing copy…")
                    : d.preparing ? d.preparingMessage : d.problemTitle
                let symbol = d.showsUpdate ? "arrow.clockwise.circle" : "info.circle"
                ViewThatFits(in: .horizontal) {
                    Label(message, systemImage: symbol).fixedSize()
                    if d.showsUpdate { Label(L("待刷新", "Pending"), systemImage: symbol).fixedSize() }
                    Text(message).lineLimit(1)
                }
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(library.tint)
                .padding(.horizontal, 8).padding(.vertical, 5)
                .background(library.tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 7))
                .accessibilityLabel(message)
                .overlay(WindowDragArea().accessibilityHidden(true))
                .help(message)
            } else {
                let titleURL = d.active.url ?? d.folder.ref?.url
                HStack(spacing: 6) {
                    if d.loading {
                        ActivityIndicator(operation: d.doc == nil ? .read : .refresh)
                            .accessibilityLabel(d.doc == nil ? L("正在读取", "Reading") : L("正在刷新", "Refreshing"))
                    } else if d.active.url != nil {
                        Image(systemName: d.source ? "chevron.left.forwardslash.chevron.right" : "doc.text")
                            .foregroundStyle(.secondary).frame(width: 16)
                    }
                    Text(titleURL?.lastPathComponent ?? "Leafglide").font(.system(size: 13, weight: .semibold))
                        .lineLimit(1).truncationMode(.middle)
                }
                .overlay(WindowDragArea().accessibilityHidden(true))
                .help(titleURL?.path ?? "Leafglide").contextMenu {
                    if let url = titleURL {
                        Button(L("复制路径", "Copy path")) { d.copy(url.path, kind: .path) }
                        Button(L("在 Finder 中显示", "Reveal in Finder")) {
                            NSWorkspace.shared.activateFileViewerSelecting([url])
                        }
                    }
                }
            }
            if (d.visibleChanges != nil && !d.statusInTitle) || d.review != nil {
                Button { d.openChanges() } label: {
                    Label(L("改动", "Changes"), systemImage: "plus.forwardslash.minus")
                        .foregroundStyle(library.tint)
                }
                .buttonStyle(ReaderAction(.quiet)).fixedSize()
                .accessibilityHint(L("查看最近一次改动 (⌥⌘R)", "Review recent changes (⌥⌘R)"))
                .accessibilityLabel(L("查看最近一次改动", "Review recent changes"))
                .toolbarHint(L("查看最近一次改动", "Review recent changes"), .changes)
                .popover(isPresented: Binding(
                    get: { d.review != nil }, set: { if !$0 { d.review = nil } }
                ), arrowEdge: .bottom) {
                    if let changes = d.review { ChangeReview(desk: d, changes: changes).id(changes.revision) }
                }
            }
            Spacer(minLength: 6)
            if d.loading {
                Tool("xmark.circle", d.doc == nil ? L("取消读取", "Cancel reading") : L("取消刷新", "Cancel refresh"),
                     shortcut: .cancel) { d.cancel() }
                    .keyboardShortcut(ToolbarKey.cancel.keyboardShortcut)
            }
            Tool("magnifyingglass", L("查找", "Find"), shortcut: .find) { d.showFind(!d.find) }
                .disabled(d.displayedURL == nil)
            Tool(
                d.source ? "book" : "chevron.left.forwardslash.chevron.right",
                d.source ? L("返回阅读", "Back to reader") : L("查看源码", "View source"), shortcut: .source
            ) { d.toggleMode() }.disabled(d.displayedURL == nil)
            Tool("textformat.size", L("阅读设置", "Reading settings"), shortcut: .settings) { d.settings.toggle() }
                .popover(isPresented: $d.settings, arrowEdge: .bottom) { ReadingSettings(library: d.library, desk: d) }
            let moreTitle = L("更多操作", "More actions")
            MoreActions(desk: d, title: moreTitle)
                .frame(width: 30, height: 28)
                .toolbarHint(moreTitle, .more, highlight: true)
                .disabled(d.active.url == nil || d.jump != nil)
            Divider().frame(height: 16).padding(.horizontal, 6)
            Tool("plus", L("新建标签页", "New tab"), shortcut: .tab) { d.newTab() }
        }
        // AppKit places the traffic lights according to the system language,
        // independently of the language selected inside Leafglide.
        .padding(NSApp.userInterfaceLayoutDirection == (library.language.rightToLeft ? .rightToLeft : .leftToRight)
                 ? .leading : .trailing, 69)
        .padding(.horizontal, 14).frame(height: 48)
            .background(WindowDragArea().accessibilityHidden(true))
            .background(Color(nsColor: .windowBackgroundColor).opacity(0.55))
    }
}

private struct Tabs: View {
    // A click on an already visible tab should leave it under the pointer.
    // Keep visibility out of SwiftUI's update loop during trackpad scrolling.
    private final class Visibility {
        var ids = Set<UUID>()
    }
    @State private var visible = Visibility()
    private struct LayoutKey: Hashable {
        let revision: UInt64
        let width: CGFloat
    }
    private struct Target: Equatable {
        let id: UUID
        let width: CGFloat
        let count: Int
        let revision: UInt64
    }
    @ObservedObject var d: Desk
    var body: some View {
        HStack(spacing: 0) {
            GeometryReader { area in
                let available = area.size.width
                let fit = floor((available - 6) / CGFloat(max(1, d.tabs.count))) - 4
                // Fill the strip with whole tabs. A sliver showing just the preceding
                // tab's close button looks like a command for the first visible file.
                let slots = max(1, floor((available - 6) / 172))
                let width = fit >= 138 ? min(232, fit) : floor((available - 6) / slots) - 4
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(spacing: 4) {
                            ForEach(d.showsTabs ? d.tabLabels : []) { tab in
                                TabButton(d: d, tab: tab, selected: d.active.id == tab.id,
                                          folder: d.folder.ref?.url)
                                    .frame(width: max(1, width))
                                    #if LEAF_BENCH
                                        .background {
                                            if ProcessInfo.processInfo.environment["LEAF_OPEN_TEST"] != nil {
                                                TabMarker(id: tab.id)
                                            }
                                        }
                                    #endif
                                    #if LEAF_TAB_PROBE
                                        .background { TabFrameMarker(id: tab.id) }
                                    #endif
                                    .onGeometryChange(for: Bool.self) { geometry in
                                        let frame = geometry.frame(in: .named("tabStrip"))
                                        return frame.minX >= -0.5 && frame.maxX <= available + 0.5
                                    } action: { shown in
                                        if shown { visible.ids.insert(tab.id) }
                                        else { visible.ids.remove(tab.id) }
                                    }
                                    .onDisappear { visible.ids.remove(tab.id) }
                                    .id(tab.id)
                            }
                        }
                        // The lazy stack caches discarded tabs and estimates offscreen
                        // positions using old widths. Reset its index when the tabs
                        // or their width change, keeping the scroll view itself.
                        .id(LayoutKey(revision: d.tabRevision, width: width))
                        .scrollTargetLayout().padding(.horizontal, 5)
                    }
                    .coordinateSpace(name: "tabStrip")
                    .onChange(
                        of: Target(id: d.active.id, width: available, count: d.tabs.count, revision: d.tabRevision),
                        initial: true
                    ) {
                        old, new in
                        guard d.showsTabs else { visible.ids.removeAll(); return }
                        if old.width == new.width, old.count == new.count, old.revision == new.revision,
                            old.id != new.id,
                            visible.ids.contains(new.id) { return }
                        proxy.scrollTo(new.id, anchor: .leading)
                    }
                }
            }
            if d.tabs.count > 1 {
                Divider().frame(height: 18)
                TabSwitcher(desk: d).frame(width: 34, height: 28)
            }
        }.frame(height: 44)
    }
}

private struct TabButton: View {
    let d: Desk
    let tab: TabLabel
    let selected: Bool
    let folder: URL?

    private var outside: Bool {
        guard let folder, let url = tab.url else { return false }
        return !url.standardizedFileURL.pathComponents.starts(with: folder.standardizedFileURL.pathComponents)
    }
    private var hint: String {
        if outside { return L("文件夹外的文档", "Outside this folder") }
        return ""
    }
    @State private var hovering = false
    @State private var overClose = false
    var body: some View {
        HStack(spacing: 0) {
            Button {
                if let live = d.tabs.first(where: { $0.id == tab.id }) { d.activate(live) }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: tab.url == nil ? "leaf" : outside ? "arrow.up.right.square" : "doc.text")
                        .foregroundStyle(selected ? d.library.tint : Color.secondary)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(tab.name).fontWeight(selected ? .semibold : .regular).truncationMode(.middle)
                        if let parent = tab.parent {
                            // Preserve both ends of the distinguishing directory
                            // before spending space on the shared path below it.
                            let parts = parent.split(separator: "/", omittingEmptySubsequences: false)
                            ViewThatFits(in: .horizontal) {
                                Text(parent)
                                if parts.count > 2, !parts[0].isEmpty, let last = parts.last {
                                    Text(verbatim: parts[0] + "/…/" + last)
                                }
                                if parts.count > 1, !parts[0].isEmpty {
                                    Text(verbatim: parts[0] + "/…").truncationMode(.middle)
                                } else {
                                    Text(parent).truncationMode(.middle)
                                }
                            }
                            .font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                    }.lineLimit(1)
                }
                .padding(.leading, 8).frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
                .contentShape(Rectangle())
            }
            .accessibilityLabel(tab.title)
            .accessibilityHint(hint)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityIdentifier("Leafglide.Tab." + tab.id.uuidString)
            .help((hint.isEmpty ? "" : hint + "\n") + (tab.url?.path ?? tab.name))
            Button {
                if let live = d.tabs.first(where: { $0.id == tab.id }) { d.closeTab(live) }
            } label: {
                Image(systemName: "xmark").font(.system(size: 10, weight: .medium))
                    .foregroundStyle(selected || hovering ? Color.primary : Color.secondary)
                    .frame(width: 22, height: 22)
                    .background(Color.primary.opacity(overClose ? 0.12 : 0), in: RoundedRectangle(cornerRadius: 5))
                    .contentShape(Rectangle())
            }
            .onHover { [binding = $overClose] in binding.wrappedValue = $0 }
            .accessibilityLabel(L("关闭", "Close") + " " + tab.title)
            .help(L("关闭标签页", "Close tab"))
            .padding(.trailing, 4)
        }
        .buttonStyle(.plain).font(.system(size: 12))
        .background(
            selected ? d.library.tint.opacity(0.14) : Color.primary.opacity(hovering ? 0.06 : 0),
            in: RoundedRectangle(cornerRadius: 7)
        )
        .overlay {
            MoreActions.TabMenu(desk: d, id: tab.id).accessibilityHidden(true)
        }
        .onHover { [binding = $hovering] in binding.wrappedValue = $0 }
    }
}

private struct Banner: View {
    @ObservedObject var d: Desk
    var body: some View {
        HStack {
            if d.copying {
                ActivityIndicator(operation: .copy).accessibilityHidden(true)
                Text(L("正在准备复制…", "Preparing copy…"))
                if let percent = d.streamCopyPercent { Text("\(percent)%").monospacedDigit() }
                Spacer()
                Button(L("取消", "Cancel")) { Transfer.shared.cancel(for: d) }
            } else if d.preparing {
                if let transfer = d.receiving, transfer.total > 1 {
                    Image(systemName: "square.and.arrow.down").foregroundStyle(d.library.tint)
                        .accessibilityHidden(true)
                    Text(d.preparingMessage).monospacedDigit().fixedSize()
                    GeometryReader { area in
                        Capsule().fill(d.library.tint.opacity(0.15))
                            .overlay(alignment: .leading) {
                                Capsule().fill(d.library.tint)
                                    .frame(width: area.size.width * CGFloat(transfer.done) / CGFloat(transfer.total))
                            }
                    }.frame(maxWidth: 120).frame(height: 4).accessibilityHidden(true)
                } else {
                    ActivityIndicator(operation: .tabs).accessibilityHidden(true)
                    Text(d.preparingMessage).monospacedDigit()
                }
                Spacer()
                Button(L("取消", "Cancel")) { d.cancelOpening() }
            } else if d.showsUpdate {
                Image(systemName: "arrow.clockwise.circle")
                Text(d.checkingUpdate ? L("正在读取新版…", "Reading latest version…")
                    : L("正在显示旧版，清除选区后自动刷新", "Showing the previous version. Clear the selection to refresh."))
                    .lineLimit(2).help(L("清除选区后将自动刷新", "Clear the selection to refresh automatically"))
                Spacer(minLength: 2)
                Button(L("查看选区", "Show selection")) { d.showPendingSelection() }
                    .disabled(!d.busy)
                let revision = d.pendingRevision
                Button(L("立即刷新", "Refresh now")) { d.applyPendingUpdate(revision) }
                    .disabled(revision == nil)
            } else {
                RecoveryMessage(d: d)
            }
        }.buttonStyle(ReaderAction(.secondary)).controlSize(.small).padding(.horizontal, 16).padding(.vertical, 8).background(
            d.preparing && !d.copying ? d.library.tint.opacity(0.07) : Color.orange.opacity(0.09))
    }
}
private struct RecoveryMessage: View {
    @ObservedObject var d: Desk
    @ObservedObject var library = Library.shared
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                status.fixedSize(horizontal: true, vertical: true)
                Spacer(minLength: 2)
                actions.fixedSize()
            }
            VStack(alignment: .leading, spacing: 6) {
                status
                ViewThatFits(in: .horizontal) {
                    actions.fixedSize()
                    VStack(alignment: .leading, spacing: 6) {
                        recoveryActions
                        fileActions
                    }
                }.padding(.leading, 25)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
    private var status: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange).frame(width: 17).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(d.problemTitle).fontWeight(.semibold)
                if d.lastReadable {
                    Text(L("显示上次可读版本", "Showing the last readable version"))
                        .font(.callout).foregroundStyle(.primary.opacity(0.78))
                }
            }.fixedSize(horizontal: false, vertical: true)
        }.accessibilityElement(children: .combine)
    }
    private var actions: some View {
        HStack(spacing: 7) {
            recoveryActions
            fileActions
        }
    }
    @ViewBuilder private var recoveryActions: some View {
        if d.lastReadable {
            HStack(spacing: 7) {
                Button(L("复制原文", "Copy source")) { d.copyLastReadable() }
                    .help(L("复制上次可读版本的完整 Markdown", "Copy all Markdown from the last readable version"))
                Button(L("另存为…", "Save As…")) { d.saveLastReadable() }
                    .help(L("将上次可读版本保存为副本", "Save a copy of the last readable version"))
            }
        }
    }
    private var fileActions: some View {
        HStack(spacing: 7) {
            if d.canLocate {
                if d.displayedURL != nil { Button(L("重新定位…", "Locate…")) { d.locate() } }
                if d.doc == nil || d.accessIssue == .permission { grant }
            }
            Button(L("重试", "Retry")) { d.load(manual: true) }
            if d.lastReadable {
                Menu {
                    if d.canLocate && d.accessIssue != .permission { grant }
                    Button(L("关闭标签", "Close tab")) { d.closeTab(d.active) }
                } label: {
                    Image(systemName: "ellipsis.circle").frame(width: 24, height: 22)
                }.iconMenuStyle().fixedSize()
                    .accessibilityLabel(L("更多文件操作", "More file actions")).help(L("更多文件操作", "More file actions"))
            }
        }
    }
    private var grant: some View {
        Button(L("授权文件夹…", "Allow folder…")) { d.panel(folder: true, grant: true) }
    }
}

private struct Metadata: View {
    @ObservedObject var d: Desk
    let text: String
    var body: some View {
        VStack(alignment: .leading) {
            HStack {
                Button {
                    d.meta.toggle()
                } label: {
                    Label(L("文档属性", "Front matter"), systemImage: d.meta ? "chevron.down" : "chevron.right")
                }.buttonStyle(.plain)
                Spacer()
                Button(L("复制", "Copy")) { d.copy(text, kind: .metadata) }.buttonStyle(ReaderAction(.quiet))
            }
            if d.meta, let revision = d.doc?.revision {
                MetadataPane(d: d, revision: revision, style: d.library.style).id(revision).frame(height: 150)
            }
        }.font(.caption).foregroundStyle(.secondary).padding(.horizontal, 22).padding(.vertical, 8)
    }
}
// A long line also defeats paragraph-level lazy layout. Use the same bounded,
// grapheme-safe source fragments as the main reader and isolate its selection.
private struct MetadataPane: NSViewRepresentable {
    let d: Desk
    let revision: UUID
    let style: ReadingStyle

    @MainActor final class Coordinator {
        let reader = ReadingView(frame: .zero)
        var revision: UUID?
        var header: Snapshot?
        var style: ReadingStyle?
    }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> ReaderScroller {
        let reader = context.coordinator.reader
        reader.scrollView.identifier = .init("Leafglide.frontMatter")
        reader.onCopy = { [weak d] in d?.copy($0) }
        return reader.scrollView
    }
    func updateNSView(_ scroll: ReaderScroller, context: Context) {
        let state = context.coordinator
        let view = state.reader
        // SwiftUI can update the outgoing pane while mounting its replacement.
        // Only the incoming one may consume the saved header selection.
        guard let doc = d.doc, doc.revision == revision,
            state.revision != doc.revision || state.style != style else { return }
        if state.revision != doc.revision {
            state.header = doc.frontMatterSource()
            state.revision = doc.revision
        }
        state.style = style
        var options = style
        options.wrap = true
        options.spacing = 1.25
        options.size = min(18, max(13, style.size - 1))
        view.documentView?.setAccessibilityLabel(L("文档属性", "Front matter"))
        if let header = state.header {
            view.show(header, source: true, style: options, anchor: nil)
            d.attachHeader(view)
        } else {
            view.closeDocument()
        }
    }
    static func dismantleNSView(_ scroll: ReaderScroller, coordinator: Coordinator) {
        coordinator.reader.closeDocument()
    }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: ReaderScroller, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? 640, height: 150)
    }
}
private struct FindBar: View {
    @ObservedObject var d: Desk
    private var scope: some View {
        let title = L("查找范围", "Find scope")
        return HStack(spacing: 4) {
            Image(systemName: d.lineInput == nil ? "magnifyingglass" : "number")
            Text(d.lineInput != nil ? L("源码行", "Source line") : d.source ? L("源码", "Source") : L("正文", "Text"))
                .lineLimit(1)
            Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
        }
        .font(.system(size: 11, weight: .medium)).padding(.horizontal, 5).frame(height: 28)
        .accessibilityHidden(true)
        .overlay { MoreActions(kind: .findScope, desk: d, title: title) }
        .toolbarHint(title, .findScope, highlight: true)
        .disabled(!d.find || d.jump != nil)
        .accessibilityHint(d.source ? L("查找 Markdown 原文", "Search Markdown source")
            : L("搜索「公式」或「图表」可定位相应内容", "Find “Equation” or “diagram” to locate embedded content"))
    }
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 5) {
                scope
                Divider().frame(height: 16)
                QueryField(
                    desk: d, request: d.focusRequest, visible: d.find, query: d.lineInput ?? d.query,
                    hint: d.lineInput == nil ? L("查找", "Find") : L("源码行", "Source line")
                )
                .frame(minWidth: 60, maxWidth: .infinity)
                if d.lineInput == nil {
                    findControls
                } else {
                    Button(L("按原文查找", "Find literally")) { d.findLiteral() }
                        .buttonStyle(ReaderAction(.quiet)).fixedSize()
                        .toolbarHint(L("按原文查找", "Find literally"), .literal)
                        .keyboardShortcut(ToolbarKey.literal.keyboardShortcut)
                        .disabled(d.jump != nil || !d.find)
                }
                Tool("xmark", L("关闭查找", "Close find"), shortcut: .escape) { d.showFind(false) }
            }.padding(.horizontal, 12).frame(height: 42)
            if let command = d.lineCommand, let doc = d.doc {
                HStack(spacing: 8) {
                    if case .line(let index) = command {
                        let preview = doc.source.previewLine(index)
                        Button { d.confirmLine() } label: {
                            HStack(spacing: 10) {
                                Text(L("源码第 \(index + 1) 行", "Source line \(index + 1)"))
                                    .foregroundStyle(d.library.tint).fixedSize()
                                Text(verbatim: preview.isEmpty ? L("空行", "Blank line") : preview)
                                    .font(.system(size: 12, design: .monospaced)).lineLimit(1)
                                Spacer(minLength: 0)
                                Image(systemName: "return").foregroundStyle(.secondary)
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain)
                            .toolbarHint(L("跳转到源码行…", "Go to source line…"), .submit, highlight: true)
                    } else {
                        Text(L("请输入 1 至 \(doc.source.lineBytes.count) 的行号",
                               "Enter a line from 1 to \(doc.source.lineBytes.count)"))
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                    }
                }.font(.system(size: 12)).padding(.horizontal, 12).frame(height: 38)
                    .background(.primary.opacity(0.035))
            }
        }
    }
    @ViewBuilder private var findControls: some View {
        Text(
            d.query.isEmpty
                ? ""
                : d.searching
                    ? (d.stream.map { "\(d.resultCount) · \($0.percent)%" } ?? (d.hits.isEmpty ? "…" : "1 / …"))
                    : d.resultCount == 0 ? L("无结果", "No results") : "\(d.match+1) / \(d.resultCount)"
        ).font(.system(size: d.resultCount >= 100_000 ? 11 : 12).monospacedDigit())
            .foregroundStyle(.secondary).lineLimit(1).fixedSize(horizontal: true, vertical: false)
        MatchCaseButton(selected: d.exact) { d.exact.toggle() }
        Tool("list.bullet", L("查找结果侧栏", "Find results sidebar"), shortcut: .results) {
            d.toggleResults()
        }.foregroundStyle(d.showingResults ? d.library.tint : Color.primary)
            .background(d.showingResults ? d.library.tint.opacity(0.14) : Color.clear, in: RoundedRectangle(cornerRadius: 6))
            .accessibilityAddTraits(d.showingResults ? .isSelected : [])
        Tool("chevron.up", L("上一项", "Previous"), shortcut: .previous) { d.next(-1) }.disabled(d.resultCount == 0)
        Tool("chevron.down", L("下一项", "Next"), shortcut: .next) { d.next(1) }.disabled(d.resultCount == 0)
    }
}
