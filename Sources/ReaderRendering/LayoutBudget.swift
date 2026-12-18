// Estimated retention for shared caches. Mounted content, in-flight work,
// and private framework allocations are measured separately in process tests.
enum RenderLimits {
    static let total = 128 << 20
    static let pictures = 64 << 20
    static let diagrams = 32 << 20
    static let formulas = 16 << 20
    static let syntax = 2 << 20
    static let metadata = 1 << 20
    static let recycledViews = 128
    static let recycled = recycledViews * (32 << 10)
    static let layout = total - pictures - diagrams - formulas - syntax - metadata - recycled
}

// The reader owns the actual objects. This LRU holds no document or view
// alive. Geometry is reserved by bounded group, pixels by actual dimensions.
@MainActor final class LayoutBudget {
    static let shared = LayoutBudget()
    enum Part: CaseIterable {
        case ink, highlights, rows, columns, header
        var base: Int {
            switch self {
            case .ink: return 256 << 10    // two attributed samples and hint rectangles
            case .highlights: return 320 << 10  // 8192 ranges or rectangles plus keys
            case .rows: return 96 << 10   // 512 rows
            case .columns: return 32 << 10
            case .header: return 768 << 10  // one detached tile, at most 24 cells
            }
        }
    }

    private struct Entry {
        weak var reader: ReadingView?
        let part: Part
        let bytes: Int
    }
    private var entries = [Entry]()
    private var reserved = 0

    private func remove(_ i: Int) -> Entry {
        let item = entries.remove(at: i)
        reserved -= item.bytes
        return item
    }
    private func prune() {
        for i in entries.indices.reversed() where entries[i].reader == nil { _ = remove(i) }
    }
    var cost: Int {
        prune()
        return reserved
    }
    func release(_ reader: ReadingView, _ part: Part) {
        if let index = entries.lastIndex(where: { $0.part == part && $0.reader === reader }) {
            _ = remove(index)
        }
    }
    func reserve(_ reader: ReadingView, _ part: Part, extra: Int = 0) -> Bool {
        guard !RunView.poolSuspended, extra >= 0, extra <= RenderLimits.layout - part.base else { return false }
        let bytes = part.base + extra
        if let last = entries.last, last.part == part, last.reader === reader, last.bytes == bytes {
            return true
        }
        release(reader, part)
        if reserved + bytes > RenderLimits.layout { prune() }
        while reserved + bytes > RenderLimits.layout {
            let oldest = remove(0)
            oldest.reader?.discardCache(oldest.part)
        }
        entries.append(Entry(reader: reader, part: part, bytes: bytes))
        reserved += bytes
        return true
    }
}
