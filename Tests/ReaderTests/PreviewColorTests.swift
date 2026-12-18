import AppKit
import XCTest
@testable import ReaderRendering

final class PreviewColorTests: XCTestCase {
    @MainActor func testPreviewUsesDecodedPixelFormatWithoutReencoding() throws {
        for (name, depth, expected) in [
            (CGColorSpace.sRGB, 8, true), (CGColorSpace.displayP3, 8, false),
            (CGColorSpace.sRGB, 16, false), (CGColorSpace.linearSRGB, 8, false)
        ] {
            let ctx = try XCTUnwrap(CGContext(
                data: nil, width: 600, height: 150, bitsPerComponent: depth, bytesPerRow: 0,
                space: try XCTUnwrap(CGColorSpace(name: name)),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            let pixels = try XCTUnwrap(ctx.makeImage())
            let item = Bitmap(pixels, width: 300)
            let preview = ImagePreview(item)
            XCTAssertEqual(preview.usesStandardRGB, expected, "\(name) / \(depth)")
            XCTAssertTrue(preview.image === item.image)
            XCTAssertEqual(preview.image.size, NSSize(width: 300, height: 75))
            XCTAssertEqual(item.decodedBytes, pixels.bytesPerRow * pixels.height)
        }
    }

    @MainActor func testUnknownAndVectorPreviewsUseDisplayProfile() {
        let image = NSImage(size: NSSize(width: 80, height: 40), flipped: false) { _ in true }
        XCTAssertFalse(ImagePreview(image).usesStandardRGB)
        XCTAssertFalse(ImagePreview(Bitmap(image)).usesStandardRGB)
    }
}
