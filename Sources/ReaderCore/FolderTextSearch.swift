import Foundation

/// Search the same text that the reader displays. Retain only snippets and
/// offsets; a preview must validate its revision before using those offsets.
public enum FolderTextSearch {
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
        case folder(URL, hidden: Bool)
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
        guard !query.isEmpty, limit > 0 else { return }
        var batch = Batch()
        var remaining = limit
        var lastDelivery: TimeInterval = 0
        let worker = ParserService.bundledWorker
        func parse(_ url: URL) throws -> Snapshot {
            guard let source = try FileReader.readRevision(url, matching: nil, cancelled: cancelled).source else {
                throw Failure.unstable
            }
            if source.prefersWorker, let worker {
                return try ParserService.parse(source, preserveBreaks: preserve, executable: worker, cancelled: cancelled)
            }
            return try MarkdownAdapter.parse(
                source, preserveBreaks: preserve, compact: true, indexAnchors: false, cancelled: cancelled)
        }
        func visit(_ url: URL, load: () throws -> Snapshot) throws -> Bool {
            do {
                let snapshot = try load()
                let coordinates = ReadingCoordinates(snapshot, source: false)
                let matches = coordinates.matches(
                    query: query, language: language, exactCase: exact, cancelled: cancelled)
                if cancelled() { throw CancellationError() }
                guard !matches.isEmpty else { return true }
                var hits = [Hit]()
                for range in matches.prefix(remaining) {
                    if cancelled() { throw CancellationError() }
                    if let excerpt = coordinates.excerpt(for: range, language: language) {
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
        switch scope {
        case .folder(let root, let hidden):
            try Tree.walkDocuments(root, hidden: hidden, cancelled: cancelled, skipped: { batch.skipped += 1 }) { url in
                try visit(url) { try parse(url) }
            }
        case .documents(let documents):
            // A tab grants access only to its own file. Never enumerate its parent.
            for document in documents {
                if cancelled() { throw CancellationError() }
                let more = try autoreleasepool {
                    try visit(document.reference.url) {
                        if let snapshot = document.snapshot { return snapshot }
                        var ref = document.reference
                        let lease = ref.access()
                        return try withExtendedLifetime(lease) { try parse(ref.url) }
                    }
                }
                if !more { break }
            }
        }
        if cancelled() { throw CancellationError() }
        if !batch.groups.isEmpty || batch.skipped > 0 || batch.truncated { deliver(batch) }
    }
}
