import Foundation

/// UI-owned operations enter the system queue only when a worker is free.
/// The owner keeps the request alive (a window, visible run or resource
/// subscription). Replacing a request releases its captured document even if
/// every worker is still occupied. All admission and bookkeeping is on main.
public final class WorkLane {
    /// The timer and explicit confirmation race on the main queue. Only the
    /// first submission can enqueue the operation, even while the lane is full.
    public final class Delayed {
        private weak var operation: BlockOperation?
        private let lane: WorkLane

        fileprivate init(_ operation: BlockOperation, lane: WorkLane) {
            self.operation = operation
            self.lane = lane
        }

        public func submitNow() {
            precondition(Thread.isMainThread)
            guard let op = operation else { return }
            operation = nil
            if !op.isCancelled { lane.submit(op) }
        }
    }

    public func schedule(_ operation: BlockOperation, after delay: TimeInterval) -> Delayed {
        precondition(Thread.isMainThread)
        let pending = Delayed(operation, lane: self)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { pending.submitNow() }
        return pending
    }

    private struct Request {
        weak var operation: BlockOperation?
        let onAdmission: (() -> Void)?
        var live: Bool { operation?.isCancelled == false }
    }
    private let queue = OperationQueue()
    private let limit: Int
    private var running = 0
    private var pending = [Request]()

    public init(limit: Int, qos: QualityOfService = .userInitiated) {
        precondition(limit > 0)
        self.limit = limit
        queue.maxConcurrentOperationCount = limit
        queue.qualityOfService = qos
    }
    public var count: Int {
        precondition(Thread.isMainThread)
        return running + pending.count
    }
    /// Runs onAdmission on main just before enqueueing a live request.
    /// Use weak captures so a pending hook cannot keep its owner alive.
    public func submit(_ operation: BlockOperation, onAdmission: (() -> Void)? = nil) {
        precondition(Thread.isMainThread && operation.completionBlock == nil)
        pending.removeAll { !$0.live }
        guard !operation.isCancelled else { return }
        if running < limit {
            admit(operation, onAdmission)
        } else {
            pending.append(Request(operation: operation, onAdmission: onAdmission))
        }
    }
    private func admit(_ operation: BlockOperation, _ onAdmission: (() -> Void)?) {
        running += 1
        operation.completionBlock = { [weak self] in
            DispatchQueue.main.async { [weak self] in self?.advance() }
        }
        onAdmission?()
        queue.addOperation(operation)
    }
    private func advance() {
        running -= 1
        while !pending.isEmpty {
            let request = pending.removeFirst()
            guard let next = request.operation, !next.isCancelled else { continue }
            admit(next, request.onAdmission)
            break
        }
    }
}
