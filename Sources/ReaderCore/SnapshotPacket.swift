import Foundation

// Process-local protocol between two executables signed and shipped together.
// It is not an archive format. No file names, bookmarks or object pointers
// cross the pipe. A single-use receiver can pass its body pages to the reader.
final class SnapshotPacket {
    static let limit = 128 << 20
    private static let version = 0x4C47_0006
    private let storage: UnsafeMutableRawPointer
    private var capacity: Int
    private(set) var count = 0
    // Only in-memory cache packets use relative coordinates. Keep the worker
    // protocol and its validation independent of cache compression.
    private let relative: Bool
    private var logicalBase = 0, byteBase = 0
    private var format: Int { relative ? 0x4C47_4301 : Self.version }
    private var cursor = 0
    private var busy = false
    private var nextPage = Int.max
    private let page = Int(getpagesize())

    // The body and the unread suffix can each share a page with metadata.
    // Only advise complete pages between them, in batches. Keep a contiguous
    // mapping until normal cleanup, including after cancellation or failure.
    @inline(__always)
    private func discardReadPages() {
        guard cursor - nextPage >= 256 << 10 else { return }
        let end = cursor / page * page
        _ = madvise(storage.advanced(by: nextPage), end - nextPage, MADV_FREE_REUSABLE)
        nextPage = end
    }

    init(capacity: Int = limit, relative: Bool = false) throws {
        self.relative = relative
        guard capacity > 0, capacity <= Self.limit,
            let p = mmap(nil, capacity, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0),
            p != MAP_FAILED
        else { throw Failure.complexity }
        self.capacity = capacity
        storage = p
    }
    deinit { if capacity > 0 { munmap(storage, capacity) } }
    func receive(_ fill: (UnsafeMutableRawBufferPointer) throws -> Void) rethrows {
        precondition(capacity > 0 && !busy, "Packet unavailable")
        try fill(UnsafeMutableRawBufferPointer(start: storage, count: capacity))
        count = capacity
    }
    func send(_ consume: (UnsafeRawBufferPointer) throws -> Void) rethrows {
        precondition(capacity > 0 && !busy, "Packet unavailable")
        try consume(UnsafeRawBufferPointer(start: storage, count: count))
    }

