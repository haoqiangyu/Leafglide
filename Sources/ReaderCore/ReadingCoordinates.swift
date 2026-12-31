import Foundation

extension NSString {
    /// Keep the user's selection intact. Paragraph separators picked up by
    /// dragging through a margin belong to neither end of the quoted text.
    package func markRange(_ input: NSRange, trimmingBreaks: Bool = false) -> NSRange? {
        guard input.location >= 0, (1...4096).contains(input.length),
              input.location <= length - input.length else { return nil }
        var r = rangeOfComposedCharacterSequences(for: input)
        guard r.length <= 4096,
              rangeOfCharacter(from: CharacterSet.whitespacesAndNewlines.inverted, range: r).location != NSNotFound,
              range(of: "\u{fffc}", options: .literal, range: r).location == NSNotFound else { return nil }
        if trimmingBreaks {
            let content = CharacterSet.newlines.inverted
            let start = rangeOfCharacter(from: content, range: r).location
            let end = NSMaxRange(rangeOfCharacter(from: content, options: .backwards, range: r))
            r = NSRange(location: start, length: end - start)
        }
        return r
    }
}

extension Anchor {
    /// A line diff can map the suffix of two identical paragraphs to the
    /// only survivor. Refuse that mapping if an identical neighbor vanished.
    package func lostRepeatedNeighbor(at position: Int, in doc: Snapshot) -> Bool {
        guard !doc.blocks.isEmpty else { return true }
        let i = doc.block(at: position)
        if before == fingerprint && (i == 0 || doc.blocks[i - 1].fingerprint != fingerprint) { return true }
        if after == fingerprint && (i + 1 == doc.blocks.count || doc.blocks[i + 1].fingerprint != fingerprint) { return true }
        return false
    }

    package func lostMarkRow(_ row: Int, in doc: Snapshot, changes: RevisionChanges) -> Bool {
        guard changes.previousDigest == digest,
              changes.revision == doc.source.revision || changes.revision == doc.revision else { return false }
        return changes.regions.contains { $0.before.contains(row) && $0.after.isEmpty }
    }

    package func markRow(_ row: Int, in doc: Snapshot, changes: RevisionChanges) -> Int? {
        guard changes.previousDigest == digest,
              changes.revision == doc.source.revision || changes.revision == doc.revision else { return nil }
        return changes.unchangedRow(row)
    }
    /// Use only an exact source position from the displayed revision.
    /// History labels must never trigger relocation or a source index build.
    public func sourceLine(in source: Source) -> Int? {
        guard let rawPosition, rawPosition >= 0, rawPosition <= source.size, matchesRevision(of: source) else {
            return nil
        }
        return source.lineOffsets.floorIndex(rawPosition) + 1
    }
}

extension Snapshot {
    // A reader already displaying source can do this work on its existing
    // parse lane. A first explicit switch builds on demand. Never hold the
    // lock during the scan or publish a cancelled, partial index.
    public func prepareSourceIndex(cancelled: () -> Bool) {
        guard !cancelled(), sourceIndex.withLock({ $0 == nil }),
            let index = AnchorIndex(source.text as NSString, cancelled: cancelled), !cancelled()
        else { return }
        sourceIndex.withLock { if $0 == nil { $0 = index } }
    }

    fileprivate func indexForSource(_ text: NSString) -> AnchorIndex {
        if let ready = sourceIndex.withLock({ $0 }) { return ready }
        let index = AnchorIndex(text)
        return sourceIndex.withLock { stored in
            if let stored { return stored }
            stored = index
            return index
        }
    }
}

/// Immutable for the lifetime of one displayed revision. Only the small anchor
/// travels across tabs. Layout and background search share the same UTF-16 text.
public struct ReadingCoordinates {
    let document: Snapshot
    public let source: Bool
    public let text: NSString
    private let rawIndex: AnchorIndex?

    public init(_ snapshot: Snapshot, source: Bool) {
        document = snapshot
        self.source = source
        text = source ? snapshot.source.text as NSString : snapshot.body
        rawIndex = source ? snapshot.indexForSource(text) : nil
    }

    public func anchor(at position: Int, y: Double = 0) -> Anchor? {
        guard let rawIndex else { return document.anchor(position, y: y) }
        let p = boundary(position)
        var anchor =
            document.anchor(document.position(sourceOffset: p), y: y)
            ?? Anchor(
                headings: [], fingerprint: 0, offset: 0, context: "", before: nil, after: nil,
                progress: 0, y: y)
        anchor.rawRegion = RegionalAnchor.local(text, at: p)
        if let byte = anchor.blockRegion?.position {
            anchor.rawBlockOffset = p - document.source.utf16(byte)
        }
        anchor.rawPosition = p
        anchor.rawEdges = rawIndex.edges(text, at: p, sectionStart: rawSectionStart(anchor))
        return anchor
    }

    private func rawSectionStart(_ anchor: Anchor) -> Int? {
        guard let section = document.sectionBlocks(anchor) else { return nil }
        return document.source.utf16(document.blocks[section.lowerBound].source.lowerBound)
    }

    private func boundary(_ position: Int) -> Int {
        let p = min(text.length, max(0, position))
        return p < text.length ? text.rangeOfComposedCharacterSequence(at: p).location : p
    }

    public func restore(_ anchor: Anchor?) -> Int {
        guard let rawIndex else { return document.restore(anchor) }
        if let p = anchor?.rawPosition, let edges = anchor?.rawEdges,
            let found = rawIndex.match(edges, at: p, in: text)
        {
            return boundary(found)
        }
        guard let anchor else { return 0 }
        if let region = anchor.rawRegion {
            // An unchanged block usually gives the answer directly. Verify it
            // against the raw window before paying for a wider search.
            if let offset = anchor.rawBlockOffset, (-text.length...text.length).contains(offset),
                let b = document.relocatedBlock(anchor)
            {
                let p = document.source.utf16(b.source.lowerBound) + offset
                if region.matches(text, at: p) { return boundary(p) }
            }
            if let match = region.localPosition(in: text, original: anchor.rawEdges?.length) { return boundary(match) }
        }
        if let edges = anchor.rawEdges, let p = anchor.rawPosition, let start = rawSectionStart(anchor),
            let candidate = rawIndex.matchSection(edges, at: p, start: start, in: text)
        {
            return boundary(candidate)
        }
        return document.sourcePosition(document.restore(anchor))
    }

    /// Re-map the active occurrence without walking or copying the hit list.
    public func nearestMatch(to anchor: Anchor, in hits: SearchHits) -> Int? {
        guard !hits.isEmpty else { return nil }
        return hits.nearest(to: restore(anchor))
    }
}

extension SearchHits {
    /// History already resolved the anchor for layout. Look up the same position
    /// in the current result set without another relocation or text scan.
    public func nearest(to p: Int) -> Int? {
        guard let first else { return nil }
        if p <= first.location { return 0 }
        let i = floorIndex(p) { $0.location }
        if i + 1 < count, self[i + 1].location - p < p - self[i].location { return i + 1 }
        return i
    }
}
