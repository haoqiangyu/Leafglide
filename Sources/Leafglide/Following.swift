import ReaderCore
import SwiftUI

/// Transient, document-specific state. Never put an old snapshot, a watch
/// handle or an automatic jump-to-end preference in the saved session.
enum FollowState {
    case off
    case active
    case paused(Data)
    var visible: Bool {
        if case .off = self { return false }
        return true
    }
    var following: Bool {
        if case .active = self { return true }
        return false
    }
}

extension Tab {
    var followTitle: String {
        if case .paused = followState { return L("继续跟随新增内容", "Resume following new content") }
        return L("跟随新增内容", "Follow new content")
    }
}

extension Desk {
    func setFollowing(_ enabled: Bool) {
        guard doc != nil, enabled ? !active.follow : active.followState.visible else { return }
        if enabled {
            jump?.dismiss(restore: false)
            if !reader.isAtEnd { record() }
        }
        objectWillChange.send()
        active.follow = enabled
        if enabled { reader.bottom() }
    }

    func pauseFollowing() {
        guard active.follow, let doc else { return }
        objectWillChange.send()
        active.followState = .paused(doc.source.digest)
    }

    var changedWhilePaused: Bool {
        if case .paused(let previous) = active.followState, let doc {
            return previous != doc.source.digest
        }
        return false
    }
}

/// Layout reserves this space below the reader. Never cover the last
/// paragraph or increase the height on each incoming save.
struct FollowBar: View {
    @ObservedObject var desk: Desk
    private var status: String {
        if !desk.error.isEmpty { return L("等待文件恢复", "Waiting for file") }
        if desk.showsUpdate { return L("等待刷新", "Waiting to refresh") }
        if desk.active.follow { return L("正在跟随新增内容", "Following new content") }
        if desk.changedWhilePaused { return L("暂停后有更新", "Updated while paused") }
        return L("已暂停跟随", "Following paused")
    }
    var body: some View {
        let following = desk.active.follow
        let tint = desk.library.tint
        HStack(spacing: 8) {
            Image(systemName: following ? "arrow.down.to.line" : "pause.circle")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(following || desk.changedWhilePaused ? tint : .secondary)
                .accessibilityHidden(true)
            Text(status)
                .font(.system(size: 12, weight: .medium)).lineLimit(1)
                .foregroundStyle(.primary)
            Spacer(minLength: 0)
            Button {
                if following { desk.pauseFollowing() } else { desk.setFollowing(true) }
            } label: {
                HStack(spacing: 4) {
                    if !following { Image(systemName: "arrow.down.to.line") }
                    Text(following ? L("暂停", "Pause") : L("回到文末并跟随", "Resume at end"))
                }.font(.system(size: 12, weight: .medium))
                    .foregroundStyle(tint).padding(.horizontal, 9).frame(height: 24)
                    .background(tint.opacity(0.11), in: RoundedRectangle(cornerRadius: 6))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain).fixedSize()
            .help(
                following
                    ? L("保留当前阅读位置", "Keep your reading position")
                    : L("跳到文末，继续跟随文件更新", "Jump to the end and follow new content"))
            Divider().frame(height: 12)
            Tool("xmark", L("关闭跟随", "Stop following")) { desk.setFollowing(false) }
        }.padding(.leading, 16).padding(.trailing, 8).frame(height: 36)
            .background(Color(nsColor: .windowBackgroundColor))
    }
}
