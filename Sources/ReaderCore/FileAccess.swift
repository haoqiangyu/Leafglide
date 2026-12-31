import CryptoKit
import Foundation
import os

public enum Paths {
    public static let extensions = ["md", "markdown", "mkd", "mdown"]
    // A sandbox may deny even a metadata lookup inside the Trash. Check the
    // destination components before following a move or a resolved bookmark.
    static func isInTrash(_ url: URL) -> Bool {
        guard url.isFileURL else { return false }
        let parents = url.pathComponents.dropLast()
        if parents.contains(".Trash") { return true }
        guard let index = parents.firstIndex(of: ".Trashes"),
            let user = parents.dropFirst(index + 1).first else { return false }
        return UInt32(user) != nil
    }
    // Split on the ASCII URL delimiter even if a combining mark immediately
    // follows. Percent-encoded '#' characters remain part of the path.
    public static func fragment(_ value: String) -> String? {
        let raw = value.utf8
        guard let marker = raw.firstIndex(of: 35) else { return nil }
        return String(decoding: raw[raw.index(after: marker)...], as: UTF8.self)
    }

    // Strip queries and fragments before decoding literal %3F and %23.
    static func pathPart(_ value: String) -> String {
        String(decoding: value.utf8.prefix(while: { $0 != 35 && $0 != 63 }), as: UTF8.self)
    }

    public static func resolve(_ value: String, relativeTo document: URL) -> URL? {
        guard !value.isEmpty, !value.hasPrefix("//"), !value.contains("\0") else { return nil }
        if value.utf8.first == 35 { return document }
        if let scheme = URL(string: value)?.scheme?.lowercased() {
            guard ["http", "https"].contains(scheme) else { return nil }
            return URL(string: value)
        }
        let path = pathPart(value)
        let decoded = path.removingPercentEncoding ?? path
        guard !decoded.contains("\0") else { return nil }
        if decoded.isEmpty { return document }
        return URL(fileURLWithPath: decoded, relativeTo: document.deletingLastPathComponent()).standardizedFileURL
    }
    public struct FileID: Hashable {
        private let volume: dev_t
        private let number: ino_t
        public init?(_ url: URL) {
            guard url.isFileURL, let stamp = Stamp(url) else { return nil }
            volume = stamp.device
            number = stamp.id
        }
    }
    public static func same(_ a: URL, _ b: URL) -> Bool {
        if a.standardizedFileURL == b.standardizedFileURL { return true }
        guard let x = Stamp(a), let y = Stamp(b) else { return false }
        return x.id == y.id && x.device == y.device
    }
}
public struct Stamp: Equatable {
    package var markFileID: String { "\(device):\(id)" }
    package var markRevision: String { "\(markFileID):\(size):\(sec):\(nano):\(changeSec):\(changeNano)" }
    let regular: Bool
    let device: dev_t, id: ino_t, size: Int64, sec: Int, nano: Int, changeSec: Int, changeNano: Int
    public init?(_ url: URL) {
        var s = stat()
        guard stat(url.path, &s) == 0 else { return nil }
        self.init(s)
    }
    fileprivate init?(descriptor: Int32) {
        var s = stat()
        guard fstat(descriptor, &s) == 0 else { return nil }
        self.init(s)
    }
    init(_ s: stat) {
        regular = (s.st_mode & S_IFMT) == S_IFREG
        device = s.st_dev
        id = s.st_ino
        size = s.st_size
        sec = s.st_mtimespec.tv_sec
        nano = s.st_mtimespec.tv_nsec
        changeSec = s.st_ctimespec.tv_sec
        changeNano = s.st_ctimespec.tv_nsec
    }
}
public final class Scope {
    public let url: URL
    let active: Bool
    public init(_ url: URL) {
        self.url = url
        active = url.startAccessingSecurityScopedResource()
    }
    deinit { if active { url.stopAccessingSecurityScopedResource() } }
}
public struct Reference: Codable, Identifiable {
    public var url: URL
    public var id: String { url.path }
    public var bookmark: Data?
    public init(_ url: URL) {
        self.url = url
        bookmark = try? url.bookmarkData(
            options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess], includingResourceValuesForKeys: nil,
            relativeTo: nil)
    }
    public mutating func access() -> Scope {
        var stale = false
        if let bookmark,
            let resolved = try? URL(
                resolvingBookmarkData: bookmark, options: [.withSecurityScope, .withoutUI], relativeTo: nil,
                bookmarkDataIsStale: &stale)
        {
            if resolved != url && Paths.isInTrash(resolved) { return Scope(url) }
            let lease = Scope(resolved)
            url = resolved
            if stale { self = Reference(resolved) }
            return lease
        }
        return Scope(url)
    }
}
extension Source {
    /// Retain only the immutable original string for the next coordinated read.
    /// The first BOM is part of the file digest but absent from the string.
    public struct ByteReference {
        fileprivate let text: String
        fileprivate let size: Int
        fileprivate let digest: Data
        private var marker: Int { size - text.utf8.count }

