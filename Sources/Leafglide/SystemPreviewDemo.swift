import QuickLookUI
import SwiftUI

/// Use the system-selected provider on the bundled guide. Never send an
/// open document, a recent URL or a security-scoped bookmark to the demo.
struct SystemPreviewDemo: View {
    let back: () -> Void
    let settings: () -> Void
    let guide: URL?
    @State private var retry = 0

    private var sample: URL? {
        guard let guide, guide.isFileURL, FileManager.default.isReadableFile(atPath: guide.path) else { return nil }
        return guide
    }

    var body: some View {
        let sample = sample
        VStack(spacing: 12) {
            HStack {
                Button(action: back) {
                    Label(L("返回", "Back"), systemImage: "chevron.left")
                }
                Spacer()
                Text(L("系统快速查看", "System Quick Look")).font(.headline)
                Spacer()
                Button {
                    retry &+= 1
                } label: {
                    Label(L("重试", "Retry"), systemImage: "arrow.clockwise")
                }.help(L("重新请求系统预览", "Request a new system preview"))
                    .disabled(sample == nil)
            }
            Group {
                if let sample {
                    GuidePreview(url: sample, retry: retry)
                } else {
                    ContentUnavailableView(L("示例不可用", "Sample unavailable"),
                        systemImage: "doc.text.magnifyingglass",
                        description: Text(L("请在访达选中 Markdown 文件后按空格。",
                                            "Select a Markdown file in Finder and press Space.")))
                }
            }
                .frame(maxWidth: .infinity).frame(height: 250)
                .background(Color(nsColor: .textBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.primary.opacity(0.12)))
            Text(MarkdownDefaultsView.previewInstructions)
                .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            HStack {
                Text(L("预览由 macOS 提供", "Preview selected by macOS"))
                    .font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button(L("配置快速查看…", "Quick Look settings…"), action: settings)
            }
        }.padding(18)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if sample != nil { retry &+= 1 }
        }
    }
}

struct GuidePreview: NSViewRepresentable {
    let url: URL
    let retry: Int

    final class Coordinator {
        var generation = 0
    }
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
        guard let host = QLPreviewView(frame: NSRect(x: 0, y: 0, width: 498, height: 250), style: .normal)
        else {
            return NSHostingView(rootView: Text(L("无法加载快速查看，请在访达中按空格预览。",
                                                  "Quick Look unavailable. Press Space in Finder to preview."))
                .multilineTextAlignment(.center).padding())
        }
        host.shouldCloseWithWindow = false
        host.previewItem = url as NSURL
        return host
    }
    func updateNSView(_ view: NSView, context: Context) {
        guard context.coordinator.generation != retry, let host = view as? QLPreviewView else { return }
        context.coordinator.generation = retry
        host.refreshPreviewItem()
    }
    static func dismantleNSView(_ view: NSView, coordinator: Coordinator) {
        (view as? QLPreviewView)?.close()
    }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions(by: CGSize(width: 498, height: 250))
    }
}
