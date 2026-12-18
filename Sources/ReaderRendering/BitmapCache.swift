import AppKit

// NSCache's cost limit is advisory. The reader admits only images that fit
// their budget and forgets the least recently used reference before insertion.
// Mounted tiles retain their own references until they leave the viewport.
final class BitmapCache {
    private struct Entry {
        let bitmap: Bitmap
        let cost: Int
        var used: UInt64
    }
    private let limit: Int
    private let maxCount: Int
    private var items = [String: Entry]()
    private var counter: UInt64 = 0
    private(set) var cost = 0
    var suspended = false {
        didSet { if suspended { removeAllObjects() } }
    }
    var count: Int { items.count }

    init(limit: Int, count: Int) {
        precondition(limit > 0 && count > 0)
        self.limit = limit
        maxCount = count
    }

    subscript(key: String) -> Bitmap? {
        guard let hit = items[key]?.bitmap else { return nil }
        counter &+= 1
        items[key]?.used = counter
        return hit
    }

    func insert(_ bitmap: Bitmap, key: String, bytes: Int) {
        guard !suspended else { return }
        if let old = items.removeValue(forKey: key) { cost -= old.cost }
        guard bytes > 0, bytes <= limit else { return }
        while cost > limit - bytes || items.count >= maxCount {
            guard let victim = items.min(by: { $0.value.used < $1.value.used }) else { return }
            items.removeValue(forKey: victim.key)
            cost -= victim.value.cost
        }
        counter &+= 1
        items[key] = Entry(bitmap: bitmap, cost: bytes, used: counter)
        cost += bytes
    }

    func releaseLargePreview(_ image: NSImage) {
        // Only remove the exact decoded object. A newer revision may already
        // be using the same file name, and visible views retain their images.
        guard let key = items.first(where: { $0.value.bitmap.image === image && $0.value.cost >= 8 << 20 })?.key,
            let old = items.removeValue(forKey: key) else { return }
        cost -= old.cost
    }

    func removeAllObjects() {
        items.removeAll()
        cost = 0
    }
}