        // Return only whole verified chunks. A mismatch is read again from
        // that chunk's start, so no partially compared bytes can leak through.
        fileprivate func verifiedPrefix(_ descriptor: Int32, cancelled: () -> Bool) throws -> Int {
            let skip = marker
            precondition(skip == 0 || skip == 3)
            var string = text
            return try string.withUTF8 { original in
                let capacity = min(128 << 10, size)
                let buffer = UnsafeMutableRawBufferPointer.allocate(byteCount: capacity, alignment: 16)
                defer { buffer.deallocate() }
                var verified = 0
                while verified < size {
                    if cancelled() { throw CancellationError() }
                    let count = min(capacity, size - verified)
                    try FileReader.readExactly(
                        descriptor, at: verified, into: UnsafeMutableRawBufferPointer(rebasing: buffer[..<count]))
                    let start = verified == 0 ? skip : 0
                    if start > 0 && !(buffer[0] == 239 && buffer[1] == 187 && buffer[2] == 191) { break }
                    if count > start && memcmp(
                        buffer.baseAddress!.advanced(by: start),
                        original.baseAddress!.advanced(by: verified + start - skip), count - start) != 0
                    { break }
                    verified += count
                }
                return verified
            }
        }

        fileprivate func copyVerified(_ count: Int, into buffer: UnsafeMutableRawBufferPointer) {
            let skip = marker
            precondition(count >= skip && count <= size && count <= buffer.count)
            if skip > 0 {
                buffer[0] = 239
                buffer[1] = 187
                buffer[2] = 191
            }
            var string = text
            string.withUTF8 {
                let destination = UnsafeMutableRawBufferPointer(rebasing: buffer[skip..<count])
                destination.copyMemory(from: UnsafeRawBufferPointer(UnsafeBufferPointer(rebasing: $0[..<(count - skip)])))
            }
        }
    }
    public var byteReference: ByteReference { ByteReference(text: text, size: size, digest: digest) }

    /// Export the displayed revision even if the original disappeared or changed.
    public func writeRecoveryCopy(to destination: URL) throws {
        var bytes = Data(count: size)
        if size > 0 {
            bytes.withUnsafeMutableBytes { byteReference.copyVerified(size, into: $0) }
        }
        // Recreating the missing original must fail if another writer got there first.
        let options: Data.WritingOptions = Paths.same(url, destination) ? .withoutOverwriting : .atomic
        try bytes.write(to: destination, options: options)
    }
}
public enum FileReader {
    /// Budget for a whole-document snapshot. Larger files use PreviewSlice.
    public static let snapshotBudget = 32 << 20

