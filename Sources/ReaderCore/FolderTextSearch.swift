import Foundation

/// Search the same text that the reader displays. Retain only snippets and
/// offsets; a preview must validate its revision before using those offsets.
public enum FolderTextSearch {
    // Candidate only. Keep serial scans until the memory and UI budgets pass.
    #if LEAF_PARALLEL_SEARCH
        private static let defaultLanes = 2
    #else
        private static let defaultLanes = 1
    #endif

    public struct Hit {
        public let range: NSRange
        public let excerpt: FindExcerpt
    }
    public struct Group {
        public let url: URL
        public let digest: Data
        public let hits: [Hit]
    }
    public struct Batch {
        public fileprivate(set) var groups = [Group]()
        public fileprivate(set) var skipped = 0
        public fileprivate(set) var truncated = false
    }

    public struct OpenDocument {
        public let reference: Reference
        public let snapshot: Snapshot?

        public init(_ reference: Reference, snapshot: Snapshot? = nil) {
            self.reference = reference
            self.snapshot = snapshot
        }
    }

    public enum Scope {
        case folder(URL, hidden: Bool, includeTXT: Bool = false, opened: [OpenDocument] = [])
        case documents([OpenDocument])
    }

    public static func scan(
        _ root: URL, query: String, exact: Bool, hidden: Bool, preserve: Bool, language: ReaderLanguage,
        limit: Int = Tree.rowLimit, cancelled: @escaping () -> Bool, deliver: (Batch) -> Void
    ) throws {
        try scan(.folder(root, hidden: hidden), query: query, exact: exact, preserve: preserve,
                 language: language, limit: limit, cancelled: cancelled, deliver: deliver)
    }

    public static func scan(
        _ scope: Scope, query: String, exact: Bool, preserve: Bool, language: ReaderLanguage,
        limit: Int = Tree.rowLimit, cancelled: @escaping () -> Bool, deliver: (Batch) -> Void
    ) throws {
        try scan(scope, query: query, exact: exact, preserve: preserve, language: language,
                 limit: limit, lanes: defaultLanes, cancelled: cancelled, deliver: deliver)
    }

    // The caller owns enumeration, coordinated reads, cancellation and all
    // callbacks. Workers only parse and search immutable small inputs.
    private typealias Match = (Snapshot, SearchHits)
    private final class Pending: Operation, @unchecked Sendable {
        let input: Source
        let skippedBefore: Int
        let run: (Source, @escaping () -> Bool) throws -> Match?
        private let done = DispatchSemaphore(value: 0)
        private var result: Result<Match?, Error>?

        init(_ input: Source, skipped: Int, run: @escaping (Source, @escaping () -> Bool) throws -> Match?) {
            self.input = input
            skippedBefore = skipped
            self.run = run
        }
        override func main() {
            result = autoreleasepool { Result { try run(input, { self.isCancelled }) } }
            done.signal()
        }
        func value(cancelled: () -> Bool) throws -> Match? {
            while done.wait(timeout: .now() + .milliseconds(5)) == .timedOut {
                if cancelled() { throw CancellationError() }
            }
            if cancelled() { throw CancellationError() }
            return try result!.get()
        }
    }

