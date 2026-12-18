import Foundation
import ImageIO

/// Decode large images in a single-use helper. Only the bounded RGBA thumbnail
/// crosses back. The helper never receives a file name, bookmark, or URL.
public enum RasterService {
    // The previous opcode used tightly packed rows. Reject mixed binaries
    // instead of interpreting row padding as the next row's pixels.
    static let command = UInt64.max - 2
    static let byteLimit = 64 << 20
    private static let color = CGColorSpace(name: CGColorSpace.sRGB)!
    private static let format = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
        .union(.byteOrder32Big)

    /// Validate read access before using a shared local cache entry. File
    /// identity alone must never grant access. Only called on a background lane.
    public static func localVersion(_ url: URL) -> (stamp: Stamp, key: String)? {
        try? inspect(url).get()
    }

    public enum LocalIssue: Error, Equatable {
        case missing, permission, unsupported, empty, oversize, unreadable, changed

        static func from(_ code: Int32) -> Self {
            switch code {
            case ENOENT, ENOTDIR: return .missing
            case EACCES, EPERM: return .permission
            default: return .unreadable
            }
        }
    }

    public static func inspect(_ url: URL) -> Result<(stamp: Stamp, key: String), LocalIssue> {
        guard url.isFileURL, ["png", "jpeg", "jpg", "webp", "gif"].contains(url.pathExtension.lowercased())
        else { return .failure(.unsupported) }
        var info = stat()
        let status = url.path.withCString { stat($0, &info) == 0 ? 0 : errno }
        guard status == 0 else { return .failure(.from(status)) }
        let s = Stamp(info)
        guard s.regular else { return .failure(.unreadable) }
        guard s.size > 0 else { return .failure(.empty) }
        guard s.size < byteLimit else { return .failure(.oversize) }
        let (fd, error) = url.path.withCString {
            let result = open($0, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
            return (result, errno)
        }
        guard fd >= 0 else { return .failure(.from(error)) }
        defer { close(fd) }
        guard fstat(fd, &info) == 0, Stamp(info) == s, Stamp(url) == s else { return .failure(.changed) }
        return .success((s, "\(s.device):\(s.id):\(s.size):\(s.sec):\(s.nano):\(s.changeSec):\(s.changeNano)"))
    }

    public static func dimensions(_ source: CGImageSource) -> (Double, Double)? {
        guard let type = CGImageSourceGetType(source) as String?,
            ["public.png", "public.jpeg", "org.webmproject.webp", "com.compuserve.gif"].contains(type),
            let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let w = props[kCGImagePropertyPixelWidth] as? Double,
            let h = props[kCGImagePropertyPixelHeight] as? Double,
            w > 0, h > 0, w * h <= 120_000_000
        else { return nil }
        return (w, h)
    }
    public static func thumbnail(_ source: CGImageSource, size: Int) -> CGImage? {
        guard (1...2400).contains(size), let (w, h) = dimensions(source) else { return nil }
        let scale = min(1, Double(size * 2) / w, 4096 / max(w, h))
        let params: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: max(1, Int(max(w, h) * scale)),
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, params as CFDictionary)
    }
    // Large images go through the worker. A 16-byte row stride lets the
    // compositor reference their pixels without a second full-size buffer.
    // Preserve tightly packed small pixel buffers (also used by callers
    // that explicitly ask the worker to decode icons).
    static func stride(width: Int, height: Int) -> Int {
        let bytes = width * 4
        return width * height >= 262_144 ? (bytes + 15) & ~15 : bytes
    }

    static func runWorker() throws {
        let count = try ParserService.number(STDIN_FILENO)
        let size = try ParserService.number(STDIN_FILENO)
        guard count > 0, count < byteLimit, (1...2400).contains(size) else { throw Failure.complexity }
        var bytes = Data(count: Int(count))
        try bytes.withUnsafeMutableBytes { try ParserService.read(STDIN_FILENO, $0) }
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(bytes as CFData, options),
            let image = thumbnail(source, size: Int(size)),
            (1...4096).contains(image.width), (1...4096).contains(image.height)
        else { throw Failure.unreadable }
        let w = image.width
        let h = image.height
        let row = stride(width: w, height: h)
        guard
            let context = CGContext(
                data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: row, space: color,
                bitmapInfo: format.rawValue), let pixels = context.data
        else { throw Failure.complexity }
        context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        // Do not send unused storage from the drawing context to the reader.
        if row > w * 4 {
            for y in 0..<h { memset(pixels.advanced(by: y * row + w * 4), 0, row - w * 4) }
        }
        try ParserService.sendNumber(STDOUT_FILENO, UInt64(w))
        try ParserService.sendNumber(STDOUT_FILENO, UInt64(h))
        try withExtendedLifetime(context) {
            try ParserService.write(STDOUT_FILENO, UnsafeRawBufferPointer(start: pixels, count: row * h))
        }
    }

    public static func decode(
        _ bytes: Data, size: Int, executable: URL, cancelled: @escaping () -> Bool,
        measured: ((Double) -> Void)? = nil
    ) throws -> CGImage {
        guard !bytes.isEmpty, bytes.count < byteLimit, (1...2400).contains(size) else { throw Failure.complexity }
        return try ParserService.exchange(executable: executable, cancelled: cancelled, measured: measured) {
            input, output, handle in
            try ParserService.sendNumber(input, command)
            try ParserService.sendNumber(input, UInt64(bytes.count))
            try ParserService.sendNumber(input, UInt64(size))
            try bytes.withUnsafeBytes { try ParserService.write(input, $0) }
            try handle.close()
            let width = try ParserService.number(output)
            let height = try ParserService.number(output)
            guard (1...4096).contains(width), (1...4096).contains(height) else { throw Failure.complexity }
            let w = Int(width)
            let h = Int(height)
            // Malloc can retain dozens of MiB of empty large regions after a
            // gallery closes. Give each provider ownership of its own pages.
            let row = stride(width: w, height: h)
            let count = row * h
            guard let pixels = mmap(nil, count, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0),
                pixels != MAP_FAILED
            else { throw Failure.complexity }
            var transferred = false
            defer { if !transferred { munmap(pixels, count) } }
            try ParserService.read(output, UnsafeMutableRawBufferPointer(start: pixels, count: count))
            guard
                let provider = CGDataProvider(
                    dataInfo: nil, data: pixels, size: count,
                    releaseData: {
                        _, data, size in munmap(UnsafeMutableRawPointer(mutating: data), size)
                    })
            else { throw Failure.unreadable }
            transferred = true
            guard
                let image = CGImage(
                    width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: row,
                    space: color, bitmapInfo: format, provider: provider, decode: nil,
                    shouldInterpolate: true, intent: .defaultIntent)
            else { throw Failure.unreadable }
            return image
        }
    }
}