    fileprivate static func readExactly(
        _ descriptor: Int32, at start: Int, into buffer: UnsafeMutableRawBufferPointer
    ) throws {
        var offset = 0
        while offset < buffer.count {
            let n = Darwin.pread(
                descriptor, buffer.baseAddress!.advanced(by: offset), buffer.count - offset, off_t(start + offset))
            if n < 0 && errno == EINTR { continue }
            if n <= 0 { throw Failure.unstable }
            offset += n
        }
    }
    public static func read(_ url: URL, limit: Int = snapshotBudget) throws -> Source {
        guard let source = try readRevision(url, limit: limit, matching: nil).source else {
            throw Failure.unstable
        }
        return source
    }
    // A metadata change or atomic replacement can preserve the entire file.
    // Check bytes before allocating text, line offsets and UTF-16 checkpoints.
    public static func readRevision(
        _ url: URL, limit: Int = snapshotBudget, matching: Data?, alternate: Data? = nil, reusable: Set<Data> = [],
        packed: PackedSnapshot? = nil, comparing: [Source.ByteReference] = [],
        onOversize: (Int64) -> Void = { _ in }, cancelled: () -> Bool = { false }
    )
        throws -> (
            source: Source?, stamp: Stamp, digest: Data
        )
    {
        var error: NSError?
        if cancelled() { throw CancellationError() }
        var value: Result<(Source?, Stamp, Data), Error>?
        NSFileCoordinator().coordinate(readingItemAt: url, options: .withoutChanges, error: &error) { file in
            value = Result {
                if file != url && Paths.isInTrash(file) { throw Failure.missing }
                guard let before = Stamp(file) else {
                    throw classify(NSError(domain: NSPOSIXErrorDomain, code: Int(errno)))
                }
                guard before.regular else { throw Failure.unreadable }
                guard before.size <= limit else {
                    // Report the size of the coordinated version. A metadata
                    // lookup after the error can observe a different file.
                    onOversize(before.size)
                    throw Failure.tooLarge
                }
                let handle = try FileHandle(forReadingFrom: file)
                defer { try? handle.close() }
                let descriptor = handle.fileDescriptor
                guard before == Stamp(descriptor: descriptor) else { throw Failure.unstable }
                let count = Int(before.size)
                func reusableDigest(_ digest: Data) -> Bool {
                    digest == matching || digest == alternate || reusable.contains(digest)
                }
                func validate() throws {
                    if cancelled() { throw CancellationError() }
                    guard before == Stamp(descriptor: descriptor), before == Stamp(file) else {
                        throw Failure.unstable
                    }
                }

                // The first size-compatible reference usually matches. Avoid
                // reading a whole file again for every open window on a miss.
                let reference = comparing.first { $0.size == count && reusableDigest($0.digest) }
                let verified = try reference?.verifiedPrefix(descriptor, cancelled: cancelled) ?? 0
                if let reference, verified == count {
                    try validate()
                    return (nil, before, reference.digest)
                }

                // Never map the file itself. Another process may truncate it.
                if cancelled() { throw CancellationError() }
                var bytes: Data
                if count >= 1 << 20,
                    let address = mmap(nil, count, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0),
                    address != MAP_FAILED
                {
                    bytes = Data(bytesNoCopy: address, count: count, deallocator: .unmap)
                } else {
                    bytes = Data(count: count)
                }
                try bytes.withUnsafeMutableBytes { raw in
                    if verified > 0 { reference?.copyVerified(verified, into: raw) }
                    var offset = verified
                    while offset < count {
                        if cancelled() { throw CancellationError() }
                        let end = min(count, offset + (512 << 10))
                        try readExactly(
                            descriptor, at: offset, into: UnsafeMutableRawBufferPointer(rebasing: raw[offset..<end]))
                        offset = end
                    }
                }
                try validate()
                let digest = Data(SHA256.hash(data: bytes))
                if cancelled() { throw CancellationError() }
                if reusableDigest(digest) {
                    return (nil, before, digest)
                }
                let result = try Source(bytes, url: url, digest: digest, reuse: packed?.index, cancelled: cancelled)
                os_signpost(.event, log: trace, name: "source_loaded")
                return (result, before, digest)
            }
        }
        switch value {
        case .success(let result): return result
        case .failure(is CancellationError): throw CancellationError()
        case .failure(let underlying): throw classify(underlying)
        case nil: throw classify(error)
        }
    }

