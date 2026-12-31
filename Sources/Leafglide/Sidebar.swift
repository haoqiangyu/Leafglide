import ReaderCore
import SwiftUI

struct Sidebar: View {
    @ObservedObject var d: Desk
    let visible: Bool
    @State private var mountedOutline = false
    var body: some View {
        VStack(spacing: 0) {
            Picker(L("侧栏", "Sidebar"), selection: $d.sidebarMode) {
                Text(L("目录", "Outline")).tag(0)
                Text(L("文件", "Files")).tag(1)
                Text(L("标记", "Marks")).tag(2)
            }
            .pickerStyle(.segmented).labelsHidden().sidebarModeHints()
            .controlSize(d.library.compactSettings ? .regular : .small)
            .padding(.horizontal, 12).frame(height: 52)
            if d.sidebarMode == 0 && d.hasHeadings {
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
                if visible && d.marksVisible { MarkList(owner: d.marks, desk: d) }
                let show = visible && d.sidebarMode == 0 && !d.outline.isEmpty
                if show || mountedOutline {
                    OutlineList(desk: d, visible: show, version: d.outlineVersion,
                                active: show ? d.outlineRow : nil, cursor: d.outlineCursor, focus: d.outlineFocus,
                                dark: d.library.dark, language: d.library.language)
                        .presented(show)
                        .allowsHitTesting(!d.filteringOutline)
                        .onAppear { mountedOutline = true }
                }
                if visible && d.sidebarMode == 0 && d.hasHeadings && d.outline.isEmpty {
                    Text(d.filteringOutline ? L("正在查找…", "Searching…") : L("没有匹配的标题", "No matching headings"))
                        .foregroundStyle(.secondary).multilineTextAlignment(.center)
                        .padding(14).frame(maxHeight: .infinity, alignment: .top)
                }
                if visible && d.sidebarMode == 0 && !d.hasHeadings {
                    VStack {
                        Spacer()
                        Image(systemName: "list.bullet.indent").font(.title).foregroundStyle(.tertiary)
                        Text(d.stream?.indexJob == nil ? L("暂无标题", "No headings") : L("正在查找…", "Searching…"))
                            .foregroundStyle(.secondary).multilineTextAlignment(.center)
                            .padding(.horizontal, 14).padding(.top, 10)
                        Spacer()
                    }
                }
            }
            // Resizing the file list while a document loads shifts its last rows.
            let showProgress = d.displayedURL != nil
            if visible && (showProgress || (d.files && d.folder.ref != nil)) {
                Divider().presented(showProgress)
                HStack(spacing: 9) {
                    Image(systemName: "book.closed").foregroundStyle(d.library.tint)
                    Text(d.stream != nil ? L("分段阅读", "Streaming") : d.source ? L("源码", "Source") : L("阅读进度", "Reading progress"))
                        .lineLimit(1)
                    Spacer()
                    Text("\(d.progress)%").monospacedDigit()
                }.font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary).padding(.horizontal, 16)
                    .frame(height: 36).presented(showProgress)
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
                    Text(d.library.options.includeTXT ? L("没有匹配的结果", "No matches") : L("没有 Markdown 文件", "No Markdown files"))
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
    @State private var expandedFolder: URL?
    @State private var allFolders = false
    private let actionHeight: CGFloat = 42
    var body: some View {
        GeometryReader { geo in
            let compact = geo.size.width < 640
            let tight = geo.size.width < 780
            let logoSize: CGFloat = compact ? 44 : (tight ? 60 : 76)
            let headerGap: CGFloat = compact ? 12 : 32
            // Keep the header in place when disclosing a folder's history.
            let shortList = library.recentFolders.count + library.recent.count <= 2
            let layout = compact
                ? AnyLayout(VStackLayout(spacing: 14))
                : AnyLayout(HStackLayout(alignment: .top, spacing: tight ? 24 : 52))
            layout {
                VStack(alignment: compact ? .center : .leading, spacing: 0) {
                    HStack(spacing: 10) {
                        Image(nsImage: NSApp.applicationIconImage).resizable()
                            .frame(width: logoSize, height: logoSize)
                        Text("Leafglide").font(.system(size: tight ? 26 : 32, weight: .bold, design: .rounded))
                    }.padding(.bottom, headerGap)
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
                if !compact { Divider() }
                VStack(alignment: .leading, spacing: library.hasRecent ? 10 : headerGap) {
                    HStack {
                        Label(L("最近打开", "Recent items"), systemImage: "clock")
                            .font(.system(size: 15, weight: .semibold)).lineLimit(1)
                            .accessibilityAddTraits(.isHeader)
                        Spacer()
                        if !library.remembersReading {
                            Label(L("不保存阅读历史", "History off"), systemImage: "eye.slash")
                                .font(.caption).foregroundStyle(.secondary)
                        } else if library.hasRecent {
                            if library.hasRecentFiles {
                                Tool("magnifyingglass", L("搜索最近文件 (⌥⌘O)", "Search recent files (⌥⌘O)")) {
                                    d.openRecentSearch()
                                }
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
                    }
                    // Center both titles on the same line regardless of list length.
                    .frame(height: compact ? nil : logoSize)
                    .padding(.horizontal, 10)
                    ScrollView {
                        if visible {
                            LazyVStack(alignment: .leading, spacing: 3) {
                                if !library.recentFolders.isEmpty {
                                    folderSection
                                }
                                if !library.recent.isEmpty {
                                    sectionTitle(L("文件", "Files"))
                                        .padding(.top, library.recentFolders.isEmpty ? 0 : 9)
                                }
                                let parents = Paths.tabParents(library.recent.map(\.url))
                                ForEach(library.recent) { ref in
                                    let place = library.place(for: ref)
                                    RecentRow(
                                        ref: ref, open: { app.recent(ref, in: d) }, parent: parents[ref.url],
                                        source: place.source, percent: place.percent
                                    ).contextMenu {
                                        Button(L("在新窗口打开", "Open in new window")) {
                                            app.make().open(ref)
                                        }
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
                                if !library.hasRecent {
                                    VStack(alignment: .leading, spacing: 10) {
                                        if library.remembersReading {
                                            Text(L("打开过的文件夹和文件会显示在这里", "Folders and files you open will appear here."))
                                                .foregroundStyle(.secondary).frame(minHeight: compact ? nil : actionHeight)
                                        }
                                        if let file = library.language.guide {
                                            Button { app.open(file, in: d) } label: {
                                                Label(L("使用指南", "User guide"), systemImage: "book")
                                                    .foregroundStyle(library.tint).frame(minHeight: compact ? 28 : actionHeight)
                                            }.buttonStyle(.plain)
                                        }
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 10)
                                }
                            }
                            // Drop layout keys for paths removed from history.
                            .id(library.recentRevision)
                        }
                    }
                    .scrollBounceBehavior(.basedOnSize)
                }.frame(maxWidth: 400)
            }
            .frame(maxHeight: compact ? .infinity : (shortList ? 252 : 344))
            .padding(tight ? 18 : 28)
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }
    private func sectionTitle(_ text: String) -> some View {
        Text(text).font(.callout.weight(.semibold)).foregroundStyle(.secondary)
            .padding(.horizontal, 10).frame(height: 22).accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder private var folderSection: some View {
        let folders = library.recentFolders
        let limit = library.recent.isEmpty || allFolders ? folders.count : 3
        HStack {
            sectionTitle(L("文件夹", "Folders"))
            Spacer()
            if !library.recent.isEmpty && folders.count > 3 {
                Button(allFolders ? L("折叠", "Collapse") : L("展开", "Expand")) { allFolders.toggle() }
                    .buttonStyle(ReaderAction(.quiet))
            }
        }
        ForEach(folders.prefix(limit)) { entry in
            let root = entry.root.url
            let expanded = expandedFolder == root
            HStack(spacing: 0) {
                RecentRow(ref: entry.root, open: { app.recentFolder(root, in: d) },
                          parent: (root.readerFolder(fullPath: true) as NSString).abbreviatingWithTildeInPath, folder: true)
                    .contextMenu {
                        Button(L("从列表中移除", "Remove from list")) { library.remove(root) }
                        Button(L("在 Finder 中显示", "Reveal in Finder")) {
                            NSWorkspace.shared.activateFileViewerSelecting([root])
                        }
                    }
                if !entry.visits.isEmpty {
                    Button { expandedFolder = expanded ? nil : root } label: {
                        HStack(spacing: 6) {
                            Text("\(entry.visits.count)").monospacedDigit()
                            Image(systemName: expanded ? "chevron.down" : "chevron.forward")
                                .font(.system(size: 10, weight: .semibold)).frame(width: 12)
                        }.frame(minWidth: 40, minHeight: 28).contentShape(Rectangle())
                    }.buttonStyle(ReaderAction(.quiet))
                        .help(expanded ? L("折叠文件夹", "Collapse folder") : L("展开文件夹", "Expand folder"))
                        .accessibilityLabel(expanded ? L("折叠文件夹", "Collapse folder") : L("展开文件夹", "Expand folder"))
                }
            }
            if expanded {
                let parents = Paths.tabParents(entry.visits.map(\.url))
                ForEach(entry.visits) { ref in
                    let place = library.place(for: ref)
                    RecentRow(ref: ref, open: { app.recentFolder(root, in: d, selecting: ref.url) },
                              parent: parents[ref.url], source: place.source, percent: place.percent)
                        .padding(.leading, 15)
                        .overlay(alignment: .leading) { Rectangle().fill(.separator).frame(width: 1) }
                        .padding(.leading, 21)
                }
            }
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
            }.padding(.horizontal, 14).frame(height: actionHeight)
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
    var folder = false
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
                Image(systemName: folder ? "folder" : source ? "chevron.left.forwardslash.chevron.right" : "doc.text")
                    .font(.system(size: source ? 17 : 21, weight: .light))
                    .foregroundStyle(Library.shared.tint).frame(width: 24).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(ref.url.lastPathComponent).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                    let path = parent ?? ref.url.readerFolder()
                    Text(source ? L("源码 · \(path)", "Source · \(path)") : path)
                    .font(.caption).foregroundStyle(Color.primary.opacity(0.68)).lineLimit(1)
                    .truncationMode(source || (parent != nil && !folder) ? .tail : .head)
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
                } else if !folder {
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