    // Integers have fixed widths. Wire layout never uses Swift struct layout.
    @inline(__always) private func put(_ value: Int) throws {
        guard let v = UInt32(exactly: value), count <= capacity - 4 else { throw Failure.complexity }
        storage.storeBytes(of: v, toByteOffset: count, as: UInt32.self)
        count += 4
    }
    private func put(_ string: String, _ cancelled: () -> Bool) throws {
        var s = string
        try s.withUTF8 { try put(UnsafeRawBufferPointer($0), cancelled) }
    }
    private func put(_ bytes: UnsafeRawBufferPointer, _ cancelled: () -> Bool) throws {
        try put(bytes.count)
        guard bytes.count <= capacity - count else { throw Failure.complexity }
        var offset = 0
        while offset < bytes.count {
            let n = min(128 << 10, bytes.count - offset)
            storage.advanced(by: count).copyMemory(from: bytes.baseAddress!.advanced(by: offset), byteCount: n)
            count += n
            offset += n
            if offset < bytes.count && cancelled() { throw CancellationError() }
        }
    }
    // Consecutive table cells, spans and mappings tend to have the same
    // gap from the previous end. Repeated small gaps compress well with LZ4.
    @inline(__always) private func offset(_ start: Int, from end: Int) -> Int {
        let gap = start - end
        return (gap << 1) ^ (gap >> 63)
    }
    @inline(__always) private func putShort(_ value: Int) throws {
        guard value >= 0, count < capacity else { throw Failure.complexity }
        storage.storeBytes(of: UInt8(min(value, 255)), toByteOffset: count, as: UInt8.self)
        count += 1
        if value >= 255 { try put(value) }
    }
    private func put(_ range: NSRange) throws {
        if relative {
            try putShort(offset(range.location, from: logicalBase))
            try putShort(range.length)
            logicalBase = NSMaxRange(range)
        } else {
            try put(range.location)
            try put(range.length)
        }
    }
    private func put(_ range: Range<Int>, replay: Bool = false) throws {
        if relative {
            try putShort(offset(range.lowerBound, from: byteBase) << 1 | (replay ? 1 : 0))
            try putShort(range.count)
            byteBase = range.upperBound
        } else {
            try put(range.lowerBound | (replay ? 0x8000_0000 : 0))
            try put(range.count)
        }
    }
    private func put(_ values: [Int], _ cancelled: () -> Bool) throws {
        try put(values.count)
        for (i, n) in values.enumerated() {
            if i != 0 && i.isMultiple(of: 8192) && cancelled() { throw CancellationError() }
            try put(n)
        }
    }
    private func put(_ kind: Kind, _ cancelled: () -> Bool) throws {
        switch kind {
        case .paragraph: try put(0)
        case .heading(let n):
            try put(1)
            try put(n)
        case .rule: try put(2)
        case .code(let s):
            try put(3)
            try put(s, cancelled)
        case .table(let grid):
            try put(4)
            try put(grid.align, cancelled)
            try put(grid.widths, cancelled)
            try put(grid.rows.count)
            var checkpoint = count + (32 << 10)
            for row in grid.rows {
                if count >= checkpoint {
                    if cancelled() { throw CancellationError() }
                    checkpoint = count + (32 << 10)
                }
                try put(row.count)
                for cell in row { try put(cell) }
            }
        case .quote(let s):
            try put(5)
            try put(s, cancelled)
        case .summary(let n):
            try put(6)
            try put(n)
        case .diagram(let s):
            try put(7)
            try put(s, cancelled)
        case .formula(let s):
            try put(8)
            try put(s, cancelled)
        case .raw: try put(9)
        case .list(let n):
            try put(10)
            try put(n)
        }
    }
    private func put(_ style: Style, _ cancelled: () -> Bool) throws {
        switch style {
        case .strong: try put(0)
        case .italic: try put(1)
        case .strike: try put(2)
        case .mono: try put(3)
        case .link(let s):
            try put(4)
            try put(s, cancelled)
        case .superscript: try put(5)
        case .subscriptText: try put(6)
        case .math(let s):
            try put(7)
            try put(s, cancelled)
        case .image(let s):
            try put(8)
            try put(s, cancelled)
        case .marker: try put(9)
        case .footnote(let n, let definition):
            try put(definition ? 11 : 10)
            try put(n)
        }
    }
    // NSString and TextKit both use UTF-16 offsets. Transfer the body as
    // native code units, in a separate aligned field before variable strings.
    private func putBody(_ body: NSString, _ cancelled: () -> Bool) throws {
        let size = body.length * MemoryLayout<UniChar>.stride
        guard size <= capacity - count else { throw Failure.complexity }
        if size > 0 {
            let dest = storage.advanced(by: count).bindMemory(to: UniChar.self, capacity: body.length)
            // Write directly into the packet. Adjacent slices can split a
            // surrogate pair because the wire format holds raw UTF-16 units.
            var start = 0
            while start < body.length {
                if cancelled() { throw CancellationError() }
                let n = min(65536, body.length - start)
                body.getCharacters(dest.advanced(by: start), range: NSRange(location: start, length: n))
                start += n
                count += n * MemoryLayout<UniChar>.stride
            }
        }
    }
    // Decode metadata first. Its initial bytes may share a page with the
    // end of the body, and Core Foundation may release supplied storage
    // immediately if it decides to copy the string.
    private func finishBody(offset: Int, length: Int, consuming: Bool) throws -> NSString {
        let size = length * MemoryLayout<UniChar>.stride
        let data = storage.advanced(by: offset).assumingMemoryBound(to: UniChar.self)
        // Foundation can store an ASCII copy at one byte per character.
        // Preserve that saving for medium bodies. Share UTF-16 pages for
        // non-Latin text instead of allocating another full copy.
        let adopt = consuming && offset < page && (size >= 1 << 20 ||
            (size >= 256 << 10 && UnsafeBufferPointer(start: data, count: length).contains { $0 > 255 }))
        guard adopt else {
            let text = length == 0 ? "" as NSString : NSString(characters: data, length: length)
            if consuming {
                munmap(storage, capacity)
                capacity = 0
                count = 0
            }
            return text
        }

        // The fixed header and first code unit share the first page. The
        // allocator only owns the prefix, including the last partial page.
        var context = CFAllocatorContext()
        context.info = UnsafeMutableRawPointer(bitPattern: offset + size)
        context.deallocate = { pointer, byteCount in
            guard let pointer, let byteCount else { return }
            let header = Int(bitPattern: pointer) % Int(getpagesize())
            munmap(pointer.advanced(by: -header), Int(bitPattern: byteCount))
        }
        guard let deallocator = CFAllocatorCreate(nil, &context)?.takeRetainedValue() else {
            throw Failure.unreadable
        }
        let prefix = (offset + size + page - 1) / page * page
        if prefix < capacity { munmap(storage.advanced(by: prefix), capacity - prefix) }
        // From here the packet must neither access nor unmap these pages.
        capacity = 0
        count = 0
        guard let result = CFStringCreateWithCharactersNoCopy(nil, data, length, deallocator) else {
            throw Failure.unreadable
        }
        return result as NSString
    }
    func encode(_ doc: Snapshot, cancelled: () -> Bool = { false }) throws {
        _ = try encode(doc, inline: true, cancelled: cancelled)
    }