    /// A slow parse can finish several saves behind a streaming writer.
    /// Only use that complete, stable revision as an intermediate frame if
    /// the current file still starts with its exact original bytes. Never
    /// infer this from file identity, timestamps, or length alone.
    public static func stillExtends(
        _ source: Source, cancelled: () -> Bool = { false }
    ) -> Bool {
        guard source.size > 0, !cancelled() else { return false }
        var error: NSError?
        var matches = false
        NSFileCoordinator().coordinate(readingItemAt: source.url, options: .withoutChanges, error: &error) {
            file in
            // The next append can land during the comparison. Reopen once, after closing
            // the old descriptor, and verify the complete prefix again. A
            // second race must wait for the watcher, just like a rewrite.
            for _ in 0..<2 {
                guard let before = Stamp(file), before.regular, before.size > source.size,
                    before.size <= snapshotBudget, !cancelled(), let handle = try? FileHandle(forReadingFrom: file)
                else { return }
                defer { try? handle.close() }
                let fd = handle.fileDescriptor
                guard before == Stamp(descriptor: fd) else { continue }
                guard (try? source.byteReference.verifiedPrefix(fd, cancelled: cancelled)) == source.size else {
                    return
                }
                if before == Stamp(descriptor: fd), before == Stamp(file) {
                    matches = true
                    return
                }
            }
        }
        return error == nil && matches && !cancelled()
    }

    // Attributes can be readable while opening the data fork is denied.
    // The coordinator and FileHandle report errors at different layers.
    static func classify(_ error: Error?) -> Failure {
        if let failure = error as? Failure { return failure }
        var current = error as NSError?
        for _ in 0..<5 {
            guard let e = current else { break }
            switch (e.domain, e.code) {
            case (NSCocoaErrorDomain, NSFileReadNoPermissionError),
                (NSPOSIXErrorDomain, Int(EACCES)), (NSPOSIXErrorDomain, Int(EPERM)):
                return .permission
            case (NSCocoaErrorDomain, NSFileNoSuchFileError), (NSCocoaErrorDomain, NSFileReadNoSuchFileError),
                (NSPOSIXErrorDomain, Int(ENOENT)), (NSPOSIXErrorDomain, Int(ENOTDIR)):
                return .missing
            default: current = e.userInfo[NSUnderlyingErrorKey] as? NSError
            }
        }
        return .unreadable
    }
}

