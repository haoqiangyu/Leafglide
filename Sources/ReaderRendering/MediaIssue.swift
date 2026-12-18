import AppKit
import ReaderCore

enum DiagramIssue: Equatable {
    case limit, restricted, unsupported, busy, paused, timeout, service, render

    var canRetry: Bool {
        switch self {
        case .limit, .restricted, .unsupported: return false
        case .busy, .paused, .timeout, .service, .render: return true
        }
    }

    func title(_ style: ReadingStyle) -> String {
        let text = style.label
        switch self {
        case .limit: return text("图表超出预览上限", "Diagram exceeds preview limits")
        case .restricted: return text("图表含受限内容", "Restricted diagram content")
        case .unsupported: return text("当前版本不支持此图表", "Unsupported diagram type")
        case .busy: return text("绘图队列已满", "Diagram queue is full")
        case .paused: return text("多次失败，已暂停自动绘图", "Automatic rendering paused after repeated failures")
        case .timeout: return text("图表渲染超时", "Diagram timed out")
        case .service: return text("绘图服务暂不可用", "Diagram service unavailable")
        case .render: return text("无法绘图，请检查 Mermaid 源码", "Couldn’t draw diagram. Check the Mermaid source.")
        }
    }
}

enum MediaIssue: Error, Equatable {
    case diagram(DiagramIssue)
    case invalid, remoteOff, remoteFailed, busy, local(RasterService.LocalIssue), decode

    func title(_ style: ReadingStyle) -> String {
        let text = style.label
        switch self {
        case .diagram(let reason): return reason.title(style)
        case .invalid: return text("不支持此图片地址", "Unsupported image address")
        case .remoteOff: return text("外链图片未加载", "Remote image blocked")
        case .remoteFailed: return text("无法加载外链图片", "Remote image unavailable")
        case .busy: return text("正在加载其他图片", "Other images are loading")
        case .local(.missing): return text("找不到图片", "Image not found")
        case .local(.permission): return text("没有读取权限", "Read access required")
        case .local(.empty): return text("图片文件为空", "Empty image file")
        case .local(.oversize): return text("图片需小于 64 MiB", "Image must be under 64 MiB")
        case .local(.changed): return text("图片已更改", "Image changed")
        case .local(.unreadable): return text("无法读取文件", "Cannot read file")
        case .local(.unsupported): return text("暂不支持此格式", "Unsupported format")
        case .decode: return text("无法解码图片", "Cannot decode image")
        }
    }
}

/// TextKit draws inline icons. The same control handles the zoom action
/// for both inline icons and standalone images.
final class PictureControl: ReadingButton {
    let image: NSImage
    var isInline = false
    override var showsHighlight: Bool { false }
    init(_ image: NSImage, zoom: @escaping () -> Void) {
        self.image = image
        super.init(zoom)
    }
    required init?(coder: NSCoder) { fatalError() }
    override var cursor: NSCursor {
        if #available(macOS 15, *) { return .zoomIn }
        return .pointingHand
    }
    override func draw(_ dirtyRect: NSRect) {
        if !isInline {
            image.draw(in: bounds, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
    }
}

final class ImageNotice: Flipped {
    private let line: ReadingLabel
    func retrying(_ style: ReadingStyle) {
        line.update(style.label("正在重试…", "Retrying…"))
    }
    private let fill: NSColor
    init(issue: MediaIssue, name: String?, style: ReadingStyle, width: CGFloat, actions: [ReadingAction]) {
        line = ReadingLabel(issue.title(style), font: .systemFont(ofSize: 13, weight: .medium),
                                color: style.ink, truncation: .byTruncatingTail)
        fill = style.tint
        super.init(frame: .zero)
        let available = max(1, width - 24)
        let controls = actions.reduce(CGFloat.zero) { $0 + $1.frame.width + 14 }
        let separate = available - controls < line.frame.width + 50
        let column = separate ? available : available - controls
        line.frame = NSRect(x: 12, y: name == nil ? 12 : 8, width: column, height: 18)
        addSubview(line)
        var height: CGFloat = name == nil ? 42 : 54
        if let name {
            let file = ReadingLabel(name, font: .systemFont(ofSize: 12),
                                        color: style.ink.withAlphaComponent(0.74), truncation: .byTruncatingMiddle)
            file.frame = NSRect(x: 12, y: 28, width: column, height: 17)
            file.toolTip = name
            addSubview(file)
        }
        var x: CGFloat = separate ? 12 : width - controls + 2
        var y: CGFloat = separate ? height - 5 : (height - 24) / 2
        for action in actions {
            let w = min(available, action.frame.width)
            if x + w > width - 11 {
                x = 12
                y += 26
            }
            action.frame = NSRect(x: x, y: y, width: w, height: 24)
            action.color = style.green
            addSubview(action)
            x += w + 14
        }
        if separate { height = y + 32 }
        setFrameSize(NSSize(width: width, height: height))
    }
    required init?(coder: NSCoder) { fatalError() }
    override func draw(_ dirtyRect: NSRect) {
        fill.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 8, yRadius: 8).fill()
    }
}
