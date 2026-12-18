import Foundation

// Immutable block index. Large, known-size results are decoded directly into
// anonymous VM. Releasing the final snapshot unmaps these pages independently
// of the heap allocator. The source file is never mapped.
public struct BlockList: RandomAccessCollection {
    private final class Region {
        let pointer: UnsafeMutablePointer<Block>
        let size: Int
        var initialized = 0
        init?(_ n: Int) {
            size = n * MemoryLayout<Block>.stride
            guard size >= 1 << 20,
                let memory = mmap(nil, size, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0),
                memory != MAP_FAILED
            else { return nil }
            pointer = memory.bindMemory(to: Block.self, capacity: n)
        }
        deinit {
            pointer.deinitialize(count: initialized)
            munmap(pointer, size)
        }
    }

    private let local: [Block]
    private let region: Region?
    var byteCost: Int { region?.size ?? local.capacity * MemoryLayout<Block>.stride }
    public var startIndex: Int { 0 }
    public var endIndex: Int { region?.initialized ?? local.count }

    init(_ values: [Block]) {
        local = values
        region = nil
    }
    init(count: Int, next: () throws -> Block) rethrows {
        if let allocation = Region(count) {
            for i in 0..<count {
                allocation.pointer.advanced(by: i).initialize(to: try next())
                allocation.initialized += 1
            }
            local = []
            region = allocation
        } else {
            var values = [Block]()
            values.reserveCapacity(count)
            for _ in 0..<count { values.append(try next()) }
            local = values
            region = nil
        }
    }
    // Read only the fields needed by a sequential pass. The temporary
    // buffer is borrowed from this snapshot, regardless of backing storage.
    func withBlocks<R>(_ read: (UnsafeBufferPointer<Block>) -> R) -> R {
        if let region {
            return withExtendedLifetime(region) {
                read(UnsafeBufferPointer(start: region.pointer, count: region.initialized))
            }
        }
        return local.withUnsafeBufferPointer(read)
    }

    public subscript(i: Int) -> Block {
        guard let region else { return local[i] }
        precondition(i >= 0 && i < region.initialized)
        return region.pointer[i]
    }
}