// Dispatch sources remain bound to the old inode on atomic save. Rebind after each
// coalesced notification, even if the snapshot was byte-for-byte identical.
public final class FileWatch: NSObject, NSFilePresenter {
    public private(set) var presentedItemURL: URL?
    public let presentedItemOperationQueue = OperationQueue.main
    private var streams = [DispatchSourceFileSystemObject]()
    private var debounce: DispatchWorkItem?
    private var deadline: DispatchTime?
    /// Skip speculative reads when a selection or copy pins the displayed
    /// revision. The ordinary quiet-period notification still fires.
    public var allowsIntermediateRead: () -> Bool = { true }
    private var active = true
    private let changed: (URL) -> Void
    private let directory: Bool
    private var last: Stamp?
    private var forceCheck = false
    private var retry = 0
    private var observed: Stamp?
    private var fileDescriptor: Int32?
    private var mayHaveMoved = false
    public private(set) var itemWasRemoved = false
    public init(_ url: URL, directory: Bool = false, changed: @escaping (URL) -> Void) {
        self.presentedItemURL = url
        self.directory = directory
        self.changed = changed
        last = Stamp(url)
        observed = last
        super.init()
        if !directory { NSFileCoordinator.addFilePresenter(self) }
        bind(url)
    }
    deinit {
        // A background directory scan may be cancelled before its new
        // watches are handed to a window. Always release the descriptors.
        cancelStreams()
    }
    private func cancelStreams() {
        for stream in streams { stream.cancel() }
        streams = []
        fileDescriptor = nil
    }
    public func stop() {
        guard active else { return }
        active = false
        if !directory { NSFileCoordinator.removeFilePresenter(self) }
        debounce?.cancel()
        cancelStreams()
    }
    public func recheck() {
        forceCheck = true
        notify()
    }
    public func presentedItemDidChange() {
        guard active, let url = presentedItemURL else { return }
        signal(url)
    }
    public func presentedItemDidMove(to newURL: URL) {
        guard active else { return }
        // Keep the original URL, lease and parent watch for Finder's Put Back.
        // A move to an inaccessible URL can otherwise compare nil == nil.
        itemWasRemoved = Paths.isInTrash(newURL)
        if !itemWasRemoved { presentedItemURL = newURL }
        recheck()
    }
    public func accommodatePresentedItemDeletion(completionHandler: @escaping @Sendable (Error?) -> Void) {
        defer { completionHandler(nil) }
        guard active else { return }
        itemWasRemoved = true
        recheck()
    }
    private func bind(_ url: URL) {
        cancelStreams()
        for path in directory ? [url] : [url, url.deletingLastPathComponent()] {
            let fd = open(path.path, O_EVTONLY)
            guard fd >= 0 else { continue }
            let stream = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: fd, eventMask: [.write, .extend, .attrib, .rename, .delete, .revoke], queue: .main
            )
            stream.setCancelHandler { close(fd) }
            let parent = !directory && path != url
            if !parent && !directory { fileDescriptor = fd }
            stream.setEventHandler { [weak self] in
                guard let self, self.active, self.presentedItemURL == url else { return }
                if !parent && !self.directory, self.fileDescriptor == fd {
                    self.mayHaveMoved = true
                    if !stream.data.intersection([.delete, .rename]).isEmpty {
                        self.itemWasRemoved = true
                    }
                }
                self.signal(url)
            }
            streams.append(stream)
            stream.resume()
        }
    }
    // The file, its parent and NSFilePresenter may signal one write at
    // different times. Start the quiet period once per observed version.
    // Unrelated writes in a busy directory must not keep postponing it.
    private func signal(_ url: URL) {
        if !directory {
            let stamp = Stamp(url)
            guard stamp != observed else { return }
            let previous = observed
            observed = stamp
            // Compare consecutive observations, not just the last *delivered*
            // version. A rewrite after a rename must get the full quiet period.
            let replacement = previous?.regular == true && stamp?.regular == true
                && previous?.device == stamp?.device && previous?.id != stamp?.id && (stamp?.size ?? 0) > 0
            notify(replaced: replacement)
            return
        }
        notify()
    }
    // POSIX rename need not notify NSFilePresenter. Only follow a readable
    // Markdown sibling with the same identity if the original path is gone.
    // Editor backup + replace keeps using the replacement at the old path.
    private func relocated(_ url: URL) -> URL? {
        guard mayHaveMoved, let fd = fileDescriptor, let last, last.regular else { return nil }
        var path = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        guard fcntl(fd, F_GETPATH, &path) == 0 else { return nil }
        let candidate = URL(fileURLWithFileSystemRepresentation: path, isDirectory: false, relativeTo: nil)
        guard Paths.extensions.contains(candidate.pathExtension.lowercased()),
            Paths.same(url.deletingLastPathComponent(), candidate.deletingLastPathComponent()),
            let current = Stamp(candidate), current.id == last.id, current.device == last.device
        else { return nil }
        return candidate
    }
    private func notify(replaced: Bool = false) {
        guard active else { return }
        debounce?.cancel()
        let now = DispatchTime.now()
        var fire = now + 0.2 * Double(1 + retry)
        // A replacement on the same volume has a new identity. Keep in-place
        // writes (including truncate + fill), moves, and retries on the longer
        // delay. At 110 ms a 10 Hz writer still coalesces consecutive edits.
        let replacement = replaced && !directory && !forceCheck && retry == 0 && !itemWasRemoved
            && last?.regular == true
            && last?.device == observed?.device && last?.id != observed?.id
        if replacement { fire = now + 0.11 }
        // Keep a trailing 200 ms quiet period for ordinary saves. A writer
        // that never pauses also gets a bounded cadence, without a polling
        // timer. Never force a read of a transient truncate or missing path.
        if !directory, retry == 0, allowsIntermediateRead() {
            // A short truncate before each rewrite must not keep resetting
            // the deadline. Wait for nonempty bytes before using it.
            if let observed, observed.regular, observed.size > 0 {
                if deadline == nil { deadline = now + (observed.size > (1 << 20) ? 2.0 : 0.8) }
                if let deadline { fire = min(fire, deadline) }
            }
        } else {
            deadline = nil
        }
        let item = DispatchWorkItem { [weak self] in
            guard let self, self.active, var url = self.presentedItemURL else { return }
            var current = Stamp(url)
            // A second write may have beaten its event to the main queue.
            // Preserve the continuous writer deadline when re-arming.
            if replacement, current != self.observed, self.deadline.map({ DispatchTime.now() < $0 }) ?? true {
                self.observed = current
                self.notify()
                return
            }
            self.deadline = nil
            if current == nil, let moved = self.relocated(url) {
                url = moved
                self.presentedItemURL = url
                self.last = nil
                current = Stamp(url)
            }
            self.mayHaveMoved = false
            if current != nil { self.itemWasRemoved = false }
            self.observed = current
            self.bind(url)
            if self.directory || self.forceCheck || current != self.last {
                self.forceCheck = false
                self.last = current
                self.changed(url)
            }
            if current == nil && self.streams.isEmpty && self.retry < 6 {
                self.retry += 1
                self.notify()
            } else {
                self.retry = 0
            }
        }
        debounce = item
        DispatchQueue.main.asyncAfter(deadline: fire, execute: item)
    }
}