    // Only the worker sends a segmented response. The reusable packet used
    // for compression and verification stays contiguous.
    private func encode(_ doc: Snapshot, inline: Bool, cancelled: () -> Bool) throws -> Int {
        guard capacity > 0, !busy else { throw Failure.unreadable }
        busy = true
        var complete = false
        defer {
            busy = false
            if !complete { count = 0 }
        }
        count = 0
        logicalBase = 0
        byteBase = 0
        try put(format)
        for byte in doc.source.digest { try put(Int(byte)) }
        try put(doc.body.length)
        let header = count
        if inline { try putBody(doc.body, cancelled) }
        // A whole document may be a single block or have most of its
        // payload in links, targets or fallback records after the last block.
        var checkpoint = count + (32 << 10)
        @inline(__always) func checkProgress() throws {
            if count >= checkpoint {
                if cancelled() { throw CancellationError() }
                checkpoint = count + (32 << 10)
            }
        }
        try put(doc.blocks.count)
        for (i, b) in doc.blocks.enumerated() {
            if i.isMultiple(of: 128) && cancelled() { throw CancellationError() }
            try put(b.range)
            try put(b.source)
            try put(b.kind, cancelled)
            try put(Int(b.fingerprint >> 32))
            try put(Int(b.fingerprint & 0xffff_ffff))
            try put(b.folds, cancelled)
            try put(b.spans.count)
            for span in b.spans {
                try checkProgress()
                try put(span.range)
                try put(span.style, cancelled)
            }
            try put(b.mappings.count)
            for m in b.mappings {
                try checkProgress()
                try put(m.bytes, replay: m.needsReplay)
                try put(m.logical)
            }
        }
        try put(doc.headings.count)
        for h in doc.headings {
            try checkProgress()
            try put(h.id, cancelled)
            try put(h.title, cancelled)
            try put(h.level)
            try put(h.block)
        }
        try put(doc.targetCount)
        // Keep named anchors first so the remaining count is a capacity
        // hint for the ordinary heading/footnote table.
        try doc.namedAnchors.forEachUTF8 { key, pos in
            try checkProgress()
            try put(key, cancelled)
            try put(pos)
        }
        for (key, pos) in doc.primaryTargets {
            try checkProgress()
            try put(key, cancelled)
            try put(pos)
        }
        try put(doc.objects.count)
        for (range, s) in doc.objects {
            try checkProgress()
            try put(range)
            try put(s, cancelled)
        }
        try put(doc.imageFallbacks.count)
        for range in doc.imageFallbacks {
            try checkProgress()
            try put(range)
        }
        try put(doc.metadata == nil ? 0 : 1)
        if let value = doc.metadata { try put(value, cancelled) }
        complete = true
        return header
    }

