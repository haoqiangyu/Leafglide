import ImageIO
import XCTest

@testable import ReaderCore

extension ParserServiceTests {
    func testRasterWorkerAlphaOrientationAndRecovery() throws {
        let worker = Bundle(for: ParserServiceTests.self).bundleURL.deletingLastPathComponent()
            .appendingPathComponent("LeafglideParser")
        let pixels = Data([255, 0, 0, 255, 0, 128, 0, 128, 0, 0, 255, 255, 0, 0, 0, 0])
        let image = try XCTUnwrap(CGImage(
            width: 2, height: 2, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 8,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: CGDataProvider(data: pixels as CFData)!, decode: nil, shouldInterpolate: false,
            intent: .defaultIntent))
        let png = NSMutableData()
        let dest = try XCTUnwrap(CGImageDestinationCreateWithData(png, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(dest, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        let bytes = png as Data
        XCTAssertThrowsError(try RasterService.decode(bytes, size: 9999, executable: worker, cancelled: { false }))
        XCTAssertThrowsError(try RasterService.decode(pixels, size: 16, executable: worker, cancelled: { false }))
        XCTAssertThrowsError(try RasterService.decode(bytes, size: 16, executable: worker, cancelled: { true })) {
            XCTAssertTrue($0 is CancellationError)
        }
        var peak = 0.0
        let decoded = try RasterService.decode(bytes, size: 16, executable: worker, cancelled: { false }) {
            peak = $0
        }
        XCTAssertGreaterThan(peak, 0)
        XCTAssertEqual(decoded.width, 2)
        XCTAssertEqual(decoded.height, 2)
        XCTAssertEqual(try XCTUnwrap(decoded.dataProvider?.data) as Data, pixels)
    }
}

extension ParserServiceTests {
    func testAlignedWorkerPixelsAndPadding() throws {
        let worker = Bundle(for: ParserServiceTests.self).bundleURL.deletingLastPathComponent()
            .appendingPathComponent("LeafglideParser")
        let height = 517
        for width in 512...515 {
            // Alternating transparent, semi-transparent and opaque samples in
            // the last column expose shifts even for a single row of padding.
            var pixels = Data(count: 4 * width * height)
            for y in 0..<height {
                let i = y * width * 4
                pixels[i] = UInt8(y % 256)
                pixels[i + 3] = 255
                let a = UInt8([0, 128, 255][y % 3])
                pixels[i + width * 4 - 3] = a
                pixels[i + width * 4 - 1] = a
            }
            let image = try XCTUnwrap(CGImage(
                width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                provider: CGDataProvider(data: pixels as CFData)!, decode: nil, shouldInterpolate: false,
                intent: .defaultIntent))
            let png = NSMutableData()
            let dest = try XCTUnwrap(CGImageDestinationCreateWithData(png, "public.png" as CFString, 1, nil))
            CGImageDestinationAddImage(dest, image, nil)
            XCTAssertTrue(CGImageDestinationFinalize(dest))
            let result = try RasterService.decode(png as Data, size: width, executable: worker, cancelled: { false })
            XCTAssertEqual(result.width, width)
            XCTAssertEqual(result.height, height)
            let row = result.bytesPerRow
            XCTAssertEqual(row % 16, 0)
            let actual = try XCTUnwrap(result.dataProvider?.data) as Data
            XCTAssertEqual(actual.count, row * height)
            var expected = Data(count: row * height)
            for y in 0..<height {
                let i = y * width * 4
                expected.replaceSubrange(y * row..<(y * row + width * 4), with: pixels[i..<(i + width * 4)])
            }
            XCTAssertEqual(actual, expected, "Width \(width)")
        }
    }

    func testWorkerRowBudgetIncludesPadding() {
        for width in 1...4096 {
            let row = RasterService.stride(width: width, height: 4096)
            XCTAssertTrue((width * 4...width * 4 + 12).contains(row))
            XCTAssertLessThanOrEqual(row * 4096, 64 << 20)
        }
    }
}