/// A bounded, random-access Quick Look slice. Adjacent reads compute the same
/// cut from the same bytes. No line index or allocation scales with file size.
public struct PreviewSlice {
    // Limit TextKit work per insertion while both neighbours are live.
    public static let strideBytes = 24 << 10
    public var totalBytes: Int { Int(stamp.size) }
    static let margin = 6 << 10
    public let stamp: Stamp
    public let index, count: Int
    public let range: Range<Int>
    public let bytes: Data
    public let raw: String
    public let splitsLine: Bool

    public static func sliceCount(bytes: Int) -> Int {
        // Merge a very short tail, without rounding a huge sparse file up.
        max(1, 1 + (bytes - 2 * margin - 1) / strideBytes)
    }

    fileprivate init(_ handle: FileHandle, stamp: Stamp, index: Int, cancelled: () -> Bool) throws {
        let size = Int(stamp.size)
        let step = Self.strideBytes
        let margin = Self.margin
        let count = Self.sliceCount(bytes: size)
        guard (0..<count).contains(index) else { throw Failure.unstable }
        let base = index * step
        let start = max(0, base - margin - 8)
        let end = index + 1 == count ? size : base + step + 4100
        var data = Data(count: end - start)
        try data.withUnsafeMutableBytes { try FileReader.readExactly(handle.fileDescriptor, at: start, into: $0) }
        if cancelled() { throw CancellationError() }
        func cut(_ at: Int) -> (Int, Bool) {
            if at == 0 || at == size { return (at, false) }
            let limit = at - start
            var line: Int?
            for i in stride(from: limit, through: limit - margin, by: -1) {
                let c = data[i - 1]
                if c == 10 || (c == 13 && data[i] != 10) {
                    if line == nil { line = i }
                    let before = i - (c == 10 && data[i - 2] == 13 ? 3 : 2)
                    if data[before] == 10 || data[before] == 13 { return (start + i, false) }
                }
            }
            if let line { return (start + line, false) }
            // For unbroken lines choose a grapheme boundary in a local window.
            var lower = limit - 4096
            var upper = limit + 4096
            while lower < limit && data[lower] & 0xc0 == 0x80 { lower += 1 }
            while upper > limit && data[upper] & 0xc0 == 0x80 { upper -= 1 }
            let part = String(decoding: data[lower..<upper], as: UTF8.self)
            var offset = lower
            for ch in part {
                let next = offset + ch.utf8.count
                if next > limit { break }
                offset = next
            }
            return (start + offset, true)
        }
        let left = cut(base)
        let right = cut(index + 1 == count ? size : base + step)
        let part = data.subdata(in: (left.0 - start)..<(right.0 - start))
        let body = part.dropFirst(index == 0 && part.starts(with: [239,187,191]) ? 3 : 0)
        guard let text = body.withUnsafeBytes(strictUTF8), !text.utf8.contains(0) else { throw Failure.encoding }
        try Source.checkClusters(text as NSString, cancelled: cancelled)
        self.stamp = stamp
        self.index = index
        self.count = count
        self.range = left.0..<right.0
        self.bytes = part
        self.raw = text
        self.splitsLine = left.1 || right.1
    }

