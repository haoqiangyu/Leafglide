import ReaderCore
import SwiftUI

struct Sidebar: View {
    @ObservedObject var d: Desk
    let visible: Bool
    @State private var mountedOutline = false
    var body: some View {
        VStack(spacing: 0) {
            Picker(L("侧栏", "Sidebar"), selection: $d.files) {
                Text(L("目录", "Outline")).tag(false)
                Text(L("文件", "Files")).tag(true)
            }
            .pickerStyle(.segmented).labelsHidden().sidebarModeHints()
            .padding(.horizontal, 12).frame(height: 52)
            if !d.files && d.hasHeadings {
                outlineSearch
                    .background(.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 7))
                    .padding(.horizontal, 12).padding(.bottom, 8)
            }
            ZStack {
                if d.folder.ref != nil || (visible && d.files) {
                    let showFiles = visible && d.files
                    Files(d: d, tree: d.folder, visible: showFiles)
                        .presented(showFiles)
                        .hideHints(!showFiles)
                }
                let show = visible && !d.files && !d.outline.isEmpty
                if show || mountedOutline {
                    OutlineList(desk: d, visible: show, version: d.outlineVersion,
                                active: show ? d.outlineRow : nil, cursor: d.outlineCursor, focus: d.outlineFocus,
                                dark: d.library.dark, language: d.library.language)
                        .presented(show)
                        .allowsHitTesting(!d.filteringOutline)
                        .onAppear { mountedOutline = true }
                }
                if visible && !d.files && d.hasHeadings && d.outline.isEmpty {
                    Text(d.filteringOutline ? L("正在查找…", "Searching…") : L("没有匹配的标题", "No matching headings"))
                        .foregroundStyle(.secondary).multilineTextAlignment(.center)
                        .padding(14).frame(maxHeight: .infinity, alignment: .top)
                }
                if visible && !d.files && !d.hasHeadings {
                    VStack {
                        Spacer()
                        Image(systemName: "list.bullet.indent").font(.title).foregroundStyle(.tertiary)
                        Text(L("暂无标题", "No headings")).foregroundStyle(.secondary).padding(.top, 10)
                        Spacer()
                    }
                }
            }
            if visible && d.doc != nil {
                Divider()
                HStack(spacing: 9) {
                    Image(systemName: "book.closed").foregroundStyle(d.library.tint)
                    Text(d.source ? L("源码", "Source") : L("阅读进度", "Reading progress"))
                        .lineLimit(1)
                    Spacer()
                    Text("\(d.progress)%").monospacedDigit()
                }.font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary).padding(.horizontal, 16)
                    .frame(
                        height: 36)
            } else if !visible {
                Spacer()
            }
        }.background(Color(nsColor: .windowBackgroundColor))
    }

    @ViewBuilder private var outlineSearch: some View {
        let title = L("搜索目录", "Search outline")
        if d.outlineSearchOpen {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
                QueryField(desk: d, request: d.outlineRequest, visible: visible,
                           query: d.outlineFilter, hint: title, outline: true)
                if !d.outlineFilter.isEmpty {
                    if !d.filteringOutline && !d.outline.matchRows.isEmpty {
                        Text("\(d.outlineMatch + 1)/\(d.outline.matchRows.count)")
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary).fixedSize()
                    }
                    Button { d.filterOutline(""); d.openOutlineSearch() } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                            .frame(width: 20, height: 24).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel(L("清除筛选", "Clear filter"))
                        .toolbarHint(L("清除筛选", "Clear filter"), .clearFilter, highlight: true)
                        .keyboardShortcut(ToolbarKey.clearFilter.keyboardShortcut)
                        .disabled(!d.outlineSearchVisible || d.jump != nil)
                }
                MatchCaseButton(selected: d.outlineExact, shortcut: .outlineCase) { d.toggleOutlineCase() }
                    .keyboardShortcut(ToolbarKey.outlineCase.keyboardShortcut)
                    .disabled(!d.outlineSearchVisible || d.jump != nil)
            }.padding(.leading, 8).padding(.trailing, 2).frame(height: 29)
        } else {
            Button { d.openOutlineSearch() } label: {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                    Text(title).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .foregroundStyle(.secondary).padding(.horizontal, 8).frame(height: 29).contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityLabel(title).toolbarHint(title, .outlineSearch, highlight: true)
        }
    }
}
private struct Files: View {
    @ObservedObject var d: Desk
    @ObservedObject var tree: Folder
    let visible: Bool
    var body: some View {
        VStack(spacing: 0) { contents }
    }
    @ViewBuilder var contents: some View {
        if let root = tree.ref {
            HStack(spacing: 3) {
                Image(systemName: "folder").foregroundStyle(.secondary)
                Text(root.url.lastPathComponent).font(.headline).lineLimit(1).truncationMode(.middle)
                    .help(root.url.path)
                Spacer(minLength: 0)
                let title = L("文件夹操作", "Folder actions")
                MoreActions(kind: .folder, desk: d, title: title)
                    .frame(width: 34, height: 32)
                    .toolbarHint(title, .folderActions, highlight: true)
                    .disabled(!d.folderVisible)
            }.padding(.leading, 16).padding(.trailing, 9)
            fileTree(visible: visible).padding(.top, 6)
        } else {
            OpenDocuments(d: d)
        }
    }

