import ReaderCore
import SwiftUI

struct Sidebar: View {
    @ObservedObject var d: Desk
    let visible: Bool
    @State private var mountedOutline = false
    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $d.files) {
                Text(L("目录", "Outline")).tag(false)
                Text(L("文件", "Files")).tag(true)
            }.pickerStyle(.segmented).labelsHidden().padding(14)
            // Repeatedly attaching a field editor and table under SwiftUI
            // accumulates observations. Reuse this pair until the folder closes.
            ZStack {
                if d.folder.ref != nil || (visible && d.files) {
                    Files(d: d, tree: d.folder, visible: visible && d.files)
                        .presented(visible && d.files)
                }
                let show = visible && !d.files && !d.outline.isEmpty
                if show || mountedOutline {
                    OutlineList(desk: d, visible: show, version: d.outlineVersion,
                                active: show ? d.outlineRow : nil, focus: d.outlineFocus,
                                dark: d.library.dark, chinese: d.library.chinese)
                        .presented(show)
                        .onAppear { mountedOutline = true }
                }
                if visible && !d.files && d.outline.isEmpty {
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
            HStack {
                Image(systemName: "folder").foregroundStyle(.secondary)
                Text(root.url.lastPathComponent).font(.headline).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                if tree.loading {
                    Tool("stop.circle", L("停止扫描", "Stop scanning")) { tree.stopLoading() }
                } else {
                    Tool("arrow.clockwise", L("刷新文件夹", "Refresh folder")) { tree.refresh() }
                }
                Menu {
                    Button(L("打开其他文件夹…", "Open another folder…")) { d.panel(folder: true) }
                    Button(L("在 Finder 中显示", "Reveal in Finder")) {
                        NSWorkspace.shared.activateFileViewerSelecting([root.url])
                    }
                    Divider()
                    Button(L("关闭文件夹", "Close folder")) { d.closeFolder() }
                } label: {
                    Image(systemName: "ellipsis").frame(width: 29, height: 28)
                }
                .iconMenuStyle().frame(width: 30)
                .accessibilityLabel(L("文件夹操作", "Folder actions")).help(L("文件夹操作", "Folder actions"))
            }.padding(.horizontal, 16)
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
                FolderSearch(desk: d, visible: visible, filter: tree.filter, request: tree.requestFocus)
                if !tree.filter.isEmpty {
                    Button {
                        tree.clear(revealing: d.active.url)
                        tree.requestFocus = UUID()
                    } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                            .frame(width: 20, height: 24).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel(L("清除筛选", "Clear filter"))
                } else {
                    Text("⌥⌘F").font(.system(size: 11)).foregroundStyle(.secondary).accessibilityHidden(true)
                }
            }.padding(.horizontal, 8).frame(height: 29)
                .background(.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 7))
                .padding(.horizontal, 12).padding(.vertical, 8)
            if !tree.error.isEmpty {
                Text(tree.error).font(.caption).foregroundStyle(.secondary).padding(.horizontal, 12)
            }
            if !tree.filter.isEmpty {
                HStack {
                    Text(tree.ready ? L("\(tree.rows.count) 项", tree.rows.count == 1 ? "1 result" : "\(tree.rows.count) results") : L("查找中…", "Searching…"))
                    Spacer()
                    if tree.ready && !tree.rows.isEmpty { Text(L("↑ ↓ 选择   ↩ 打开", "↑ ↓ Select   ↩ Open")) }
                }.font(.system(size: 11)).foregroundStyle(.secondary).padding(.horizontal, 16).frame(height: 23)
            }
            ZStack(alignment: .top) {
                FolderList(desk: d, visible: visible, version: tree.version, cursor: tree.cursor, active: d.active.url,
                           dark: d.library.dark, chinese: d.library.chinese)
                    .opacity(tree.filter == tree.displayedFilter ? 1 : 0.45)
                if tree.rows.isEmpty && tree.ready && tree.error.isEmpty {
                    Text(tree.filter.isEmpty ? L("没有 Markdown 文件", "No Markdown files") : L("没有匹配的文件", "No matches"))
                        .foregroundStyle(.secondary).padding(.top, 14)
                }
            }
        } else {
            Spacer()
            Button(L("打开文件夹…", "Open folder…")) { d.panel(folder: true) }
            Spacer()
        }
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
                    Button(action: d.showMarkdownDefaults) {
                        Label(MarkdownDefaultsView.commandTitle, systemImage: "macwindow")
                    }.buttonStyle(QuietAction(prominent: true)).padding(.top, compact ? 6 : 12)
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
                            .buttonStyle(QuietAction())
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
                                if library.recent.isEmpty,
                                    let file = Bundle.main.url(
                                        forResource: library.chinese ? "使用指南" : "Getting Started", withExtension: "md"
                                    )
                                {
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
                Text(key).font(.system(size: 12)).opacity(0.82)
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
                    let folder = parent ?? (ref.url.path.hasPrefix(Bundle.main.bundlePath)
                        ? "Leafglide" : ref.url.deletingLastPathComponent().lastPathComponent)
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
