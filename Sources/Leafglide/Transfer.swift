import AppKit
import ReaderCore
import ReaderRendering

/// Only one pending large copy may target the system pasteboard. The source
/// closure owns its immutable snapshot until serialization finishes.
final class Transfer {
    static let shared = Transfer()
    #if LEAF_BENCH
        let pasteboard = NSPasteboard.withUniqueName()
        var pendingCount: Int { queue.count }
        var metrics = [String: Double]()
    #else
        var pasteboard: NSPasteboard { .general }
    #endif
    private let queue = WorkLane(limit: 1)
    private weak var owner: Desk?
    private var job: BlockOperation?
    func cancel(for desk: Desk? = nil) {
        if let desk, owner !== desk { return }
        job?.cancel()
        job = nil
        let previous = owner
        owner = nil
        previous?.finishCopy()
    }
    func start(_ desk: Desk, kind: ReadingView.CopyKind = .text, _ prepare: @escaping () -> String) {
        startBytes(desk, kind: kind) { cancelled in
            let text = prepare()
            return cancelled() ? nil : Data(text.utf8)
        }
    }
    func startBytes(_ desk: Desk, kind: ReadingView.CopyKind = .text, _ prepare: @escaping (_ cancelled: () -> Bool) -> Data?) {
        cancel()
        let change = pasteboard.changeCount
        let op = BlockOperation()
        owner = desk
        job = op
        desk.copying = true
        op.addExecutionBlock { [weak self, weak desk, weak op] in
            guard let op, !op.isCancelled else { return }
            #if LEAF_BENCH
                let start = CACurrentMediaTime()
            #endif
            guard let bytes = prepare({ op.isCancelled }) else { return }
            #if LEAF_BENCH
                let prepared = CACurrentMediaTime()
                let cost = Bench.memory()
                let peak = Bench.memory(peak: true)
            #endif
            guard !op.isCancelled else { return }
            DispatchQueue.main.async { [weak self, weak desk] in
                guard let self, let desk, !op.isCancelled, self.job === op else { return }
                self.owner = nil
                self.job = nil
                if self.pasteboard.changeCount == change {
                    #if LEAF_BENCH
                        let write = CACurrentMediaTime()
                    #endif
                    self.pasteboard.clearContents()
                    let ok = self.pasteboard.setData(bytes, forType: .string)
                    #if LEAF_BENCH
                        self.metrics = [
                            "writeMs": (CACurrentMediaTime() - write) * 1000,
                            "encodeMs": (prepared - start) * 1000,
                            "prepared": cost, "encodePeak": peak,
                        ]
                    #endif
                    desk.copied(ok, kind: kind)
                } else {
                    desk.notify(L("剪贴板已更改，已取消复制", "Clipboard changed. Copy cancelled."), tone: .warning)
                }
                desk.finishCopy()
            }
        }
        queue.submit(op)
    }
}