    private func fileTree(visible: Bool) -> some View {
        VStack(spacing: 0) {
            if !tree.error.isEmpty {
                Text(tree.error).font(.caption).foregroundStyle(.secondary)
                    .padding(.horizontal, 12).padding(.bottom, 6)
            }
            ZStack(alignment: .top) {
                FolderList(desk: d, visible: visible, version: tree.version, cursor: tree.cursor, active: d.active.url,
                           dark: d.library.dark, language: d.library.language)
                if tree.rows.isEmpty && tree.ready && tree.error.isEmpty {
                    Text(L("没有 Markdown 文件", "No Markdown files"))
                        .foregroundStyle(.secondary).padding(.top, 14)
                }
            }
        }
    }
}

/// Show only documents the user has already opened. Reading a single file
/// never implies permission to enumerate its parent or watch its siblings.
private struct OpenDocuments: View {
    @ObservedObject var d: Desk

    var body: some View {
        let title = L("已打开的文档", "Open documents")
        Text(title).font(.callout.weight(.medium)).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.bottom, 6)
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(d.tabLabels) { tab in
                        if let url = tab.url {
                            let active = tab.id == d.active.id
                            Button {
                                if let live = d.tabs.first(where: { $0.id == tab.id }) {
                                    d.activate(live)
                                    d.reader.takeFocus()
                                }
                            } label: {
                                HStack(spacing: 9) {
                                    Image(systemName: active ? "book" : "doc.text")
                                        .frame(width: 16).foregroundStyle(active ? d.library.tint : Color.secondary)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(tab.name).fontWeight(active ? .semibold : .regular)
                                        Text(tab.parent ?? url.readerFolder())
                                            .font(.caption).foregroundStyle(.secondary)
                                    }.lineLimit(1).truncationMode(.middle)
                                }
                                .padding(.horizontal, 9).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                .background(active ? d.library.tint.opacity(0.12) : .clear,
                                            in: RoundedRectangle(cornerRadius: 6))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain).help(url.path)
                            .accessibilityLabel(tab.title).accessibilityAddTraits(active ? .isSelected : [])
                            .contextMenu {
                                Button(L("在 Finder 中显示", "Reveal in Finder")) {
                                    NSWorkspace.shared.activateFileViewerSelecting([url])
                                }
                            }
                        }
                    }
                }.padding(.horizontal, 9)
            }
            .onChange(of: d.active.id, initial: true) { _, id in proxy.scrollTo(id) }
        }
        Button { d.panel(folder: true) } label: {
            Label(L("打开文件夹…", "Open folder…"), systemImage: "folder")
        }.buttonStyle(ReaderAction(.toolbar))
            .toolbarHint(L("打开文件夹…", "Open folder…"), .openFolder)
            .padding(.vertical, 10)
    }
}

