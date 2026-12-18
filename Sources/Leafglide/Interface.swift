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

// Interpolate the space allocated to the sidebar. A plain animated
// SwiftUI frame can jump the neighbouring NSView straight to its final size.
private struct SidebarReveal: ViewModifier, Animatable {
    var width: CGFloat
    var animatableData: CGFloat {
        get { width }
        set { width = newValue }
    }
    func body(content: Content) -> some View {
        content.frame(width: max(0, width.rounded()), alignment: .trailing).clipped()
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
            HStack(spacing: 0) {
                let available = d.active.url != nil || d.folder.ref != nil
                let side = available && d.sidebar && !d.showingResults
                let expanded = side || d.showingResults
                let outline = side || (available && retiringOutline && !expanded && !reducedMotion)
                // Keep the segmented control attached across document closes.
                // Rebuilding it leaves AppKit observation contexts on macOS 27.
                ZStack {
                    if outline || mountedSidebar {
                        Sidebar(d: d, visible: outline).presented(outline)
                            .onAppear { mountedSidebar = true }
                    }
                    if d.usedResults {
                        FindResults(d: d).presented(d.showingResults)
                    }
                }
                .frame(width: 236)
                .overlay(alignment: .trailing) { Divider() }
                .modifier(SidebarReveal(width: expanded ? 236 : 0))
                .allowsHitTesting(expanded)
                .accessibilityHidden(!expanded)
                // Animate explicit switches only, never the first file open.
                .animation(reducedMotion ? nil : .easeInOut(duration: 0.20), value: d.sidebar)
                .animation(reducedMotion ? nil : .easeInOut(duration: 0.20), value: d.showingResults)
                .task(id: side) {
                    if side {
                        retiringOutline = true
                    } else {
                        if !reducedMotion && available { try? await Task.sleep(for: .milliseconds(210)) }
                        if !Task.isCancelled { retiringOutline = false }
                    }
                }
                VStack(spacing: 0) {
                    // Keep the native scroll container attached after first
                    // use. Repeatedly removing it leaves AppKit observers.
                    let multiple = d.tabs.count > 1
                    if multiple || mountedTabs {
                        Tabs(d: d).presented(multiple)
                            .frame(height: multiple ? 44 : 0).clipped()
                            .onAppear { mountedTabs = true }
                    }
                    if multiple { Divider() }
                    if d.doc != nil && (d.find || d.active.usedFind) {
                        FindBar(d: d).id(d.active.id).presented(d.find)
                            .frame(height: d.find ? 42 : 0).clipped()
                        if d.find { Divider() }
                    }
                    if d.doc == nil && d.needsBanner {
                        Banner(d: d)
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
        .accessibilityHidden(d.jump != nil)
        .overlay(alignment: .top) {
            if d.jump != nil || mountedJump {
                JumpOverlay(session: d.jump ?? .inactive)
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
            if old.preserve != new.preserve { d.load(reparse: true) }
            if old.hidden != new.hidden { d.folder.schedule() }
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
                        Button(L("关闭标签", "Close tab")) { d.close(d.active) }
                    }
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
    @State private var hover = false
    @Environment(\.isEnabled) private var enabled
    init(_ icon: String, _ title: String, _ action: @escaping () -> Void) {
        self.icon = icon
        self.title = title
        self.action = action
    }
    var body: some View {
        Button(action: action) {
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
        }.buttonStyle(.plain).onHover { [binding = $hover] in binding.wrappedValue = $0 }.help(title).accessibilityLabel(title)
    }
}
private struct Toolbar: View {
    @ObservedObject var d: Desk
    @ObservedObject var library = Library.shared
    var body: some View {
        HStack(spacing: 5) {
            Tool("sidebar.left", L("切换侧栏", "Toggle sidebar")) { d.toggleSidebar() }.disabled(
                d.active.url == nil && d.folder.ref == nil)
            Tool("chevron.left", L("后退", "Back")) { d.history(true) }
                .disabled(d.active.back.isEmpty)
                .contextMenu {
                    Button(L("查看后退历史…", "Show back history…")) { d.openJumpHistory(.back) }
                        .disabled(d.active.back.isEmpty)
                }
                .help(L("后退 (⌘[) · 跳转历史 (⌘Y)", "Back (⌘[) · Navigation history (⌘Y)"))
            Tool("chevron.right", L("前进", "Forward")) { d.history(false) }
                .disabled(d.active.forward.isEmpty)
                .contextMenu {
                    Button(L("查看前进历史…", "Show forward history…")) { d.openJumpHistory(.forward) }
                        .disabled(d.active.forward.isEmpty)
                }
                .help(L("前进 (⌘]) · 跳转历史 (⌘Y)", "Forward (⌘]) · Navigation history (⌘Y)"))
            Divider().frame(height: 16).padding(.horizontal, 6)
            Button { d.panel(includingFolders: true) } label: {
                Label(L("打开", "Open"), systemImage: "folder").labelStyle(.titleAndIcon)
            }
            .buttonStyle(QuietAction(prominent: true))
            .help(L("打开文件或文件夹", "Open files or a folder"))
            .accessibilityLabel(L("打开文件或文件夹", "Open files or a folder"))
            Spacer(minLength: 6)
            if d.statusInTitle {
                let message = d.showsUpdate ? L("文档已更新", "Document updated")
                    : d.copying ? L("正在准备复制…", "Preparing copy…")
                    : d.preparing ? d.preparingMessage : d.problemTitle
                let symbol = d.showsUpdate ? "arrow.clockwise.circle" : "info.circle"
                ViewThatFits(in: .horizontal) {
                    Label(message, systemImage: symbol).fixedSize()
                    if d.showsUpdate { Label(L("已更新", "Updated"), systemImage: symbol).fixedSize() }
                    Text(message).lineLimit(1)
                }
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(library.tint)
                .padding(.horizontal, 8).padding(.vertical, 5)
                .background(library.tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 7))
                .accessibilityLabel(message)
                .help(message)
            } else {
                HStack(spacing: 6) {
                    if d.loading {
                        ActivityIndicator(operation: d.doc == nil ? .read : .refresh)
                            .accessibilityLabel(d.doc == nil ? L("正在读取", "Reading") : L("正在刷新", "Refreshing"))
                    } else if d.active.url != nil {
                        Image(systemName: d.source ? "chevron.left.forwardslash.chevron.right" : "doc.text")
                            .foregroundStyle(.secondary).frame(width: 16)
                    }
                    Text(d.active.url == nil ? "Leafglide" : d.active.name).font(.system(size: 13, weight: .semibold))
                        .lineLimit(1).truncationMode(.middle)
                }.help(d.active.url?.path ?? "Leafglide").contextMenu {
                    Button(L("复制路径", "Copy path")) { if let url = d.active.url { d.copy(url.path, kind: .path) } }
                    Button(L("在 Finder 中显示", "Reveal in Finder")) { d.reveal() }
                }
            }
            if (d.visibleChanges != nil && !d.statusInTitle) || d.review != nil {
                Button { d.openChanges() } label: {
                    Label(L("改动", "Changes"), systemImage: "plus.forwardslash.minus")
                        .foregroundStyle(library.tint)
                }
                .buttonStyle(QuietAction()).fixedSize()
                .help(L("查看最近一次改动 (⌥⌘R)", "Review recent changes (⌥⌘R)"))
                .accessibilityLabel(L("查看最近一次改动", "Review recent changes"))
                .popover(isPresented: Binding(
                    get: { d.review != nil }, set: { if !$0 { d.review = nil } }
                ), arrowEdge: .bottom) {
                    if let changes = d.review { ChangeReview(desk: d, changes: changes).id(changes.revision) }
                }
            }
            Spacer(minLength: 6)
            if d.loading && d.doc == nil {
                Tool("xmark.circle", L("取消读取", "Cancel reading")) { d.cancel() }
            } else {
                if d.loading { Tool("xmark.circle", L("取消刷新", "Cancel refresh")) { d.cancel() } }
                Tool("list.bullet.indent", L("跳转到标题或行 (⌘J)", "Go to heading or line (⌘J)")) { d.openJump() }
                    .disabled(d.doc == nil)
            }
            Tool("magnifyingglass", L("查找", "Find")) { d.showFind(!d.find) }.disabled(d.doc == nil)
            Tool(
                d.source ? "book" : "chevron.left.forwardslash.chevron.right",
                d.source ? L("返回阅读", "Back to reader") : L("查看源码", "View source")
            ) { d.toggleMode() }.disabled(d.doc == nil)
            Tool("textformat.size", L("阅读设置", "Reading settings")) { d.settings.toggle() }
                .popover(isPresented: $d.settings, arrowEdge: .bottom) { ReadingSettings(library: d.library, desk: d) }
            Menu {
                Button(L("复制原始 Markdown", "Copy original Markdown")) {
                    if let text = d.doc?.source.text { d.copy(text, kind: .source) }
                }.disabled(d.doc == nil)
                Button(L("选择整个文档", "Select entire document")) { d.reader.selectAll(true) }.disabled(d.doc == nil)
                Divider()
                historyAction
                Button(L("在新窗口打开", "Open in new window")) {
                    if let ref = d.active.place?.ref { app.make().open(ref) }
                }
                Button(library.editorTitle) { d.editor() }.disabled(d.editorRequest != nil)
                if library.editor != nil {
                    Button(L("选择其他编辑器…", "Choose another editor…")) { d.editor(choose: true) }
                        .disabled(d.editorRequest != nil)
                }
                Button(L("在 Finder 中显示", "Reveal in Finder")) { d.reveal() }
                Divider()
                Button(L("允许访问文件夹…", "Allow folder access…")) { d.panel(folder: true, grant: true) }
                Button(L("加载本篇外链图片", "Load remote images")) { d.loadRemote() }.disabled(d.doc == nil)
                Button(L("刷新", "Reload")) { d.load(manual: true) }
                Toggle(d.followTitle, isOn: Binding(
                    get: { d.active.follow }, set: { d.setFollowing($0) })
                ).disabled(d.doc == nil)
            } label: {
                Image(systemName: "ellipsis.circle").font(.system(size: 15)).frame(width: 28, height: 28)
            }
            .iconMenuStyle().frame(width: 30).disabled(d.active.url == nil)
            .accessibilityLabel(L("更多操作", "More actions")).help(L("更多操作", "More actions"))
            Divider().frame(height: 16).padding(.horizontal, 6)
            Tool("plus", L("新建标签页", "New tab")) { d.newTab() }
        }.padding(.leading, 83).padding(.trailing, 14).frame(height: 48)
            .background(Color(nsColor: .windowBackgroundColor).opacity(0.55))
    }
    private var historyAction: some View {
        Button(L("跳转历史…", "Navigation history…")) { d.openJumpHistory() }.disabled(!d.hasJumpHistory)
    }
}

private struct Tabs: View {
    // A click on an already visible tab should leave it under the pointer.
    // Keep visibility out of SwiftUI's update loop during trackpad scrolling.
    private final class Visibility {
        var ids = Set<UUID>()
    }
    @State private var visible = Visibility()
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
                            ForEach(d.tabs.count > 1 ? d.tabLabels : []) { tab in
                                TabButton(d: d, tab: tab, selected: d.active.id == tab.id)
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
                        // SwiftUI keeps layout identifiers for discarded children
                        // for the lifetime of this lazy stack. Keep the native
                        // scroll view, but retire the index when tabs change.
                        .id(d.tabRevision)
                        .scrollTargetLayout().padding(.horizontal, 5)
                    }
                    .coordinateSpace(name: "tabStrip")
                    .onChange(
                        of: Target(id: d.active.id, width: available, count: d.tabs.count, revision: d.tabRevision),
                        initial: true
                    ) {
                        old, new in
                        guard d.tabs.count > 1 else { visible.ids.removeAll(); return }
                        if old.width == new.width, old.count == new.count, old.revision == new.revision,
                            old.id != new.id,
                            visible.ids.contains(new.id) { return }
                        proxy.scrollTo(new.id, anchor: .leading)
                    }
                }
            }
            Divider().frame(height: 18)
            TabSwitcher(desk: d).frame(width: 34, height: 28)
        }.frame(height: 44)
    }
}

