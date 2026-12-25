import Compression
import CryptoKit
import Foundation

/// A short-lived in-memory representation for revisiting a large tab. Never
/// persists original bytes, scopes or credentials, and cannot open a file.
public final class PackedSnapshot {
    static let packetLimit = 24 << 20
    static let compressedLimit = 8 << 20
    static let indexLimit = 3 << 20
    let digest: Data
    private let decodedSize: Int
    private let payload: Data
    let index: Source.ValidatedIndex?
    private let backup: Data?
    private let byteCount: Int
    private let hasBOM: Bool
    var recoveryCost: Int { backup.map { Self.pages($0.count) } ?? 0 }
    var cost: Int { Self.pages(payload.count) + (index?.cost ?? 0) + recoveryCost }
    private static func pages(_ n: Int) -> Int {
        let page = Int(getpagesize())
        return (n + page - 1) / page * page
    }

    private static func compress(_ input: UnsafeRawBufferPointer, limit: Int) -> Data? {
        guard limit > 0, !input.isEmpty,
            let buffer = mmap(nil, limit, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0),
            buffer != MAP_FAILED else { return nil }
        let n = compression_encode_buffer(
            buffer.assumingMemoryBound(to: UInt8.self), limit,
            input.baseAddress!.assumingMemoryBound(to: UInt8.self), input.count, nil, COMPRESSION_LZ4)
        guard n > 0 else {
            munmap(buffer, limit)
            return nil
        }
        let used = pages(n)
        if used < limit { munmap(buffer.advanced(by: used), limit - used) }
        return Data(bytesNoCopy: buffer, count: n, deallocator: .unmap)
    }

    init?(_ document: Snapshot, cancelled: () -> Bool) {
        guard !cancelled(), let packet = try? SnapshotPacket(capacity: Self.packetLimit, relative: true),
            (try? packet.encode(document, cancelled: cancelled)) != nil, !cancelled()
        else { return nil }
        let limit = min(Self.compressedLimit, packet.count * 3 / 4)
        var compressed: Data?
        packet.send { compressed = Self.compress($0, limit: limit) }
        guard let compressed, !cancelled() else { return nil }
        digest = document.source.digest
        decodedSize = packet.count
        payload = compressed
        let offsets = document.source.index
        let indexCost = offsets.cost <= Self.indexLimit ? offsets.cost : 0
        index = offsets.cost <= Self.indexLimit ? offsets : nil

        // Preserve a recoverable copy only inside the existing reservation.
        // Keep it independent of layout so a normal hit never inflates it.
        byteCount = document.source.size
        var text = document.source.text
        hasBOM = byteCount != text.utf8.count
        let page = Int(getpagesize())
        let spare = Self.compressedLimit + Self.indexLimit - Self.pages(compressed.count) - indexCost
        let allowed = min(spare / page * page, text.utf8.count)
        backup = text.withUTF8 { Self.compress(UnsafeRawBufferPointer($0), limit: allowed) }
        if cancelled() { return nil }
    }

    // Accessible only through the cache's exact-revision check. Reconstruct
    // the original marker before validating the complete file digest.
    func recover(_ url: URL, cancelled: () -> Bool) -> Snapshot? {
        guard let backup, !cancelled(), byteCount > 0, byteCount <= FileReader.snapshotBudget else { return nil }
        let prefix = hasBOM ? 3 : 0
        var bytes = Data(count: byteCount)
        let n = bytes.withUnsafeMutableBytes { (output: UnsafeMutableRawBufferPointer) -> Int in
            if hasBOM { output[0] = 239; output[1] = 187; output[2] = 191 }
            return backup.withUnsafeBytes { input in
                compression_decode_buffer(
                    output.baseAddress!.advanced(by: prefix).assumingMemoryBound(to: UInt8.self),
                    output.count - prefix, input.baseAddress!.assumingMemoryBound(to: UInt8.self),
                    input.count, nil, COMPRESSION_LZ4)
            }
        }
        guard n == byteCount - prefix, !cancelled(), Data(SHA256.hash(data: bytes)) == digest,
            let source = try? Source(bytes, url: url, digest: digest, reuse: index, cancelled: cancelled)
        else { return nil }
        bytes = Data()
        return restore(source, cancelled: cancelled)
    }

    /// The caller has already read and validated a fresh Source (including
    /// digest and access). The normal packet decoder checks all ranges again.
    public func restore(_ source: Source, cancelled: () -> Bool) -> Snapshot? {
        guard digest == source.digest, !cancelled() else { return nil }
        return SnapshotCache.codec.sync { decode(source, cancelled: cancelled) }
    }

    private func decode(_ source: Source, cancelled: () -> Bool) -> Snapshot? {
        guard !cancelled(),
            let packet = try? SnapshotPacket(capacity: decodedSize, relative: true)
        else { return nil }
        var size = 0
        packet.receive { output in
            size = payload.withUnsafeBytes { input in
                compression_decode_buffer(
                    output.baseAddress!.assumingMemoryBound(to: UInt8.self),
                    output.count, input.baseAddress!.assumingMemoryBound(to: UInt8.self),
                    input.count, nil, COMPRESSION_LZ4)
            }
        }
        guard size == decodedSize, !cancelled() else { return nil }
        return try? packet.decodeOnce(source, cancelled: cancelled)
    }
}