    static func scan(
        _ scope: Scope, query: String, exact: Bool, preserve: Bool, language: ReaderLanguage,
        limit: Int = Tree.rowLimit, lanes: Int, cancelled: @escaping () -> Bool, deliver: (Batch) -> Void
    ) throws {
        guard !query.isEmpty, limit > 0 else { return }
        var batch = Batch()
        var remaining = limit
        var lastDelivery: TimeInterval = 0
        let worker = ParserService.bundledWorker
        func read(_ url: URL) throws -> Source {
            guard let source = try FileReader.readRevision(url, matching: nil, cancelled: cancelled).source else {
                throw Failure.unstable
            }
            return source
        }
        func find(_ snapshot: Snapshot, _ stop: @escaping () -> Bool) throws -> Match? {
            let matches = ReadingCoordinates(snapshot, source: false).matches(
                query: query, language: language, exactCase: exact, cancelled: stop)
            if stop() { throw CancellationError() }
            return matches.isEmpty ? nil : (snapshot, matches)
        }
        func search(_ source: Source, _ stop: @escaping () -> Bool) throws -> Match? {
            if source.prefersWorker, let worker {
                return try find(ParserService.parse(source, preserveBreaks: preserve, executable: worker,
                                                    cancelled: stop), stop)
            }
            return try find(MarkdownAdapter.parse(source, preserveBreaks: preserve, compact: true,
                                                  indexAnchors: false, cancelled: stop), stop)
        }
        func visit(_ url: URL, load: () throws -> Match?) throws -> Bool {
            do {
                guard let (snapshot, matches) = try load() else { return true }
                let coordinates = ReadingCoordinates(snapshot, source: false)
                var hits = [Hit]()
                for range in matches.prefix(remaining) {
                    if cancelled() { throw CancellationError() }
                    if let excerpt = coordinates.excerpt(for: range, language: language, query: query, exactCase: exact) {
                        hits.append(Hit(range: range, excerpt: excerpt))
                    }
                }
                if !hits.isEmpty {
                    batch.groups.append(Group(url: url, digest: snapshot.source.digest, hits: hits))
                }
                batch.truncated = matches.count > remaining
                remaining -= hits.count
                let now = ProcessInfo.processInfo.systemUptime
                if now - lastDelivery >= 0.1 && !batch.truncated {
                    deliver(batch)
                    batch = Batch()
                    lastDelivery = now
                }
                return !batch.truncated
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                batch.skipped += 1
                return true
            }
        }
        let opened: [OpenDocument]
        switch scope {
        case .documents(let documents): opened = documents
        case .folder(_, _, _, let documents): opened = documents
        }
        // A tab grants access only to its own file. Never enumerate its parent.
        for document in opened {
            if cancelled() { throw CancellationError() }
            let more = try autoreleasepool {
                try visit(document.reference.url) {
                    if let snapshot = document.snapshot { return try find(snapshot, cancelled) }
                    var ref = document.reference
                    let lease = ref.access()
                    return try withExtendedLifetime(lease) { try search(read(ref.url), cancelled) }
                }
            }
            if !more { break }
        }
        scanFolder: if case .folder(let root, let hidden, let includeTXT, _) = scope, !batch.truncated {
            let seen = Set(opened.map { Paths.displayPath($0.reference.url) })
            let width = min(4, max(1, lanes))
            if width == 1 {
                try Tree.walkDocuments(root, hidden: hidden, includeTXT: includeTXT, cancelled: cancelled, skipped: { batch.skipped += 1 }) { url in
                    if seen.contains(Paths.displayPath(url)) { return true }
                    return try visit(url) { try search(read(url), cancelled) }
                }
                break scanFolder
            }
            let queue = OperationQueue()
            queue.qualityOfService = .utility
            queue.maxConcurrentOperationCount = width
            var pending = [Pending]()
            var skipped = 0
            defer {
                // Do not let speculative work outlive the folder access lease.
                queue.cancelAllOperations()
                queue.waitUntilAllOperationsAreFinished()
            }
            func consume() throws -> Bool {
                let job = pending.removeFirst()
                batch.skipped += job.skippedBefore
                return try visit(job.input.url) { try job.value(cancelled: cancelled) }
            }
            func drain() throws -> Bool {
                while !pending.isEmpty {
                    if try !consume() { return false }
                }
                batch.skipped += skipped
                skipped = 0
                return true
            }
            try Tree.walkDocuments(root, hidden: hidden, includeTXT: includeTXT, cancelled: cancelled, skipped: { skipped += 1 }) { url in
                if seen.contains(Paths.displayPath(url)) { return true }
                // Avoid reading a known large file while small trees are live.
                let small = (Stamp(url)?.size ?? .max) < 512 << 10
                if !small || remaining <= 1 {
                    guard try drain() else { return false }
                    return try visit(url) { try search(read(url), cancelled) }
                }
                let source: Source
                do { source = try read(url) }
                catch is CancellationError { throw CancellationError() }
                catch { skipped += 1; return true }
                // Recheck the coordinated version in case it grew since stat.
                if source.size >= 512 << 10 || source.prefersWorker {
                    guard try drain() else { return false }
                    return try visit(url) { try search(source, cancelled) }
                }
                let job = Pending(source, skipped: skipped, run: search)
                skipped = 0
                pending.append(job)
                queue.addOperation(job)
                if pending.count == width { return try consume() }
                return true
            }
            if !batch.truncated { _ = try drain() }
        }
        if cancelled() { throw CancellationError() }
        if !batch.groups.isEmpty || batch.skipped > 0 || batch.truncated { deliver(batch) }
    }
}