    // Retain only the body and encoded fields while the receiver drains
    // its pipe. Header, UTF-16 code units and metadata have the same wire
    // representation as encode(_:cancelled:), including across surrogates.
    struct Response {
        private let packet: SnapshotPacket
        private let header: Int
        private let body: NSString?
        let count: Int

        init(_ doc: Snapshot, capacity: Int = SnapshotPacket.limit) throws {
            let bytes = doc.body.length * MemoryLayout<UniChar>.stride
            let split = bytes >= 512 << 10
            guard bytes <= capacity, capacity <= SnapshotPacket.limit else { throw Failure.complexity }
            let fields = try SnapshotPacket(capacity: split ? capacity - bytes : capacity)
            header = try fields.encode(doc, inline: !split, cancelled: { false })
            body = split ? doc.body : nil
            packet = fields
            count = fields.count + (split ? bytes : 0)
        }

        func send(_ emit: (UnsafeRawBufferPointer) throws -> Void) rethrows {
            guard let body else { return try packet.send(emit) }
            try packet.send { fields in
                try emit(UnsafeRawBufferPointer(rebasing: fields[..<header]))
                try Self.sendBody(body, emit)
                try emit(UnsafeRawBufferPointer(rebasing: fields[header...]))
            }
        }

        private static func sendBody(_ body: NSString, _ emit: (UnsafeRawBufferPointer) throws -> Void) rethrows {
            if let units = CFStringGetCharactersPtr(body) {
                try withExtendedLifetime(body) {
                    try emit(UnsafeRawBufferPointer(start: units, count: body.length * MemoryLayout<UniChar>.stride))
                }
                return
            }
            // A bridged Swift string may be UTF-8 backed. Expand at most
            // 128 KiB at a time instead of materializing the entire body.
            let units = UnsafeMutableBufferPointer<UniChar>.allocate(capacity: 65536)
            defer { units.deallocate() }
            var start = 0
            while start < body.length {
                let n = min(units.count, body.length - start)
                body.getCharacters(units.baseAddress!, range: NSRange(location: start, length: n))
                try emit(UnsafeRawBufferPointer(start: units.baseAddress!, count: n * MemoryLayout<UniChar>.stride))
                start += n
            }
        }
    }

