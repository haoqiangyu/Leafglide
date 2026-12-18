import Foundation

/// Per-tab return positions. A suspended tab must not retain the parsed
/// document or its text. Keep at most one origin per recently followed note.
public struct FootnoteTrail {
    private var digest: Data?
    private var url: URL?
    private var recent = [(number: Int, position: Int, raw: Int, length: Int)]()

    public init() {}

    private static func note(at p: Int, in doc: Snapshot, definition: Bool) -> Int? {
        guard !doc.blocks.isEmpty, p >= 0, p < doc.body.length else { return nil }
        let spans = doc.blocks[doc.block(at: p)].visibleSpans(in: NSRange(location: p, length: 1))
        for span in spans where span.range.location == p {
            if case .footnote(let n, let d) = span.style, d == definition { return n }
        }
        return nil
    }

    /// Only relocate origins on lines that the revision scanner verified unchanged.
    /// Earlier insertions can shift both the source coordinates and note numbers.
    public mutating func rebase(from old: Source, to doc: Snapshot, using changes: RevisionChanges) {
        let new = doc.source
        guard !recent.isEmpty, url == old.url, url == new.url, digest == old.digest,
            changes.previousDigest == old.digest, changes.revision == doc.revision
        else { return }
        recent = recent.compactMap { origin in
            let row = old.lineOffsets.floorIndex(origin.raw)
            guard let mapped = changes.unchangedRow(row), new.lineOffsets.indices.contains(mapped) else { return nil }
            let raw = new.lineOffsets[mapped] + origin.raw - old.lineOffsets[row]
            let p = doc.position(sourceOffset: raw)
            guard let number = Self.note(at: p, in: doc, definition: false) else { return nil }
            return (number, p, raw, doc.body.length)
        }
        digest = new.digest
    }

    public mutating func follow(_ span: Span, in doc: Snapshot) -> Int? {
        guard case .footnote(let number, let definition) = span.style, !doc.blocks.isEmpty else { return nil }
        if digest != doc.source.digest || url != doc.source.url {
            recent.removeAll(keepingCapacity: true)
            digest = doc.source.digest
            url = doc.source.url
        }
        func matches(_ p: Int, definition: Bool) -> Bool {
            Self.note(at: p, in: doc, definition: definition) == number
        }
        guard matches(span.range.location, definition: definition) else { return nil }
        if definition, let origin = recent.last(where: { $0.number == number }) {
            // Changing soft-break preferences can move the logical character.
            let p = origin.length == doc.body.length ? origin.position : doc.position(sourceOffset: origin.raw)
            if matches(p, definition: false) { return p }
        }
        let name = definition ? "ref-\(number)" : "fn-\(number)"
        guard let p = doc.primaryTargets[":" + name] ?? doc.primaryTargets[name], matches(p, definition: !definition) else {
            return nil
        }
        if !definition {
            recent.removeAll { $0.number == number }
            if recent.count == 100 { recent.removeFirst() }
            let from = span.range.location
            recent.append((number, from, doc.sourcePosition(from), doc.body.length))
        }
        return p
    }
}
