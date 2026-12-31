import ReaderCore
import ReaderRendering
import SwiftUI

private var imagePrivacyHint: String {
    L("加载时，图片服务器会收到你的网络地址。", "Image servers receive your network address when images load.")
}
private var httpWarning: String {
    L("HTTP 未加密，仅允许在本篇中手动加载。", "HTTP is unencrypted. Allow it manually for this document only.")
}
private var trustedTitle: String { L("受信任的网站", "Trusted sites") }

// A user may have deliberately switched back to manual with a saved list.
// Adding one site must not silently reactivate the other sites.
private extension View {
    func confirmResumingTrust(_ pending: Binding<String?>, apply: @escaping (String) -> Void) -> some View {
        alert(L("同时恢复所有受信任网站的自动加载？", "Resume automatic loading for all trusted sites?"),
              isPresented: Binding(get: { pending.wrappedValue != nil },
                                   set: { if !$0 { pending.wrappedValue = nil } }),
              presenting: pending.wrappedValue) { site in
            Button(L("取消", "Cancel"), role: .cancel) {}
            Button(L("始终信任", "Always trust")) { apply(site) }
        } message: { site in
            Text(verbatim: site)
        }
    }
}

struct RemoteImageSettings: View {
    @Binding var policy: RemoteImagePolicy
    @State private var address = ""
    @State private var pending: String?
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Picker(L("外链图片", "Remote images"), selection: $policy.mode) {
                Text(L("手动加载", "Manual")).tag(RemoteImagePolicy.Mode.manual)
                Text(L("仅限受信任的网站", "Trusted sites only")).tag(RemoteImagePolicy.Mode.trusted)
                Text(L("所有 HTTPS 网站", "All HTTPS sites")).tag(RemoteImagePolicy.Mode.allHTTPS)
            }.fixedSize(horizontal: false, vertical: true)
            Text(imagePrivacyHint).font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            DisclosureGroup(isExpanded: $expanded) {
                VStack(spacing: 6) {
                    HStack {
                        TextField("images.example.com", text: $address)
                            .environment(\.layoutDirection, .leftToRight)
                            .accessibilityLabel(trustedTitle)
                            .onSubmit { add() }
                        Button(L("添加", "Add"), action: add)
                            .disabled(normalized == nil || policy.trusted.contains(normalized ?? ""))
                    }
                    if !address.isEmpty && normalized == nil {
                        Text(L("请输入域名，可带端口号。", "Enter a hostname with an optional port."))
                            .font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if !policy.trusted.isEmpty {
                        ScrollView {
                            LazyVStack(spacing: 0) {
                                ForEach(policy.trusted.sorted(), id: \.self) { site in
                                    HStack {
                                        Text(verbatim: site).lineLimit(1).truncationMode(.middle).help(site)
                                        Spacer()
                                        Button {
                                            policy.trusted.remove(site)
                                        } label: {
                                            Image(systemName: "minus.circle").frame(width: 24, height: 24)
                                        }.buttonStyle(.plain)
                                            .accessibilityLabel(L("从列表移除", "Remove from list") + " " + site)
                                    }
                                }
                            }
                        }.frame(height: CGFloat(min(4, policy.trusted.count)) * 24)
                    }
                }.padding(.top, 4)
            } label: {
                Text(trustedTitle + " (\(policy.trusted.count))").font(.callout)
            }
        }
        .confirmResumingTrust($pending, apply: save)
    }

    private var normalized: String? { RemoteImageSite.trustedAddress(address) }
    private func add() {
        guard let normalized, !policy.trusted.contains(normalized) else { return }
        if policy.mode == .manual && !policy.trusted.isEmpty { pending = normalized }
        else { save(normalized) }
    }
    private func save(_ site: String) {
        policy.trust(site)
        address = ""
    }
}

struct RemoteImageBar: View {
    @ObservedObject var desk: Desk
    @ObservedObject var library: Library
    let document: Snapshot
    @State private var catalog: RemoteImageCatalog?

    var body: some View {
        VStack(spacing: 0) {
            if !desk.source, !desk.active.imageBarHidden, let catalog, catalog.revision == document.revision {
                let policy = library.options.imagePolicy
                let blocked = catalog.sites.filter { !policy.allows($0) && !desk.active.imageSites.contains($0) }
                if !blocked.isEmpty {
                    let count = blocked.reduce(0) { $0 + (catalog.counts[$1] ?? 0) }
                    notice(blocked, count: count)
                    Divider()
                }
            }
        }
        .task(id: document.revision) {
            let job = Task.detached(priority: .utility) { [document] in
                RemoteImageCatalog(document, cancelled: { Task.isCancelled })
            }
            let result = await withTaskCancellationHandler(operation: { await job.value }, onCancel: { job.cancel() })
            if !Task.isCancelled, desk.doc?.revision == document.revision { catalog = result }
        }
        .sheet(isPresented: $desk.imagePanel) {
            if let catalog, catalog.revision == document.revision {
                ImageSitesSheet(desk: desk, library: library, catalog: catalog)
            } else {
                ProgressView(L("正在加载…", "Loading…")).padding(32)
            }
        }
    }