    @inline(__always) private func int(_ maxValue: Int = Int.max) throws -> Int {
        guard cursor <= count - 4 else { throw Failure.unreadable }
        let result = Int(storage.loadUnaligned(fromByteOffset: cursor, as: UInt32.self))
        guard result <= maxValue else { throw Failure.unreadable }
        cursor += 4
        return result
    }
    private func string() throws -> String {
        let length = try int()
        guard length <= count - cursor else { throw Failure.unreadable }
        let bytes = UnsafeRawBufferPointer(start: storage.advanced(by: cursor), count: length)
        guard let value = strictUTF8(bytes) else { throw Failure.unreadable }
        cursor += length
        return value
    }
    @inline(__always) private func short(_ limit: Int = Int.max) throws -> Int {
        guard cursor < count else { throw Failure.unreadable }
        let byte = Int(storage.load(fromByteOffset: cursor, as: UInt8.self))
        cursor += 1
        if byte == 255 { return try int(limit) }
        guard byte <= limit else { throw Failure.unreadable }
        return byte
    }
    @inline(__always) private func start(_ word: Int, from end: Int, limit: Int) throws -> Int {
        let value = end + ((word >> 1) ^ -(word & 1))
        guard value >= 0, value <= limit else { throw Failure.unreadable }
        return value
    }
    private func range(_ limit: Int) throws -> NSRange {
        if relative {
            let location = try start(short(), from: logicalBase, limit: limit)
            let length = try short(limit - location)
            logicalBase = location + length
            return NSRange(location: location, length: length)
        }
        let location = try int(limit)
        return try NSRange(location: location, length: int(limit - location))
    }
    private func sourceRange(_ limit: Int) throws -> (Range<Int>, Bool) {
        if relative {
            let word = try short()
            let location = try start(word >> 1, from: byteBase, limit: limit)
            byteBase = try location + short(limit - location)
            return (location..<byteBase, word & 1 != 0)
        }
        let word = try int()
        let location = word & 0x7fff_ffff
        guard location <= limit else { throw Failure.unreadable }
        return (try location..<location + int(limit - location), word != location)
    }
    private func array<T>(_ limit: Int, _ minBytes: Int, _ cancelled: () -> Bool, _ item: () throws -> T) throws -> [T] {
        let n = try int(limit)
        guard n <= (count - cursor) / minBytes else { throw Failure.unreadable }
        var a = [T]()
        a.reserveCapacity(n)
        for i in 0..<n {
            if i.isMultiple(of: 2048) && i != 0 {
                if cancelled() { throw CancellationError() }
                discardReadPages()
            }
            a.append(try item())
        }
        return a
    }
    private func kind(_ source: Source, _ bytes: Range<Int>, _ logical: NSRange, _ cancelled: () -> Bool) throws -> Kind {
        switch try int() {
        case 0: return .paragraph
        case 1:
            let level = try int(6)
            guard level >= 1 else { throw Failure.unreadable }
            return .heading(level)
        case 2: return .rule
        case 3: return try .code(string())
        case 4:
            let align = try array(1024, 4, cancelled) { try int(2) }
            let widths = try array(1024, 4, cancelled) { try int(logical.length) }
            let n = try int(600_000)
            guard !align.isEmpty, align.count == widths.count, n > 0, n <= (count - cursor) / 4 else {
                throw Failure.unreadable
            }
            var rows = GridRows()
            rows.reserve(rows: n, columns: align.count)
            var end = logical.location
            var checkpoint = cursor + (32 << 10)
            for _ in 0..<n {
                if cursor >= checkpoint {
                    checkpoint = cursor + (32 << 10)
                    if cancelled() { throw CancellationError() }
                    discardReadPages()
                }
                let columns = try int(align.count)
                for _ in 0..<columns {
                    let r = try range(NSMaxRange(logical))
                    guard r.location >= end else { throw Failure.unreadable }
                    rows.appendCell(r.location, r.length)
                    end = NSMaxRange(r)
                }
                rows.endRow()
            }
            return .table(Grid(rows: rows, align: align, widths: widths, source: source.text, bytes: bytes))
        case 5: return try .quote(string())
        case 6: return try .summary(int())
        case 7: return try .diagram(string())
        case 8: return try .formula(string())
        case 9: return .raw
        case 10: return try .list(int())
        default: throw Failure.unreadable
        }
    }
    private func style() throws -> Style {
        switch try int() {
        case 0: return .strong
        case 1: return .italic
        case 2: return .strike
        case 3: return .mono
        case 4: return try .link(string())
        case 5: return .superscript
        case 6: return .subscriptText
        case 7: return try .math(string())
        case 8: return try .image(string())
        case 9: return .marker
        case 10: return try .footnote(int(50000), definition: false)
        case 11: return try .footnote(int(50000), definition: true)
        default: throw Failure.unreadable
        }
    }
    // Only fresh worker replies and temporary decompressed buffers are
    // disposable on failure. Never discard pages of a replayable packet.
    func decodeOnce(_ source: Source, cancelled: () -> Bool) throws -> Snapshot {
        guard !busy else { throw Failure.unreadable }
        defer {
            if capacity > 0 {
                munmap(storage, capacity)
                capacity = 0
                count = 0
            }
        }
        return try read(source, consuming: true, disposable: true, cancelled: cancelled)
    }

    // A successful consuming decode invalidates the input buffer. Callers
    // that compare or replay a packet keep the default independent string.
    func decode(
        _ source: Source, consuming: Bool = false, cancelled: () -> Bool = { false }
    ) throws -> Snapshot {
        try read(source, consuming: consuming, disposable: false, cancelled: cancelled)
    }

