import ReaderCore
import SwiftUI

extension Desk {
    func openChanges() {
        guard let current = visibleChanges, window?.attachedSheet == nil else { return }
        jump?.dismiss(restore: false)
        settings = false
        review = current
    }

    // All actions are tied to the version the user actually saw. A second
    // save must never redirect a click to a different version or line.
    @discardableResult
    func applyReviewedChange(_ revision: UUID) -> Bool {
        guard review?.revision == revision, visibleChanges?.revision == revision else { return false }
        return applyPendingUpdate(revision)
    }

    @discardableResult
    func visitChange(_ index: Int, revision: UUID) -> Bool {
        guard let current = visibleChanges, current.revision == revision, review?.revision == revision,
            doc?.revision == revision, doc?.source.text.isEmpty == false, current.regions.indices.contains(index),
            staged == nil,
            !copying, !busy, jump == nil
        else { return false }
        let target = current.regions[index].sourcePosition
        review = nil
        record()
        pauseFollowing()
        if !source { toggleMode() }
        reader.jump(to: target)
        reader.takeFocus()
        return true
    }
}

struct ChangeReview: View {
    @ObservedObject var desk: Desk
    let changes: RevisionChanges
    private var current: Bool { desk.visibleChanges?.revision == changes.revision }
    private var tint: Color { desk.library.tint }
    private var needsRefresh: Bool { current && desk.pending }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "text.badge.checkmark")
                    .font(.system(size: 20)).foregroundStyle(tint)
                VStack(alignment: .leading, spacing: 3) {
                    Text(L("最近改动", "Recent changes")).font(.headline)
                    Text(desk.active.name).font(.callout).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle)
                }
                Spacer()
                if current {
                    Text(needsRefresh ? L("待刷新", "Pending") : L("已刷新", "Updated"))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(needsRefresh ? Color.primary : tint)
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background((needsRefresh ? Color.orange : tint).opacity(0.12), in: Capsule())
                }
                Tool("xmark", L("关闭改动摘要", "Close changes")) { desk.review = nil }
            }.padding(.leading, 18).padding(.trailing, 12).padding(.vertical, 14)
            Divider()
            if !current {
                HStack {
                    Text(L("文件状态已变化，原对照已过期。", "The file changed again. This comparison has expired."))
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    if desk.visibleChanges != nil {
                        Button(L("查看最新", "Show latest")) { desk.openChanges() }.buttonStyle(ReaderAction(.primary))
                    }
                }.padding(18)
            } else {
                ViewThatFits(in: .vertical) {
                    content.fixedSize(horizontal: false, vertical: true)
                    ScrollView { content }
                }.frame(maxHeight: 324)
                Divider()
                HStack(spacing: 10) {
                    if needsRefresh {
                        Text(L("刷新会清除当前选区。", "Refreshing clears the current selection."))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button(L("保留选区", "Keep selection")) { desk.review = nil }.buttonStyle(ReaderAction(.secondary))
                        Button(L("立即刷新", "Refresh now")) { desk.applyReviewedChange(changes.revision) }
                            .buttonStyle(ReaderAction(.primary)).disabled(desk.copying || desk.loading)
                    } else if desk.busy || desk.copying {
                        Text(L("清除选区并结束复制后可跳转。", "Finish copying and clear the selection to jump."))
                    } else {
                        Text(L("显示改动范围的开头，行号按源码计算。", "Excerpts show the start of each range in Markdown source."))
                            .foregroundStyle(.secondary)
                    }
                }.font(.callout).padding(.horizontal, 18).padding(.vertical, 12)
            }
        }
        .frame(width: 482)
        .onExitCommand { desk.review = nil }
        .background(Color(nsColor: .windowBackgroundColor))
        .tint(tint)
    }
    private var content: some View {
        VStack(alignment: .leading, spacing: 14) {
            if changes.bomChanged {
                Label(
                    changes.hasBOM
                        ? L("增加了 UTF-8 BOM", "Added UTF-8 BOM") : L("移除了 UTF-8 BOM", "Removed UTF-8 BOM"),
                    systemImage: "doc.badge.gearshape"
                ).font(.callout)
            }
            ForEach(changes.regions.indices, id: \.self) { i in
                let region = changes.regions[i]
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text(location(region)).font(.system(size: 12, weight: .medium))
                        if let endings = region.endings {
                            Text(endings.0 + " → " + endings.1).font(.caption.monospaced()).foregroundStyle(
                                .secondary)
                        }
                        Spacer()
                        if !needsRefresh && !desk.busy && !desk.copying && desk.doc?.source.text.isEmpty == false
                        {
                            let title =
                                region.displayedAfter.isEmpty
                                ? L("定位删除处", "Show removal point") : L("定位源码", "Show in source")
                            Button {
                                desk.visitChange(i, revision: changes.revision)
                            } label: {
                                Label(title, systemImage: "arrow.up.forward")
                                    .font(.system(size: 12, weight: .medium)).foregroundStyle(tint)
                            }.buttonStyle(.plain)
                                .accessibilityLabel(location(region) + " · " + title)
                        }
                    }
                    if !region.displayedBefore.isEmpty {
                        line(region.oldText, other: region.newText, added: false)
                    }
                    if !region.displayedAfter.isEmpty { line(region.newText, other: region.oldText, added: true) }
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 18).padding(.vertical, 14)
    }
    private func location(_ r: RevisionChanges.Region) -> String {
        let removed = r.displayedAfter.isEmpty
        let range = removed ? r.displayedBefore : r.displayedAfter
        let first = range.lowerBound + 1
        let position = range.count == 1 ? "\(first)" : "\(first)–\(range.upperBound)"
        if desk.library.language == .english && range.count > 1 {
            if removed { return "Removed · Old lines \(position)" }
            return (r.displayedBefore.isEmpty ? "Added" : "Changed") + " · Lines \(position)"
        }
        if removed {
            return L("删除 · 原第 \(position) 行", "Removed · Old line \(position)")
        }
        let action = r.displayedBefore.isEmpty ? L("新增", "Added") : L("修改", "Changed")
        return action + L(" · 第 \(position) 行", " · Line \(position)")
    }
    // These are bounded excerpts only. Comparing UTF-8 per Character also
    // reveals a spelling change between composed and decomposed Unicode.
    static func highlight(_ text: String, comparedTo other: String) -> Range<String.Index>? {
        guard !text.isEmpty, !other.isEmpty else { return nil }
        var lhs = text[...]
        var rhs = other[...]
        while let a = lhs.first, let b = rhs.first, a.utf8.elementsEqual(b.utf8) {
            lhs.removeFirst()
            rhs.removeFirst()
        }
        while let a = lhs.last, let b = rhs.last, a.utf8.elementsEqual(b.utf8) {
            lhs.removeLast()
            rhs.removeLast()
        }
        guard !lhs.isEmpty else { return nil }
        var start = lhs.startIndex
        var end = lhs.endIndex
        if lhs.first?.isNumber == true {
            while start > text.startIndex && text[text.index(before: start)].isNumber {
                text.formIndex(before: &start)
            }
        }
        if lhs.last?.isNumber == true {
            while end < text.endIndex && text[end].isNumber { text.formIndex(after: &end) }
        }
        return start..<end
    }
    private func emphasized(_ text: String, comparedTo other: String, color: Color) -> AttributedString {
        guard let range = Self.highlight(text, comparedTo: other) else { return AttributedString(text) }
        var result = AttributedString(text[..<range.lowerBound])
        var span = AttributedString(text[range])
        span.backgroundColor = color.opacity(desk.library.dark ? 0.32 : 0.18)
        span.font = .system(size: 12, weight: .semibold, design: .monospaced)
        result += span
        result += AttributedString(text[range.upperBound...])
        return result
    }
    private func line(_ text: String, other: String, added: Bool) -> some View {
        let color = added ? tint : Color(nsColor: .systemRed)
        let blank = text.isEmpty ? L("空行", "Blank line") : ""
        return HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: added ? "plus" : "minus")
                .font(.system(size: 11, weight: .semibold)).frame(width: 12).foregroundStyle(color)
            Text(text.isEmpty ? AttributedString(blank) : emphasized(text, comparedTo: other, color: color))
                .font(.system(size: 12, design: .monospaced)).lineLimit(3)
                .foregroundStyle(text.isEmpty ? .secondary : .primary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(color.opacity(desk.library.dark ? 0.16 : 0.08), in: RoundedRectangle(cornerRadius: 6))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel((added ? L("新版，", "New, ") : L("原文，", "Old, ")) + (text.isEmpty ? blank : text))
    }
}
