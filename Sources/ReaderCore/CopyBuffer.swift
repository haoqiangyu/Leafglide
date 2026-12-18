import Foundation

extension Snapshot {
    /// Stream the visible text into the pasteboard representation. Large selections
    /// must not require both a full intermediate Swift String and its UTF-8 Data.
    public func copyUTF8(_ selection: NSRange, cancelled: () -> Bool = { false }) -> Data? {
        guard !cancelled() else { return nil }
        let range = NSIntersectionRange(selection, NSRange(location: 0, length: body.length))
        guard range.length > 0 else { return Data() }
        let end = NSMaxRange(range)
        let input = body as CFString
        let first = objects.floorIndex(range.location) { $0.0.location }
        var output = Data(capacity: min(source.size, range.length * 3))
        var cursor = range.location
        return withUnsafeTemporaryAllocation(of: UInt8.self, capacity: 65536) { buffer in
            var page: CopyPage?
            var filled = 0
            func flush() {
                if filled > 0 { output.append(buffer.baseAddress!, count: filled) }
                filled = 0
            }
            func write(to stop: Int) -> Bool {
                // Formula-heavy paragraphs often alternate a single space
                // and a short TeX replacement many thousands of times.
                if cursor + 1 == stop, filled < buffer.count {
                    let unit = CFStringGetCharacterAtIndex(input, cursor)
                    if unit < 128 {
                        buffer[filled] = UInt8(unit)
                        filled += 1
                        cursor += 1
                    }
                }
                if cursor < stop, stop - cursor <= 64, objects.count - first >= 64 {
                    // A long series of tiny, mixed-script gaps should not need
                    // one CFString conversion and two Data appends per object.
                    if page == nil { page = CopyPage() }
                    if buffer.count - filled < 3 * (stop - cursor) { flush() }
                    if let count = page?.read(input, cursor..<stop, end, into: buffer.baseAddress! + filled) {
                        filled += count
                        cursor = stop
                    }
                }
                return encode(input, from: &cursor, to: stop)
            }
            func encode(_ text: CFString, from start: inout Int, to stop: Int) -> Bool {
                while start < stop {
                    guard !cancelled() else { return false }
                    if buffer.count - filled < 4 { flush() }
                    var used = 0
                    let count = CFStringGetBytes(
                        text, CFRange(location: start, length: stop - start),
                        CFStringBuiltInEncodings.UTF8.rawValue, 0, false,
                        buffer.baseAddress! + filled, buffer.count - filled, &used)
                    if count == 0 {
                        // A programmatic range may end between surrogates.
                        // Match NSString.substring without rebuilding the selection.
                        buffer[filled] = 0xEF
                        buffer[filled + 1] = 0xBF
                        buffer[filled + 2] = 0xBD
                        filled += 3
                        start += 1
                    } else {
                        filled += used
                        start += count
                    }
                }
                return true
            }
            for (index, item) in objects.dropFirst(first).enumerated() {
                let (object, replacement) = item
                if object.location >= end { break }
                if NSMaxRange(object) <= range.location { continue }
                if index % 128 == 0 && cancelled() { return nil }
                guard write(to: object.location) else { return nil }
                let complete = replacement.utf8.withContiguousStorageIfAvailable { bytes -> Bool in
                    guard let start = bytes.baseAddress, !bytes.isEmpty else { return true }
                    if bytes.count <= buffer.count - filled {
                        (buffer.baseAddress! + filled).update(from: start, count: bytes.count)
                        filled += bytes.count
                        return true
                    }
                    flush()
                    if bytes.count > CopyBuffer.chunk {
                        // An object may expand to a many-megabyte diagram.
                        // Reserve before appending chunks and the trailing text.
                        let tail = min(source.size, max(0, end - NSMaxRange(object)) * 3)
                        output.reserveCapacity(output.count + bytes.count + tail)
                    }
                    var offset = 0
                    while offset < bytes.count {
                        guard !cancelled() else { return false }
                        let n = min(CopyBuffer.chunk, bytes.count - offset)
                        output.append(start + offset, count: n)
                        offset += n
                    }
                    return true
                }
                if let complete {
                    guard complete else { return nil }
                } else {
                    // A substring from a UTF-16 parser can lack contiguous UTF-8.
                    // Encode it straight into the same buffer as the adjacent text.
                    var offset = 0
                    let text = replacement as CFString
                    let length = CFStringGetLength(text)
                    if length > CopyBuffer.chunk / 3 {
                        output.reserveCapacity(output.count + filled + replacement.utf8.count)
                    }
                    guard encode(text, from: &offset, to: length) else { return nil }
                }
                cursor = NSMaxRange(object)
            }
            guard write(to: end) else { return nil }
            flush()
            return cancelled() ? nil : output
        }
    }
}

