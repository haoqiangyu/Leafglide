#if LEAF_BENCH
    import AppKit

    // Only enabled by the fixed C12 fixture driver. No document paths or source are retained.
    public enum MediaProbe {
        public static var stallNext = false
        public static var delayNext = false
        public static var coreOnly = false
        static var enabled = false
        private static var queued = [UUID: Double]()
        private static var started = [UUID: Double]()
        private static var cold = Set<UUID>()
        private static var cancelled = Set<UUID>()
        private static var rows = [[String: Any]]()
        public static func begin() {
            precondition(queued.isEmpty && started.isEmpty)
            enabled = true
            rows.removeAll()
        }
        static func submit(_ id: UUID) {
            if enabled { queued[id] = CACurrentMediaTime() }
        }
        static func start(_ id: UUID, isCold: Bool) {
            guard enabled else { return }
            precondition(started.isEmpty)
            started[id] = CACurrentMediaTime()
            if isCold { cold.insert(id) }
        }
        static func discard(_ id: UUID) {
            guard enabled, queued[id] != nil else { return }
            cancelled.insert(id)
            if started[id] == nil { finish(id, success: false) }
        }
        private static var scripted = [UUID: Double]()
        private static var durations = [UUID: Int]()
        static func rendered(_ id: UUID, duration: Int) {
            if enabled { durations[id] = duration }
            if enabled { scripted[id] = CACurrentMediaTime() }
        }
        static func finish(_ id: UUID, success: Bool) {
            guard enabled, let start = queued.removeValue(forKey: id) else { return }
            let now = CACurrentMediaTime()
            let active = started.removeValue(forKey: id)
            let submitted = scripted.removeValue(forKey: id)
            rows.append([
                "jsMs": durations.removeValue(forKey: id) ?? -1,
                "snapshotMs": (now - (submitted ?? now)) * 1000,
                "queueMs": ((active ?? now) - start) * 1000,
                "workMs": (now - (active ?? now)) * 1000,
                "success": success, "started": active != nil, "cold": cold.remove(id) != nil,
                "cancelled": cancelled.remove(id) != nil,
            ])
        }
        public static var jobs: [[String: Any]] { rows }
        public static var serviceLive: Bool { Mermaid.graphServiceLive }
        public static var isBusy: Bool { !queued.isEmpty }
    }
    extension ReadingView {
        public func retryVisibleDiagram() -> Bool {
            for tile in tiles.values {
                for box in tile.subviews {
                    for case let button as ReadingAction in box.subviews where button.isEnabled
                    {
                        if button.title.contains("重试") || button.title.contains("Retry") {
                            return button.accessibilityPerformPress()
                        }
                    }
                }
            }
            return false
        }
        public var figureWidth: CGFloat { model.width }
        public static var cachedPixelsBytes: Int { Resources.shared.pictures.cost }
        public func figureVisible(_ index: Int) -> Bool {
            tiles.values.contains { tile in
                tile.piece.block == index
                    && tile.subviews.contains { view in
                        view is PictureControl
                            && view.convert(view.bounds, to: page).intersects(viewport)
                    }
            }
        }
        public var inlineCounts: (Int, Int, Int) {
            let slots = tiles.values.map(\.extraCount)
            let images = tiles.values.reduce(0) { total, tile in
                total + tile.subviews.filter { $0 is PictureControl }.count
            }
            return (slots.reduce(0, +), slots.max() ?? 0, images)
        }
        public var mountedFigures: [Int: NSImage] {
            var mounted = [Int: NSImage]()
            for tile in tiles.values {
                let block = tile.piece.block
                for case let button as PictureControl in tile.subviews {
                    mounted[block] = button.image
                }
                for run in tile.texts {
                    run.original.enumerateAttribute(
                        .attachment, in: NSRange(location: 0, length: run.original.length)
                    ) {
                        value, _, _ in
                        if let image = (value as? NSTextAttachment)?.image { mounted[block] = image }
                    }
                }
            }
            return mounted
        }
        public var visibleMedia: [Int] {
            tiles.values.filter { tile in
                guard tile.piece.block >= 0 && tile.frame.intersects(viewport) else { return false }
                switch doc.blocks[tile.piece.block].kind {
                case .diagram, .formula: return true
                default: return false
                }
            }.map { $0.piece.block }.sorted()
        }
    }
#endif