    private func read(_ source: Source, consuming: Bool, disposable: Bool, cancelled: () -> Bool) throws -> Snapshot {
        guard capacity > 0, !busy else { throw Failure.unreadable }
        busy = true
        defer { busy = false }
        cursor = 0
        logicalBase = 0
        byteBase = 0
        guard try int() == format else { throw Failure.unreadable }
        for byte in source.digest {
            guard try int() == Int(byte) else { throw Failure.unstable }
        }
        let length = try int((count - cursor) / MemoryLayout<UniChar>.stride)
        let bodyOffset = cursor
        guard length <= (count - cursor) / MemoryLayout<UniChar>.stride else { throw Failure.unreadable }
        cursor += length * MemoryLayout<UniChar>.stride
        if disposable { nextPage = (cursor + page - 1) / page * page }
        let size = source.text.utf8.count
        var end = 0
        let n = try int(600_000)
        guard n <= (count - cursor) / (relative ? 28 : 40) else { throw Failure.unreadable }
        let blocks = try BlockList(count: n) { () -> Block in
            if cancelled() { throw CancellationError() }
            discardReadPages()
            let r = try range(length)
            guard r.location >= end else { throw Failure.unreadable }
            end = NSMaxRange(r)
            let (origin, replayed) = try sourceRange(size)
            guard !replayed else { throw Failure.unreadable }
            let type = try kind(source, origin, r, cancelled)
            let fingerprint = try UInt64(int()) << 32 | UInt64(int())
            let folds = try array(600_000, 4, cancelled) { try int() }
            let spans = try array(3_000_000, relative ? 6 : 12, cancelled) { try Span(range: range(length), style: style()) }
            let mappings = try array(4_000_000, relative ? 4 : 16, cancelled) {
                let (bytes, replay) = try sourceRange(size)
                let logical = try range(length)
                if replay && (bytes.count > LiteralCursor.stride + 34 || logical.length > LiteralCursor.stride + 2) {
                    throw Failure.unreadable
                }
                return Mapping(bytes: bytes, logical: logical, replay: replay)
            }
            return Block(
                range: r, source: origin, kind: type, spans: spans, folds: folds, mappings: mappings,
                fingerprint: fingerprint, spanGroups: Block.spanGroups(spans))
        }
        let headings = try array(blocks.count, 16, cancelled) {
            try Heading(id: string(), title: string(), level: int(6), block: int(blocks.count - 1))
        }
        let targetCount = try int(650_000)
        // Each entry needs at least a string length and a logical offset.
        // Avoid keeping two large hash tables live when decoding a directory.
        guard targetCount <= (count - cursor) / 8 else { throw Failure.unreadable }
        var targets = [String: Int]()
        var namedAnchors = NamedAnchors()
        for i in 0..<targetCount {
            if i.isMultiple(of: 1024) && i != 0 {
                if cancelled() { throw CancellationError() }
                discardReadPages()
            }
            let name = try string()
            let position = try int(length)
            if let named = NamedAnchors.isName(name) {
                namedAnchors.register(name, named: named, at: position)
            } else {
                if targets.isEmpty { targets.reserveCapacity(targetCount - i) }
                targets[name] = position
            }
        }
        // The search projection walks these two ordered lists once. Reject
        // overlapping records before they can address its temporary buffer.
        var previous = 0
        let objects = try array(650_000, relative ? 6 : 12, cancelled) {
            let r = try range(length)
            guard r.length == 1 || r.length == 7, r.location >= previous else { throw Failure.unreadable }
            previous = NSMaxRange(r)
            return (r, try string())
        }
        previous = 0
        var object = 0
        let fallbacks = try array(800_000, relative ? 2 : 8, cancelled) {
            let r = try range(length)
            while object < objects.count, NSMaxRange(objects[object].0) <= r.location { object += 1 }
            guard r.length > 0, r.location >= previous,
                object == objects.count || NSMaxRange(r) <= objects[object].0.location
            else { throw Failure.unreadable }
            previous = NSMaxRange(r)
            return r
        }
        let metadata = try int(1) == 0 ? nil : try string()
        guard cursor == count else { throw Failure.unreadable }
        if cancelled() { throw CancellationError() }
        let body = try finishBody(offset: bodyOffset, length: length, consuming: consuming)
        return Snapshot(
            source: source, body: body, blocks: blocks, headings: headings, metadata: metadata, targets: targets,
            objects: objects, imageFallbacks: fallbacks, namedAnchors: namedAnchors)
    }
}
