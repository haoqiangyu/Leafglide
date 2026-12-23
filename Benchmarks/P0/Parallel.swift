// Benchmark only. One document per process. The foreground app never
// multiplies folder search concurrency by section concurrency.
import Foundation

private final class SectionJob: Operation, @unchecked Sendable {
    let part: Protection.Section
    let source: Source
    let plan: Protection
    let breaks: Bool
    let signal = DispatchSemaphore(value: 0)
    var result: Result<Builder?, Error>?

    init(_ part: Protection.Section, _ plan: Protection, _ source: Source, _ breaks: Bool) {
        self.part = part
        self.plan = plan
        self.source = source
        self.breaks = breaks
    }
    override func main() {
        defer { signal.signal() }
        result = Result {
            let slice = plan.slice(part)
            let partial = Builder(source, slice, breaks) { [weak self] in self?.isCancelled ?? true }
            guard try partial.appendDirectSection(slice, part: part, initialCount: 0) != nil,
                partial.objects.isEmpty, partial.imageFallbacks.isEmpty, partial.headings.isEmpty,
                partial.blocks.allSatisfy({ if case .paragraph = $0.kind { return true }; return false })
            else { return nil }
            return partial
        }
    }
}

func parallelSections(_ parts: [Protection.Section], _ plan: Protection, _ source: Source,
                      _ breaks: Bool, _ width: Int, _ cancelled: @escaping () -> Bool) throws -> Builder? {
    guard parts.count > 1, plan.changes.isEmpty, plan.canReadDirectly, plan.restoredCount == 0,
          plan.plainRows.isEmpty, parts.allSatisfy({ part in
              if case .blocks = part.continuation { return part.references == nil && part.fences.isEmpty }
              return false
          }) else { return nil }
    let queue = OperationQueue()
    queue.maxConcurrentOperationCount = width
    let output = Builder(source, plan, breaks, cancelled)
    output.blocks.reserveCapacity(min(plan.starts.count, 32768))
    defer { queue.cancelAllOperations(); queue.waitUntilAllOperationsAreFinished() }
    var pending = [SectionJob]()
    var mergeMs = 0.0
    for i in 0..<(parts.count + width - 1) {
        if cancelled() { throw CancellationError() }
        if i < parts.count {
            let job = SectionJob(parts[i], plan, source, breaks)
            pending.append(job)
            queue.addOperation(job)
        }
        if pending.count < width && i < parts.count { continue }
        let job = pending.removeFirst()
        while job.signal.wait(timeout: .now() + .milliseconds(2)) == .timedOut {
            if cancelled() { throw CancellationError() }
        }
        guard let result = job.result, let partial = try result.get() else { return nil }
        let start = tick()
        guard output.blocks.count + partial.blocks.count <= output.blockLimit else { throw Failure.complexity }
        if !output.blocks.isEmpty && !output.body.hasSuffix("\n") { output.add("\n") }
        let offset = output.count
        func shifted(_ range: NSRange) -> NSRange { NSRange(location: range.location + offset, length: range.length) }
        output.add(partial.body)
        for block in partial.blocks {
            if cancelled() { throw CancellationError() }
            output.blocks.append(Block(range: shifted(block.range), source: block.source, kind: block.kind,
                spans: block.spans.map { Span(range: shifted($0.range), style: $0.style) }, folds: block.folds,
                mappings: block.mappings.map { Mapping(bytes: $0.bytes, logical: shifted($0.logical), replay: $0.needsReplay) },
                fingerprint: block.fingerprint, spanGroups: block.spanGroups.map(shifted)))
        }
        mergeMs += ms(start)
    }
    if serialTrial { phases["merge"] = mergeMs }
    return output
}
