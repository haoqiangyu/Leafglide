import Foundation

/// Named HTML anchors have no outline rows to share their strings with.
/// Keep the UTF-8 once, in insertion order, and grow only a table of offsets.
/// Only locally generated record headers are read from these buffers.
/// Snapshot packets continue to carry checked string/position pairs.
struct NamedAnchors {
    private var offsets = [UInt32]()
    private var pages = [[UInt8]]()
    private var tail = [UInt8]()
    private(set) var count = 0
    private var hasIDs = false
    private var hasNames = false
    // Ten bits hold the key length (up to 515). The remaining 22 bits
    // include all slot bits at the 650,000-target document limit.
    private static let header = 8
    private static let hashMask: UInt32 = 0x003f_ffff
    private static let pageSize = 64 << 10
    // Leave room for the Array buffer header in the same allocation class.
    private static let usable = pageSize - 64

    var byteCost: Int {
        guard count > 0 else { return 0 }
        return 96 + offsets.capacity * 4 + tail.capacity + pages.capacity * MemoryLayout<[UInt8]>.stride
            + pages.reduce(0) { $0 + $1.capacity + 48 }
    }

    static func isName(_ key: String) -> Bool? {
        let bytes = key.utf8
        guard bytes.first == 58, bytes.count >= 3, bytes.count <= HeadingSlug.limit + 3 else { return nil }
        let marker = bytes.index(after: bytes.startIndex)
        guard bytes[bytes.index(after: marker)] == 58 else { return nil }
        switch bytes[marker] {
        case 105, 73: return false  // :i: or :I: for id
        case 110, 78: return true   // :n: or :N: for name
        default: return nil
        }
    }

    private static func hash(_ key: String) -> UInt32 {
        // Use Swift's per-process salt and canonical Unicode equivalence.
        UInt32(truncatingIfNeeded: key.hashValue) & hashMask
    }

    private static func name(_ raw: UnsafeRawBufferPointer, _ offset: Int) -> String {
        let n = Int(raw.loadUnaligned(fromByteOffset: offset, as: UInt32.self) >> 22)
        let start = offset + header
        return String(decoding: raw[start..<(start + n)], as: UTF8.self)
    }

    @inline(__always)
    private func read<T>(_ p: UInt32, _ body: (UnsafeRawBufferPointer, Int) -> T) -> T {
        let page = Int(p) / Self.pageSize
        let offset = Int(p) % Self.pageSize
        let bytes = page == pages.count ? tail : pages[page]
        return bytes.withUnsafeBytes { body($0, offset) }
    }

    private func slot(_ key: String, _ hash: UInt32) -> Int {
        let mask = offsets.count - 1
        var i = Int(hash) & mask
        while offsets[i] != .max {
            if read(offsets[i], { raw, p in
                let word = raw.loadUnaligned(fromByteOffset: p, as: UInt32.self)
                guard word & Self.hashMask == hash else { return false }
                let n = Int(word >> 22)
                if n == key.utf8.count {
                    var value = key
                    if value.withUTF8({ bytes in
                        memcmp(raw.baseAddress!.advanced(by: p + Self.header), bytes.baseAddress!, n) == 0
                    }) { return true }
                }
                return Self.name(raw, p) == key
            }) { break }
            i = (i + 1) & mask
        }
        return i
    }

    func position(_ value: String, digest: String?) -> Int? {
        if hasIDs, let p = self[EmbeddedHTML.target(value, named: false, digest: digest)] { return p }
        if hasNames { return self[EmbeddedHTML.target(value, named: true, digest: digest)] }
        return nil
    }

    subscript(key: String) -> Int? {
        guard count > 0 else { return nil }
        let p = offsets[slot(key, Self.hash(key))]
        guard p != .max else { return nil }
        return read(p) { Int($0.loadUnaligned(fromByteOffset: $1 + 4, as: UInt32.self)) }
    }

    private mutating func grow() {
        let size = max(16, offsets.count * 2)
        var fresh = [UInt32](repeating: .max, count: size)
        // The records are contiguous within each page. Read them once
        // in order rather than chasing pointers through the old table.
        scan { _, _, offset, word in
            var i = Int(word & Self.hashMask) & (size - 1)
            while fresh[i] != .max { i = (i + 1) & (size - 1) }
            fresh[i] = offset
        }
        offsets = fresh
    }

    /// First declaration wins. Never grow on a duplicate at the load threshold.
    mutating func register(_ key: String, named: Bool, at position: Int) {
        precondition((3...HeadingSlug.limit + 3).contains(key.utf8.count))
        if named { hasNames = true } else { hasIDs = true }
        let hash = Self.hash(key)
        if offsets.isEmpty { grow() }
        var i = slot(key, hash)
        if offsets[i] != .max { return }
        if count * 4 >= offsets.count * 3 {
            grow()
            i = slot(key, hash)
        }
        // At most 650k bounded keys. A record fits entirely on a single page.
        if tail.count + Self.header + key.utf8.count > Self.usable {
            pages.append(tail)
            tail = []
            tail.reserveCapacity(Self.usable)
        }
        offsets[i] = UInt32(pages.count * Self.pageSize + tail.count)
        withUnsafeBytes(of: hash | (UInt32(key.utf8.count) << 22)) { tail.append(contentsOf: $0) }
        withUnsafeBytes(of: UInt32(position)) { tail.append(contentsOf: $0) }
        tail.append(contentsOf: key.utf8)
        count += 1
    }

    private func scan(_ visit: (UnsafeRawBufferPointer, Int, UInt32, UInt32) throws -> Void) rethrows {
        for page in 0...pages.count {
            let bytes = page == pages.count ? tail : pages[page]
            try bytes.withUnsafeBytes { raw in
                var p = 0
                while p < raw.count {
                    let word = raw.loadUnaligned(fromByteOffset: p, as: UInt32.self)
                    try visit(raw, p, UInt32(page * Self.pageSize + p), word)
                    p += Self.header + Int(word >> 22)
                }
            }
        }
    }

    func forEachUTF8(_ visit: (UnsafeRawBufferPointer, Int) throws -> Void) rethrows {
        try scan { raw, p, _, word in
            let position = raw.loadUnaligned(fromByteOffset: p + 4, as: UInt32.self)
            let start = p + Self.header
            let bytes = UnsafeRawBufferPointer(rebasing: raw[start..<(start + Int(word >> 22))])
            try visit(bytes, Int(position))
        }
    }

    func forEach(_ visit: (String, Int) throws -> Void) rethrows {
        try forEachUTF8 { bytes, position in
            try visit(String(decoding: bytes, as: UTF8.self), position)
        }
    }
}