struct Welcome: View {
    @ObservedObject var d: Desk
    let visible: Bool
    @ObservedObject var library = Library.shared
    var body: some View {
        GeometryReader { geo in
            let compact = geo.size.width < 640
            let tight = geo.size.width < 780
            let layout = compact
                ? AnyLayout(VStackLayout(spacing: 14)) : AnyLayout(HStackLayout(spacing: tight ? 24 : 52))
            layout {
                VStack(alignment: compact ? .center : .leading, spacing: 0) {
                    HStack(spacing: 10) {
                        Image(nsImage: NSApp.applicationIconImage).resizable().frame(
                            width: compact ? 44 : (tight ? 60 : 76), height: compact ? 44 : (tight ? 60 : 76))
                        Text("Leafglide").font(.system(size: tight ? 26 : 32, weight: .bold, design: .rounded))
                    }.padding(.bottom, compact ? 12 : 32)
                    let buttons =
                        compact ? AnyLayout(HStackLayout(spacing: 10)) : AnyLayout(VStackLayout(spacing: 10))
                    buttons {
                        launch("doc.badge.plus", L("打开文件", "Open file"), "⌘O", true)
                        launch("folder", L("打开文件夹", "Open folder"), "⇧⌘O", false)
                    }
                    if !compact {
                        Text(L("也可拖入文件或文件夹", "Or drop files or folders here"))
                            .foregroundStyle(.secondary).font(.callout).padding(.top, 18).padding(.leading, 4)
                    }
                }.frame(width: compact ? nil : (tight ? 224 : 262))
                if !compact { Divider().frame(height: 300) }
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text(library.recent.isEmpty ? L("开始阅读", "Get started") : L("最近打开", "Recently opened"))
                            .font(.system(size: 15, weight: .semibold))
                        Spacer()
                        if !library.remembersReading {
                            Label(L("不保存阅读历史", "History off"), systemImage: "eye.slash")
                                .font(.caption).foregroundStyle(.secondary)
                        } else if !library.recent.isEmpty {
                            Tool("magnifyingglass", L("搜索最近文件 (⌥⌘O)", "Search recent files (⌥⌘O)")) {
                                d.openRecentSearch()
                            }
                            Button(L("清空列表", "Clear list")) {
                                library.remove()
                                d.notify(
                                    L("已清空列表，保留阅读位置和原文件", "List cleared. Reading positions and files are unchanged."),
                                    tone: .success)
                            }
                            .buttonStyle(ReaderAction(.quiet))
                            .help(L("清空列表，保留阅读位置和原文件", "Keep reading positions and files"))
                        }
                    }.padding(.horizontal, 10)
                    ScrollView {
                        if visible {
                            LazyVStack(spacing: 3) {
                                let parents = Paths.tabParents(library.recent.map(\.url))
                                ForEach(library.recent) { ref in
                                    let place = library.place(for: ref)
                                    RecentRow(
                                        ref: ref, open: { app.recent(ref, in: d) }, parent: parents[ref.url],
                                        source: place.source, percent: place.percent
                                    ).contextMenu {
                                        if place.anchor != nil {
                                            Button(L("从头阅读", "Read from Beginning")) {
                                                app.recent(ref, in: d, fromStart: true)
                                            }
                                            Divider()
                                        }
                                        Button(L("从列表中移除", "Remove from list")) { library.remove(ref.url) }
                                        Button(L("在 Finder 中显示", "Reveal in Finder")) {
                                            NSWorkspace.shared.activateFileViewerSelecting([ref.url])
                                        }
                                    }
                                }
                                if library.recent.isEmpty, let file = library.language.guide {
                                    RecentRow(ref: Reference(file), open: { app.open(file, in: d) })
                                }
                            }
                            // Drop layout keys for paths removed from history.
                            .id(library.recentRevision)
                        }
                    }
                }.frame(maxWidth: 355, maxHeight: compact ? .infinity : 300)
            }.padding(tight ? 18 : 28).frame(width: geo.size.width, height: geo.size.height)
        }
    }
    func launch(_ icon: String, _ name: String, _ key: String, _ primary: Bool) -> some View {
        Button {
            d.panel(folder: !primary)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: icon).font(.system(size: 15, weight: .medium))
                Text(name).fontWeight(.medium).lineLimit(1)
                Spacer(minLength: 4)
                Text(verbatim: key).environment(\.layoutDirection, .leftToRight).font(.system(size: 12)).opacity(0.82)
            }.padding(.horizontal, 14).frame(height: 42)
                .foregroundStyle(primary ? (library.dark ? Color.black : Color.white) : Color.primary)
                .background(
                    primary ? library.tint : Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8)
                )
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}
private struct RecentRow: View {
    let ref: Reference, open: () -> Void
    var parent: String? = nil
    var source = false
    var percent: Int? = nil
    @State private var hover = false
    private var status: String {
        let mode = source ? L("源码", "Source") : L("正文", "Reader")
        if let percent, percent > 0 {
            return L("继续阅读 · \(mode) · \(percent)%", "Resume · \(mode) · \(percent)%")
        }
        return source ? mode : ""
    }
    var body: some View {
        Button(action: open) {
            HStack(spacing: 12) {
                Image(systemName: source ? "chevron.left.forwardslash.chevron.right" : "doc.text")
                    .font(.system(size: source ? 17 : 21, weight: .light))
                    .foregroundStyle(Library.shared.tint).frame(width: 24).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(ref.url.lastPathComponent).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                    let folder = parent ?? ref.url.readerFolder()
                    Text(source ? L("源码 · \(folder)", "Source · \(folder)") : folder)
                    .font(.caption).foregroundStyle(Color.primary.opacity(0.68)).lineLimit(1)
                    .truncationMode(source || parent != nil ? .tail : .head)
                }
                Spacer(minLength: 0)
                if let percent, percent > 0 {
                    VStack(alignment: .trailing, spacing: 5) {
                        Text("\(percent)%").font(.system(size: 11, weight: .medium, design: .rounded))
                            .monospacedDigit().foregroundStyle(Color.primary.opacity(0.74))
                        Capsule().fill(Color.primary.opacity(0.11)).frame(width: 42, height: 3)
                            .overlay(alignment: .leading) {
                                Capsule().fill(Library.shared.tint)
                                    .frame(width: max(3, 42 * CGFloat(percent) / 100))
                            }
                    }.fixedSize().accessibilityHidden(true)
                } else {
                    Image(systemName: "arrow.up.right").foregroundStyle(.secondary)
                        .opacity(hover ? 1 : 0).accessibilityHidden(true)
                }
            }.padding(.leading, 10).padding(.trailing, 16).frame(height: 50).background(
                hover ? Color.primary.opacity(0.06) : .clear, in: RoundedRectangle(cornerRadius: 7)
            )
            .contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { [binding = $hover] in binding.wrappedValue = $0 }
            .accessibilityValue(Text(status))
            .help(status.isEmpty ? ref.url.path : status + "\n" + ref.url.path)
    }
}
