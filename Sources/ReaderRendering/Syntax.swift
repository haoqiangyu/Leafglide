import AppKit
import ReaderCore

extension CodeRole {
    // Both palettes are resolved against the code surface, independently
    // of the system appearance (the reader can override it).
    private static func color(_ rgb: Int) -> NSColor {
        NSColor(
            srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
            blue: CGFloat(rgb & 255) / 255, alpha: 1)
    }
    private static let light = [0x086449, 0x81348F, 0x9E420B, 0x586573, 0x225B99, 0x125D72, 0x9B3158].map(color)
    private static let dark = [0x85D6A6, 0xDFABFA, 0xFFB480, 0xACB6BD, 0x95C5FF, 0x71D4E1, 0xFCA8BC].map(color)
    func color(dark: Bool) -> NSColor {
        (dark ? Self.dark : Self.light)[Int(rawValue)]
    }
}

// Coalesce concurrent requests from visible fragments and windows. Only
// compact, theme-independent offsets survive delivery. Neither user text nor
// a document model is retained by the cache.
enum Syntax {
    static let queue = WorkLane(limit: 2)
    #if LEAF_BENCH
        static var beforeDelivery: ((String) -> Void)?
    #endif
    struct Key: Hashable {
        let revision: UUID
        let block: Int
    }
    final class Request {
        fileprivate var cancelBlock: (() -> Void)?
        fileprivate var cancelled = false
        func cancel() {
            cancelled = true
            cancelBlock?()
            cancelBlock = nil
        }
    }
    private final class Job {
        let work = BlockOperation()
        var callbacks = [ObjectIdentifier: ([CodeToken]) -> Void]()
    }
    private struct Entry {
        let tokens: [CodeToken]
        let bytes: Int
        var used: UInt64
    }
    private static var pending = [Key: Job]()
    private static var cache = [Key: Entry]()
    private static var clock: UInt64 = 0
    static let limit = RenderLimits.syntax
    private(set) static var cost = 0
    static var count: Int { cache.count }
    static func clear() {
        cache.removeAll()
        cost = 0
    }
    private static func remember(_ tokens: [CodeToken], for key: Key) {
        let bytes = tokens.capacity * MemoryLayout<CodeToken>.stride
        guard bytes <= limit, !RunView.poolSuspended else { return }
        while cache.count >= 96 || cost + bytes > limit {
            guard let oldest = cache.min(by: { $0.value.used < $1.value.used }) else { return }
            cache.removeValue(forKey: oldest.key)
            cost -= oldest.value.bytes
        }
        clock &+= 1
        cache[key] = Entry(tokens: tokens, bytes: bytes, used: clock)
        cost += bytes
    }

    static func highlight(
        _ doc: Snapshot, block: Int, language: CodeLanguage,
        done: @escaping ([CodeToken]) -> Void
    ) -> Request {
        precondition(Thread.isMainThread)
        let key = Key(revision: doc.revision, block: block)
        let request = Request()
        if let tokens = cache[key]?.tokens {
            clock &+= 1
            cache[key]?.used = clock
            DispatchQueue.main.async { [weak request] in
                if request?.cancelled == false { done(tokens) }
            }
            return request
        }
        let job = pending[key] ?? Job()
        let id = ObjectIdentifier(request)
        job.callbacks[id] = done
        request.cancelBlock = { [weak job] in
            guard let job, pending[key] === job else { return }
            job.callbacks[id] = nil
            if job.callbacks.isEmpty {
                pending[key] = nil
                job.work.cancel()
            }
        }
        if pending[key] != nil { return request }
        pending[key] = job
        let range = doc.blocks[block].range
        let body = doc.body
        job.work.addExecutionBlock { [weak job] in
            guard let job, !job.work.isCancelled else { return }
            var lexer = CodeLexer(language, body: body, range: range)
            guard let tokens = lexer.scan(cancelled: { job.work.isCancelled }) else { return }
            #if LEAF_BENCH
                if let hook = beforeDelivery { hook(body.substring(with: range)) }
            #endif
            guard !job.work.isCancelled else { return }
            DispatchQueue.main.async {
                guard pending[key] === job, !job.work.isCancelled else { return }
                pending[key] = nil
                remember(tokens, for: key)
                for action in job.callbacks.values { action(tokens) }
            }
        }
        queue.submit(job.work)
        return request
    }
}