private struct TabButton: View {
    let d: Desk
    let tab: TabLabel
    let selected: Bool
    @State private var hovering = false
    @State private var overClose = false
    var body: some View {
        HStack(spacing: 0) {
            Button {
                if let live = d.tabs.first(where: { $0.id == tab.id }) { d.activate(live) }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: tab.url == nil ? "leaf" : "doc.text")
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
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityIdentifier("Leafglide.Tab." + tab.id.uuidString)
            .help(tab.url?.path ?? tab.name)
            Button {
                if let live = d.tabs.first(where: { $0.id == tab.id }) { d.close(live) }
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
                    : L("文档已更新，选区已保留", "Updated. Selection kept."))
                    .lineLimit(2).help(L("清除选区后将自动刷新", "Clear the selection to refresh automatically"))
                Spacer(minLength: 2)
                Button(L("查看选区", "Show selection")) { d.showPendingSelection() }
                    .disabled(!d.busy)
                let revision = d.staged?.revision
                Button(L("立即刷新", "Refresh now")) { d.applyPendingUpdate(revision) }
                    .disabled(revision == nil)
            } else {
                RecoveryMessage(d: d)
            }
        }.controlSize(.small).padding(.horizontal, 16).padding(.vertical, 8).background(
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
                actions.padding(.leading, 25)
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
            if d.lastReadable {
                Button(L("复制原文", "Copy source")) { d.copyLastReadable() }
                    .help(L("复制上次可读版本的完整 Markdown", "Copy all Markdown from the last readable version"))
            }
            if d.canLocate {
                if d.doc != nil { Button(L("重新定位…", "Locate…")) { d.locate() } }
                if d.doc == nil || d.accessIssue == .permission { grant }
            }
            Button(L("重试", "Retry")) { d.load(manual: true) }
            if d.lastReadable {
                Menu {
                    if d.canLocate && d.accessIssue != .permission { grant }
                    Button(L("关闭标签", "Close tab")) { d.close(d.active) }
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
                Button(L("复制", "Copy")) { d.copy(text, kind: .metadata) }.buttonStyle(QuietAction())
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
    var body: some View {
        HStack(spacing: 5) {
            Label(d.source ? L("源码", "Source") : L("正文", "Text"), systemImage: "magnifyingglass")
                .font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary).fixedSize()
                .help(d.source ? L("查找 Markdown 原文", "Search Markdown source")
                    : L("搜索「公式」或「图表」可定位相应内容", "Find “Equation” or “diagram” to locate embedded content"))
            Divider().frame(height: 16)
            QueryField(
                desk: d, request: d.focusRequest, visible: d.find, query: d.query,
                hint: L("查找", "Find")
            )
            .frame(minWidth: 60, maxWidth: .infinity)
            Text(
                d.query.isEmpty
                    ? ""
                    : d.searching
                        ? (d.hits.isEmpty ? "…" : "1 / …")
                        : d.hits.isEmpty ? L("无结果", "No results") : "\(d.match+1) / \(d.hits.count)"
            ).font(.system(size: d.hits.count >= 100_000 ? 11 : 12).monospacedDigit())
                .foregroundStyle(.secondary).lineLimit(1).fixedSize(horizontal: true, vertical: false)
            Button {
                d.exact.toggle()
            } label: {
                Text("Aa").font(.system(size: 13, weight: .medium)).frame(width: 29, height: 28)
                    .contentShape(Rectangle())
            }.buttonStyle(.plain)
                .foregroundStyle(d.exact ? d.library.tint : Color.primary)
                .background(d.exact ? d.library.tint.opacity(0.14) : Color.clear, in: RoundedRectangle(cornerRadius: 6))
                .help(L("区分大小写", "Match case")).accessibilityLabel(L("区分大小写", "Match case"))
                .accessibilityAddTraits(d.exact ? .isSelected : [])
            Tool("list.bullet", L("查找结果侧栏 (⇧⌘F)", "Find results sidebar (⇧⌘F)")) {
                d.toggleResults()
            }.foregroundStyle(d.showingResults ? d.library.tint : Color.primary)
                .background(d.showingResults ? d.library.tint.opacity(0.14) : Color.clear, in: RoundedRectangle(cornerRadius: 6))
                .accessibilityAddTraits(d.showingResults ? .isSelected : [])
            Tool("chevron.up", L("上一项", "Previous")) { d.next(-1) }.disabled(d.hits.isEmpty)
            Tool("chevron.down", L("下一项", "Next")) { d.next(1) }.disabled(d.hits.isEmpty)
            Tool("xmark", L("关闭查找", "Close find")) { d.showFind(false) }
        }.padding(.horizontal, 12).frame(height: 42)
    }
}
