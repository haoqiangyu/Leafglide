import AppKit
import ReaderCore

/// Keep the recommended action and the actual file proxy in sync.
struct PreviewNotice {
    enum Action { case reader, retry }
    let title: String
    let detail: String
    let action: Action

    init(_ error: Error, chinese zh: Bool) {
        switch error {
        case Failure.complexity:
            action = .reader
            title = zh ? "文档结构超出预览范围" : "Too complex for Quick Look"
            detail =
                zh
                ? "快速查看无法完整排版这篇文档。请尝试用 Leafglide 打开。"
                : "Quick Look can’t lay out the full document. Try opening it in Leafglide."
        case Failure.missing:
            action = .retry
            title = zh ? "找不到文件" : "File not found"
            detail =
                zh
                ? "将文件放回原处后重试。若已改名或移动，请在访达中重新选择，用 Leafglide 打开。"
                : "Restore the file and retry. If it moved or was renamed, find it in Finder and open it with Leafglide."
        case Failure.permission:
            action = .retry
            title = zh ? "没有读取权限" : "Read access needed"
            detail =
                zh
                ? "请检查文件的共享与权限，或在 Leafglide 中直接选择此文件。"
                : "Check Sharing & Permissions in Finder or select this file directly in Leafglide."
        case Failure.encoding:
            action = .retry
            title = zh ? "无法识别文字编码" : "Unsupported text encoding"
            detail =
                zh
                ? "文件转为 UTF-8 后可重试。若另存了副本，请用 Leafglide 打开副本。"
                : "Retry after converting this file to UTF-8. If you saved a copy, open that copy in Leafglide."
        case Failure.unstable:
            action = .retry
            title = zh ? "文件正在更新" : "File is changing"
            detail =
                zh
                ? "请等写入完成后重试。也可以在 Leafglide 中跟随更新。"
                : "Try again when saving finishes, or follow updates in Leafglide."
        default:
            action = .retry
            title = zh ? "暂时无法预览" : "Preview unavailable"
            detail =
                zh
                ? "请确认文件在本机可用，然后重试或用 Leafglide 打开。"
                : "Check that the file is available on this Mac, then retry or open it in Leafglide."
        }
    }

    var display: NSAttributedString {
        let heading = NSMutableParagraphStyle()
        heading.alignment = .center
        heading.paragraphSpacing = 10
        let body = NSMutableParagraphStyle()
        body.alignment = .center
        body.lineSpacing = 4
        let output = NSMutableAttributedString(
            string: title + "\n",
            attributes: [
                .font: NSFont.systemFont(ofSize: 20, weight: .semibold),
                .foregroundColor: NSColor.labelColor, .paragraphStyle: heading,
            ])
        output.append(
            NSAttributedString(
                string: detail,
                attributes: [
                    .font: NSFont.systemFont(ofSize: 14),
                    .foregroundColor: PreviewInk.detail, .paragraphStyle: body,
                ]))
        return output
    }
}

/// Derive translucent colors when AppKit draws the host window. Applying
/// alpha on the formatting worker would freeze its current appearance.
enum PreviewInk {
    private static func adaptive(light: NSColor, dark: NSColor) -> NSColor {
        NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
        }
    }
    static let accent = green(alpha: 1)
    static let table = green(alpha: 0.12)
    static let code = adaptive(light: .black.withAlphaComponent(0.065), dark: .white.withAlphaComponent(0.09))
    static let detail = adaptive(light: .black.withAlphaComponent(0.76), dark: .white.withAlphaComponent(0.81))
    private static func green(alpha: CGFloat) -> NSColor {
        adaptive(
            light: NSColor(srgbRed: 0.02, green: 0.42, blue: 0.33, alpha: alpha),
            dark: NSColor(srgbRed: 0.39, green: 0.86, blue: 0.70, alpha: alpha))
    }
}

/// The extension can start with an over-limit document. Keep this small
/// decoration independent of the host's symbol and image caches.
final class PreviewNoticeIcon: NSView {
    let warning: Bool
    init(warning: Bool) {
        self.warning = warning
        super.init(frame: .zero)
        setAccessibilityElement(false)
    }
    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let tint: NSColor = warning ? .systemOrange : PreviewInk.accent
        tint.setStroke()
        let page = NSBezierPath()
        page.move(to: NSPoint(x: 18, y: 36))
        page.line(to: NSPoint(x: 10, y: 36))
        page.curve(
            to: NSPoint(x: 6, y: 32), controlPoint1: NSPoint(x: 7, y: 36), controlPoint2: NSPoint(x: 6, y: 35))
        page.line(to: NSPoint(x: 6, y: 8))
        page.curve(
            to: NSPoint(x: 10, y: 4), controlPoint1: NSPoint(x: 6, y: 5), controlPoint2: NSPoint(x: 7, y: 4))
        page.line(to: NSPoint(x: 23, y: 4))
        page.line(to: NSPoint(x: 31, y: 12))
        page.line(to: NSPoint(x: 31, y: 17))
        page.move(to: NSPoint(x: 23, y: 5))
        page.line(to: NSPoint(x: 23, y: 12))
        page.line(to: NSPoint(x: 30, y: 12))
        page.move(to: NSPoint(x: 12, y: 17))
        page.line(to: NSPoint(x: 23, y: 17))
        page.move(to: NSPoint(x: 12, y: 23))
        page.line(to: NSPoint(x: 17, y: 23))
        if warning {
            page.appendOval(in: NSRect(x: 21, y: 21, width: 16, height: 16))
            page.move(to: NSPoint(x: 29, y: 25))
            page.line(to: NSPoint(x: 29, y: 30))
            tint.setFill()
            NSBezierPath(ovalIn: NSRect(x: 27.8, y: 31.8, width: 2.4, height: 2.4)).fill()
        } else {
            page.appendOval(in: NSRect(x: 21, y: 21, width: 13, height: 13))
            page.move(to: NSPoint(x: 32, y: 32))
            page.line(to: NSPoint(x: 37, y: 37))
        }
        page.lineJoinStyle = .round
        page.lineCapStyle = .round
        page.lineWidth = 2.3
        page.stroke()
    }
}
