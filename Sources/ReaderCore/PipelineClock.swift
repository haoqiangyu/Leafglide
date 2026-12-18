#if LEAF_BENCH
    import Foundation
    // Single-document, serial measurement only. Never records paths or text.
    public enum PipelineClock {
        private static let lock = NSLock()
        private static var times: [String: Double]?
        private static var origin: UInt64 = 0
        public static func begin() {
            lock.lock()
            defer { lock.unlock() }
            times = [:]
            origin = DispatchTime.now().uptimeNanoseconds
        }
        public static func mark(_ stage: String) {
            lock.lock()
            defer { lock.unlock() }
            times?[stage] = Double(DispatchTime.now().uptimeNanoseconds - origin) / 1e6
        }
        public static func end() -> [String: Double] {
            lock.lock()
            defer { lock.unlock() }
            defer { times = nil }
            return times ?? [:]
        }
    }
#endif