enum CopyBuffer {
    static let chunk = 256 * 1024

    // Never lend Data a pointer into the snapshot. The pasteboard can
    // outlive the document or the helper's mapped memory.
    static func bytes(
        _ input: UnsafeBufferPointer<UInt8>, in range: Range<Int>,
        leadingReplacement: Bool = false, trailingReplacement: Bool = false,
        cancelled: () -> Bool
    ) -> Data? {
        var output = Data(capacity: range.count + (leadingReplacement ? 3 : 0) + (trailingReplacement ? 3 : 0))
        if leadingReplacement { output.append(contentsOf: "�".utf8) }
        var cursor = range.lowerBound
        while cursor < range.upperBound {
            guard !cancelled() else { return nil }
            let length = min(range.upperBound - cursor, chunk)
            output.append(input.baseAddress! + cursor, count: length)
            cursor += length
        }
        if trailingReplacement { output.append(contentsOf: "�".utf8) }
        return cancelled() ? nil : output
    }
}

extension Source {
    private func slice(_ selection: NSRange, in bytes: UnsafeBufferPointer<UInt8>)
        -> (range: Range<Int>, leading: Bool, trailing: Bool)
    {
        guard selection.length > 0, selection.location >= 0, selection.location < bytes.count else {
            return (0..<0, false, false)
        }
        let end = selection.location + min(bytes.count - selection.location, selection.length)
        let a = boundary(selection.location, in: bytes)
        let b = boundary(end, in: bytes)
        return ((a.byte + (a.split ? 4 : 0))..<b.byte, a.split, b.split)
    }

    public func substring(_ selection: NSRange) -> String {
        var raw = text
        return raw.withUTF8 { bytes in
            let part = slice(selection, in: bytes)
            if !part.leading && !part.trailing {
                if part.range.count == bytes.count { return text }
                return String(decoding: bytes[part.range], as: UTF8.self)
            }
            return (part.leading ? "\u{FFFD}" : "") + String(decoding: bytes[part.range], as: UTF8.self)
                + (part.trailing ? "\u{FFFD}" : "")
        }
    }

    /// Convert only the selection endpoints. The interior is already validated
    /// UTF-8 with the file BOM removed and original line endings intact.
    public func copyUTF8(_ selection: NSRange, cancelled: () -> Bool = { false }) -> Data? {
        guard !cancelled() else { return nil }
        var raw = text
        return raw.withUTF8 { bytes in
            let part = slice(selection, in: bytes)
            return CopyBuffer.bytes(
                bytes, in: part.range, leadingReplacement: part.leading,
                trailingReplacement: part.trailing, cancelled: cancelled)
        }
    }
}

/// Transcode a bounded region once. Map consecutive short runs by counting
/// UTF-16 units at UTF-8 scalar starts, never by searching for placeholder text.
private final class CopyPage {
    private let bytes = UnsafeMutablePointer<UInt8>.allocate(capacity: 16384)
    private var unit = 0
    private var end = 0
    private var offset = 0
    deinit { bytes.deallocate() }

    private func advance(to target: Int) {
        while unit < target {
            let first = bytes[offset]
            offset += first < 128 ? 1 : (first < 224 ? 2 : (first < 240 ? 3 : 4))
            unit += first < 240 ? 1 : 2
        }
    }

    func read(_ text: CFString, _ range: Range<Int>, _ limit: Int, into output: UnsafeMutablePointer<UInt8>) -> Int? {
        if range.upperBound > end || range.lowerBound < unit || range.lowerBound - unit > 64 {
            unit = range.lowerBound
            offset = 0
            var length = 0
            end = unit + CFStringGetBytes(
                text, CFRange(location: unit, length: min(limit - unit, 16384)),
                CFStringBuiltInEncodings.UTF8.rawValue, 0, false, bytes, 16384, &length)
            guard end >= range.upperBound else { return nil }
        }
        advance(to: range.lowerBound)
        guard unit == range.lowerBound else { return nil }
        let first = offset
        advance(to: range.upperBound)
        guard unit == range.upperBound else { return nil }
        output.update(from: bytes + first, count: offset - first)
        return offset - first
    }
}
