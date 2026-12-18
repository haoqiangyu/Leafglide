import Foundation

// Main-thread ownership. Small tabs use immutable models. Large tabs can
// retain a compact packet instead, sharing the same three-entry LRU.
public final class SnapshotCache {
    public static let shared = SnapshotCache()
    public static let capacity = 3
    private static let budget = 48 << 20
    private static let reserved = PackedSnapshot.compressedLimit + PackedSnapshot.indexLimit
    private enum Content {
        case model(Snapshot)
        case packet(PackedSnapshot, revision: UUID)
        case recovery(Source.RecoveryText, tab: UUID)
    }
    private struct Item {
        let url: URL, preserve: Bool?, cost: Int, content: Content
    }
    private var items = [Item]()
    private lazy var pressure = DispatchSource.makeMemoryPressureSource(
        eventMask: [.normal, .warning, .critical], queue: .main)
    init(observeSystemPressure: Bool = true) {
        // Tests that inject a fixed sequence of pressure events must not
        // mix in notifications from the machine running the test.
        guard observeSystemPressure else { return }
        pressure.setEventHandler { [weak self] in
            guard let self else { return }
            self.applyPressure(self.pressure.data)
        }
        pressure.resume()
    }
    private var suspended = false
    func applyPressure(_ event: DispatchSource.MemoryPressureEvent) {
        suspended = !event.intersection([.warning, .critical]).isEmpty
        if suspended {
            clear()
            DispatchQueue.global(qos: .utility).async { _ = malloc_zone_pressure_relief(nil, 0) }
        }
    }
    #if LEAF_BENCH
        public func pressureForCheck(_ event: DispatchSource.MemoryPressureEvent) { applyPressure(event) }
    #endif
    public var count: Int { items.count }
    public var totalCost: Int { items.reduce(0) { $0 + $1.cost } }
    private final class Packing {
        let url: URL
        let operation = Progress(totalUnitCount: 1)
        let text: Source.RecoveryText
        init(_ source: Source) {
            url = source.url
            text = Source.RecoveryText(source)
        }
    }
    private var pending: Packing?
    var packing: Bool { pending != nil }
    // Never inflate a second packet while the outgoing model and its
    // encoding scratch space are still live. UI callers only enqueue work.
    static let codec = DispatchQueue(
        label: "app.leafglide.snapshot", qos: .userInitiated, autoreleaseFrequency: .workItem)
    private func removeModel(_ url: URL) {
        if pending?.url == url { pending?.operation.cancel() }
        items.removeAll { $0.url == url && $0.preserve != nil }
    }
    public func remove(_ url: URL, for tab: UUID? = nil) {
        removeModel(url)
        if let tab {
            removeRecovery(for: tab)
        } else {
            items.removeAll { $0.url == url }
        }
    }
    public func clear() {
        pending?.operation.cancel()
        items.removeAll()
    }
    private func insert(_ item: Item) {
        items.append(item)
        let busy = pending != nil
        while items.count > Self.capacity - (busy ? 1 : 0) || totalCost > Self.budget - (busy ? Self.reserved : 0)
        { items.removeFirst() }
    }

    // For an already unreadable document keep just the last validated
    // UTF-8. Never hand those bytes to a new open at the same path.
    public func retainUnreadable(_ source: Source, for tab: UUID) {
        guard !suspended else { return }
        removeRecovery(for: tab)
        removeModel(source.url)
        let cost = source.size + 4096
        insert(Item(url: source.url, preserve: nil, cost: cost, content: .recovery(Source.RecoveryText(source), tab: tab)))
    }
    public func recoverySource(_ url: URL, for tab: UUID) -> Source.RecoveryText? {
        for item in items where item.url == url {
            if case .recovery(let source, let owner) = item.content, owner == tab { return source }
        }
        return nil
    }
    public func removeRecovery(for tab: UUID) {
        items.removeAll {
            if case .recovery(_, let owner) = $0.content { return owner == tab }
            return false
        }
    }

    public func store(_ doc: Snapshot, preserve: Bool, allowPacking: Bool = true) {
        let url = doc.source.url
        guard !suspended else { return }
        if let index = items.firstIndex(where: { $0.url == url && $0.preserve == preserve }),
            case .packet(let packet, _) = items[index].content, packet.digest == doc.source.digest
        {
            // A normal disk hit gives the document a fresh revision. Move
            // eligibility to that revision without recompressing identical bytes.
            items.remove(at: index)
            items.append(Item(url: url, preserve: preserve, cost: packet.cost,
                              content: .packet(packet, revision: doc.revision)))
            return
        }
        removeModel(url)
        guard let cost = doc.inactiveCost else {
            if allowPacking { pack(doc, preserve: preserve) }
            return
        }
        insert(Item(url: url, preserve: preserve, cost: cost, content: .model(doc)))
    }

    // One outgoing model in flight at most. Rapid switches skip this optional
    // work instead of queueing documents. A cancellation fences publication
    // even after a later return to normal memory pressure.
    private func pack(_ doc: Snapshot, preserve: Bool) {
        guard pending == nil, doc.source.size <= 12 << 20,
            doc.body.length * 2 + doc.blocks.count * 64 < PackedSnapshot.packetLimit
        else { return }
        // Reserve a slot before dispatch, including while a fourth tab
        // is being packed. Never queue more than one model outside the LRU.
        while items.count >= Self.capacity || totalCost > Self.budget - Self.reserved { items.removeFirst() }
        let job = Packing(doc.source)
        pending = job
        Self.codec.async { [weak self] in
            let packet = PackedSnapshot(doc, cancelled: { job.operation.isCancelled })
            DispatchQueue.main.async { [weak self] in
                guard let self, self.pending === job else { return }
                self.pending = nil
                guard let packet, !job.operation.isCancelled, !self.suspended else { return }
                self.insert(Item(url: job.url, preserve: preserve, cost: packet.cost,
                                 content: .packet(packet, revision: job.text.revision)))
            }
        }
    }
    public func take(_ url: URL, preserve: Bool) -> Snapshot? {
        guard let i = items.firstIndex(where: { $0.url == url && $0.preserve == preserve }),
            case .model(let doc) = items[i].content
        else { return nil }
        items.remove(at: i)
        return doc
    }
    // While the model is being packed, lend its immutable source only to
    // the exact revision which just left the screen. Do not wait on the UI.
    public func packingText(_ url: URL, revision: UUID) -> Source.RecoveryText? {
        guard let pending, !pending.operation.isCancelled, pending.url == url,
            pending.text.revision == revision else { return nil }
        return pending.text
    }
    public struct RecoveryPacket {
        fileprivate let packet: PackedSnapshot
        fileprivate let url: URL
        public func restore(cancelled: () -> Bool) -> Snapshot? {
            packet.recover(url, cancelled: cancelled)
        }
    }
    public func recoveryPacket(_ url: URL, preserve: Bool, revision: UUID) -> RecoveryPacket? {
        for item in items where item.url == url && item.preserve == preserve {
            if case .packet(let packet, let owner) = item.content, owner == revision, packet.recoveryCost > 0 {
                return RecoveryPacket(packet: packet, url: url)
            }
        }
        return nil
    }
    // Peek at admission. Reusing a packet avoids repacking every time two
    // large tabs alternate. It still counts against both cache limits.
    public func packed(_ url: URL, preserve: Bool) -> PackedSnapshot? {
        guard let i = items.firstIndex(where: { $0.url == url && $0.preserve == preserve }),
            case .packet(let value, _) = items[i].content
        else { return nil }
        items.append(items.remove(at: i))
        return value
    }
}
