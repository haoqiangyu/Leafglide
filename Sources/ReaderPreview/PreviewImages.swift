import AppKit
import ImageIO
import ReaderCore

/// Scoped to one request. Limit failed file probes as well as successful
/// decodes, and never carry access decisions from one preview to another.
struct PreviewImages {
    enum Item {
        case thumbnail(CGImage)
        case remote, unavailable, limited

        func placeholder(_ language: ReaderLanguage) -> String {
            switch self {
            case .remote: return language.text("外链图片未加载", "Remote image not loaded")
            case .limited: return language.text("图片超出预览预算", "Image exceeds preview limit")
            default: return language.text("图片不可用", "Image unavailable")
            }
        }
    }

    let document: URL
    private var cached = [String: Item]()
    private var shown = 0
    private(set) var probes = 0
    private var pixelsLeft = 32_000_000

    init(document: URL) { self.document = document }

    mutating func item(_ path: String) -> Item {
        if shown == 5 { return .limited }
        let result: Item
        if let old = cached[path] {
            result = old
        } else {
            result = load(path)
            if cached.count < 32 { cached[path] = result }
        }
        if case .thumbnail = result { shown += 1 }
        return result
    }

    private mutating func load(_ path: String) -> Item {
        guard let url = Paths.resolve(path, relativeTo: document) else { return .unavailable }
        guard url.isFileURL else { return .remote }
        guard probes < 16, pixelsLeft > 0 else { return .limited }
        probes += 1
        guard let version = RasterService.localVersion(url) else { return .unavailable }
        guard let bytes = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, bytes < 8 << 20 else {
            return .limited
        }
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, options),
            let (width, height) = RasterService.dimensions(source)
        else { return .unavailable }
        guard width * height <= Double(min(pixelsLeft, 16_000_000)) else { return .limited }
        pixelsLeft -= Int(width * height)
        let params: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: 900,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, params as CFDictionary),
            Stamp(url) == version.stamp
        else { return .unavailable }
        return .thumbnail(Self.displayImage(image))
    }

    // ImageIO thumbnails can keep purgeable decode buffers alive across
    // requests. Render once on the preview worker, at the same pixel size
    // and in the original RGB space. Preserve other formats unchanged.
    static func displayImage(_ image: CGImage) -> CGImage {
        guard image.bitsPerComponent == 8, let space = image.colorSpace, space.model == .rgb,
            image.width <= 900, image.height <= 900,
            let context = CGContext(
                data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return image }
        context.setBlendMode(.copy)
        context.interpolationQuality = .none
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return context.makeImage() ?? image
    }
}

/// Reuse the decoded thumbnail as Finder changes its column width.
/// Measuring against the proposed fragment also respects list indentation.
final class PreviewThumbnail: NSTextAttachment {
    override func attachmentBounds(
        for attributes: [NSAttributedString.Key: Any], location: any NSTextLocation,
        textContainer: NSTextContainer?, proposedLineFragment line: CGRect, position: CGPoint
    ) -> CGRect {
        let limit = line.width - 2 * (textContainer?.lineFragmentPadding ?? 0)
        guard limit > 0, bounds.width > limit else { return bounds }
        return CGRect(x: 0, y: 0, width: limit, height: bounds.height * limit / bounds.width)
    }
}