    public static func read(_ url: URL, index: Int, matching: Stamp? = nil,
                            cancelled: () -> Bool = { false }) throws -> Self {
        if cancelled() { throw CancellationError() }
        var error: NSError?
        var result: Result<Self, Error>?
        NSFileCoordinator().coordinate(readingItemAt: url, options: .withoutChanges, error: &error) { file in
            result = Result {
                if cancelled() { throw CancellationError() }
                guard let stamp = Stamp(file) else {
                    throw FileReader.classify(NSError(domain: NSPOSIXErrorDomain, code: Int(errno)))
                }
                guard stamp.regular, stamp.size >= 0 else { throw Failure.unreadable }
                guard matching == nil || matching == stamp else { throw Failure.unstable }
                let handle = try FileHandle(forReadingFrom: file)
                defer { try? handle.close() }
                guard stamp == Stamp(descriptor: handle.fileDescriptor) else { throw Failure.unstable }
                let page = try Self(handle, stamp: stamp, index: index, cancelled: cancelled)
                guard stamp == Stamp(descriptor: handle.fileDescriptor), stamp == Stamp(file) else {
                    throw Failure.unstable
                }
                return page
            }
        }
        switch result {
        case .success(let page): return page
        case .failure(is CancellationError): throw CancellationError()
        case .failure(let e): throw FileReader.classify(e)
        case nil: throw FileReader.classify(error)
        }
    }
}

extension PreviewSlice {
    /// A scan uses the same cuts as the viewport, but opens the file only once.
    /// Do not hold an NSFileCoordinator read claim while parsing a large file.
    package static func scan(_ url: URL, matching stamp: Stamp, cancelled: () -> Bool,
                             visit: (PreviewSlice) throws -> Void) throws {
        guard stamp.regular, stamp.size > 0, Stamp(url) == stamp else { throw Failure.unstable }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let count = sliceCount(bytes: Int(stamp.size))
        for i in 0..<count {
            if cancelled() { throw CancellationError() }
            guard Stamp(descriptor: handle.fileDescriptor) == stamp else { throw Failure.unstable }
            try autoreleasepool {
                let slice = try Self(handle, stamp: stamp, index: i, cancelled: cancelled)
                guard Stamp(descriptor: handle.fileDescriptor) == stamp, Stamp(url) == stamp else {
                    throw Failure.unstable
                }
                try visit(slice)
            }
        }
        if cancelled() { throw CancellationError() }
        guard Stamp(url) == stamp else { throw Failure.unstable }
    }
}
