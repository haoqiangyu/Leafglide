import AppKit
import ReaderCore

/// One preview owns one subscription. The window opens on the click, never
/// on a later network response. Closing it also drops the completion.
public final class ImagePreview {
    public private(set) var image: NSImage
    public private(set) var originalPixels: NSSize?
    public var reduced: Bool {
        guard let originalPixels, let rep = image.representations.first else { return false }
        return CGFloat(rep.pixelsWide) < originalPixels.width || CGFloat(rep.pixelsHigh) < originalPixels.height
    }
    public func nativeScale(backing: CGFloat) -> CGFloat {
        guard let originalPixels else { return 1 }
        return originalPixels.width / max(1, image.size.width) / max(1, backing)
    }
    private var isRaster = false
    public private(set) var usesStandardRGB = false
    public private(set) var loading = false
    public private(set) var failed = false
    public var onChange: (() -> Void)?
    private var subscription: Resources.Subscription?

    public init(_ image: NSImage) { self.image = image }

    convenience init(_ bitmap: Bitmap) {
        self.init(bitmap.image)
        originalPixels = bitmap.originalPixels
        usesStandardRGB = bitmap.usesStandardRGB
    }

    func load(_ value: String, owner: ReadingView, diagram: Bool) {
        isRaster = !diagram
        loading = true
        subscription = Resources.shared.request(
            value, document: owner.doc, style: owner.style, width: 2100,
            diagram: diagram, scale: owner.window?.backingScaleFactor ?? 1
        ) { [weak self] large in
            guard let self else { return }
            self.loading = false
            self.failed = large == nil
            if let large {
                self.image = large.image
                self.originalPixels = large.originalPixels
                self.usesStandardRGB = large.usesStandardRGB
            }
            self.onChange?()
        }
    }
    deinit {
        subscription?.cancel()
        if isRaster && !loading && !failed { Resources.shared.pictures.releaseLargePreview(image) }
    }
}
