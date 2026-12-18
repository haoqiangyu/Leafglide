#if LEAF_BENCH
    import AppKit

    extension ReadingView {
        public static func pressureForCheck(_ event: DispatchSource.MemoryPressureEvent) {
            Resources.shared.applyPressure(event)
        }
        public static var cachedMedia: Int { Resources.shared.cachedBytes }
        public static var recycledCount: Int { RunView.pooledCount }
        public static func interceptDelivery(
            image: @escaping (URL, Bool) -> Void, highlight: @escaping (String) -> Void
        ) {
            Resources.beforeImageDelivery = image
            Syntax.beforeDelivery = highlight
        }
        public static var queuedWork: [Int] {
            [Syntax.queue.count, Resources.shared.jobs.count, Resources.shared.pendingCount]
        }
        public func copyForCheck() { copySelection() }
        public func escapeForCheck() { pressForCheck(53) }
        public func homeForCheck() { pressForCheck(115) }
        private func pressForCheck(_ key: UInt16) {
            if let event = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: window?.windowNumber ?? 0, context: nil, characters: "\u{1b}",
                charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: key)
            {
                _ = handle(event)
            }
        }
        public var mountedText: String {
            tiles.keys.sorted().compactMap { tiles[$0] }.flatMap(\.texts).map(\.string).joined()
        }
        public var hasKeywordColor: Bool {
            tiles.values.flatMap(\.texts).contains { text in
                guard text.string.hasPrefix("let finalValue"), text.original.length > 0 else { return false }
                return text.original.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor
                    == CodeRole.keyword.color(dark: style.dark)
            }
        }
    }
#endif
