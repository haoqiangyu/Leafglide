// Benchmark only. Two independent C trees at most. No C pointer leaves its
// creating thread. The ordered write section owns the builder exclusively.
import Foundation

private final class Turn: @unchecked Sendable {
    let begin = DispatchSemaphore(value: 0)
    let finished = DispatchSemaphore(value: 0)
    var result: Result<Int?, Error>?
}

func pipeline(_ parts: [Protection.Section], _ plan: Protection, _ source: Source,
              _ breaks: Bool, _ cancelled: @escaping () -> Bool) throws -> Builder? {
    guard parts.count >= 2, plan.changes.isEmpty, plan.canReadDirectly, plan.restoredCount == 0,
        plan.plainRows.isEmpty, parts.allSatisfy({ part in
            if case .blocks = part.continuation { return part.references == nil && part.fences.isEmpty }
            return false
        }) else { return nil }
    let builder = Builder(source, plan, breaks, cancelled)
    builder.blocks.reserveCapacity(min(plan.starts.count, 32768))
    let queue = DispatchQueue(label: "experiment.next-section", qos: .userInitiated)
    for i in stride(from: 0, to: parts.count, by: 2) {
        if cancelled() { throw CancellationError() }
        let second = i + 1 < parts.count ? parts[i + 1] : nil
        let turn = Turn()
        if let second {
            queue.async {
                turn.result = Result {
                    try builder.appendDirectSection(plan.slice(second), part: second, initialCount: 0,
                                                     beforeWrite: { turn.begin.wait() })
                }
                turn.finished.signal()
            }
        }
        let first = Result {
            try builder.appendDirectSection(plan.slice(parts[i]), part: parts[i], initialCount: builder.blocks.count)
        }
        if second != nil {
            turn.begin.signal()
            turn.finished.wait()
        }
        let one = try first.get()
        let two = try turn.result?.get()
        guard one != nil, second == nil || two != nil else { return nil }
    }
    if serialTrial { phases["pipeline"] = Double(parts.count) }
    return builder
}