    private func notice(_ sites: [RemoteImageSite], count: Int) -> some View {
        let secure = sites.filter(\.secure)
        let total = sites.count
        let summary = L("未加载外链图片 \(count) 张 · \(total) 个来源", "Remote images blocked: \(count) · Sites: \(total)")
        let action = secure.count == total ? L("加载本篇外链图片", "Load remote images") : L("加载 HTTPS 图片", "Load HTTPS images")
        return HStack(spacing: 8) {
            Image(systemName: "photo.on.rectangle").foregroundStyle(library.tint).accessibilityHidden(true)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    Text(summary).fixedSize()
                    Spacer(minLength: 0)
                    if !secure.isEmpty {
                        Button(action) {
                            desk.setImageAccess(desk.active.imageSites.union(secure), for: document.revision)
                        }.buttonStyle(ReaderAction(.secondary)).fixedSize().help(imagePrivacyHint)
                    }
                    sitesButton
                }.fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 6) {
                    ViewThatFits(in: .horizontal) {
                        Text(summary).fixedSize()
                        Text(L("外链图片", "Remote images") + " · \(count)").fixedSize()
                        Text(verbatim: "×\(count)")
                    }.help(summary).accessibilityLabel(summary)
                    Spacer(minLength: 0)
                    sitesButton
                }
            }
            Button {
                desk.objectWillChange.send()
                desk.active.imageBarHidden = true
            } label: {
                Image(systemName: "xmark").frame(width: 24, height: 24).contentShape(Rectangle())
            }.buttonStyle(.plain).foregroundStyle(.secondary)
                .accessibilityLabel(L("关闭提示", "Dismiss message"))
        }.font(.callout).controlSize(.small).padding(.horizontal, 14).padding(.vertical, 5)
            .background(library.tint.opacity(0.065))
    }

    private var sitesButton: some View {
        Button(L("选择网站…", "Choose sites…")) { desk.showImageSites() }
            .buttonStyle(ReaderAction(.quiet)).fixedSize()
    }
}

private struct ImageSitesSheet: View {
    @ObservedObject var desk: Desk
    @ObservedObject var library: Library
    let catalog: RemoteImageCatalog
    private var policy: RemoteImagePolicy { library.options.imagePolicy }
    @State private var pending: String?

    private func trust(_ name: String) {
        guard desk.doc?.revision == catalog.revision else { return }
        library.options.imagePolicy.trust(name)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(L("外链图片", "Remote images"), systemImage: "photo.on.rectangle").font(.headline)
            Text(imagePrivacyHint).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if catalog.sites.contains(where: { !$0.secure }) {
                Label(httpWarning, systemImage: "lock.open").fixedSize(horizontal: false, vertical: true)
            }
            if catalog.sites.isEmpty {
                Text(L("本篇没有外链图片", "No remote images in this document")).padding(.vertical)
            } else {
                Divider()
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 8) {
                            ForEach(catalog.sites, id: \.self) { site in
                                siteRow(site).id(site)
                            }
                        }
                    }.frame(height: CGFloat(min(catalog.sites.count, 5)) * 58)
                        .onAppear {
                            if let site = desk.focusedImageSite { proxy.scrollTo(site, anchor: .center) }
                        }
                }
                Divider()
            }
            HStack {
                let secure = catalog.sites.filter { $0.secure && !policy.allows($0) && !desk.active.imageSites.contains($0) }
                if secure.count > 1 {
                    Button(L("加载 HTTPS 图片", "Load HTTPS images")) {
                        desk.setImageAccess(desk.active.imageSites.union(secure), for: catalog.revision)
                    }.buttonStyle(ReaderAction(.secondary))
                }
                Spacer()
                Button(L("完成", "Done")) { desk.imagePanel = false }
                    .buttonStyle(ReaderAction(.primary)).keyboardShortcut(.defaultAction)
            }
        }.padding(20).frame(width: 472)
            .onExitCommand { desk.imagePanel = false }
            .confirmResumingTrust($pending, apply: trust)
    }

    private func siteRow(_ site: RemoteImageSite) -> some View {
        let granted = desk.active.imageSites.contains(site)
        let name = site.address
        let scheme = site.secure ? "HTTPS" : "HTTP"
        let labels = VStack(alignment: .leading, spacing: 3) {
            Text(verbatim: name).fontWeight(.medium).fixedSize(horizontal: false, vertical: true)
                .environment(\.layoutDirection, .leftToRight).textSelection(.enabled)
            Text(verbatim: "\(scheme)  ·  ×\(catalog.counts[site] ?? 0)").font(.caption).foregroundStyle(.secondary)
        }
        let controls = HStack(spacing: 6) {
            if policy.allows(site) {
                if policy.mode == .trusted {
                    Button(L("取消信任", "Stop trusting")) { library.options.imagePolicy.trusted.remove(name) }
                        .accessibilityHint(name)
                } else {
                    Text(L("自动加载", "Automatic")).font(.callout).foregroundStyle(.secondary)
                }
            } else {
                if site.secure {
                    Button(L("始终信任", "Always trust")) {
                        if policy.mode == .manual && !policy.trusted.isEmpty { pending = name }
                        else { trust(name) }
                    }.accessibilityHint(name)
                }
                Button(granted ? L("停止加载", "Stop loading") : L("仅本篇加载", "Allow for document")) {
                    var sites = desk.active.imageSites
                    if granted { sites.remove(site) } else { sites.insert(site) }
                    desk.setImageAccess(sites, for: catalog.revision)
                }.buttonStyle(ReaderAction(.secondary)).accessibilityHint("\(scheme) " + name)
            }
        }.controlSize(.small).buttonStyle(ReaderAction(.quiet))
        return ViewThatFits(in: .horizontal) {
            HStack {
                labels.fixedSize()
                Spacer(minLength: 8)
                controls.fixedSize()
            }
            VStack(alignment: .leading, spacing: 5) {
                labels
                controls
            }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 4)
        }.frame(minHeight: 50)
    }
}
