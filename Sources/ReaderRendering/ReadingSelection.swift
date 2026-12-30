import AppKit
import ReaderCore

/// Kept in memory only. No selected text, layout or file handle is retained.
public struct ReadingSelection {
    fileprivate let url: URL
    fileprivate let digest: Data
    fileprivate let source: Bool
    fileprivate let preserve: Bool
    fileprivate let length: Int
    fileprivate let base: Int
    fileprivate let focus: Int
    fileprivate let cell: NSRange?

    // Call only for an explicit relocation of the document. Restoration
    // still validates the content digest, text coordinates and read mode.
    public func relocated(from previous: URL, to destination: URL) -> ReadingSelection? {
        guard url == previous else { return nil }
        return ReadingSelection(url: destination, digest: digest, source: source, preserve: preserve,
                                length: length, base: base, focus: focus, cell: cell)
    }

    /// Only carry a selection across verified, unchanged lines. In particular,
    /// never guess between two occurrences of the same selected word.
    public func moved(from old: Snapshot, to next: Snapshot, changes: RevisionChanges) -> Self? {
        guard belongs(to: old), url == next.source.url, changes.compares(old.source, next.source), cell == nil,
            base != focus, abs(base - focus) <= 65536 else { return nil }
        let left = min(base, focus), right = max(base, focus) - 1
        let start = source ? left : old.sourcePosition(left)
        let end = source ? right : old.sourcePosition(right)
        let lines = old.source.lineOffsets, newLines = next.source.lineOffsets
        let first = lines.floorIndex(start), last = lines.floorIndex(end)
        guard first <= last, let target = changes.unchangedRow(first), newLines.indices.contains(target),
            changes.unchangedRow(last) == target + last - first,
            !changes.regions.contains(where: { $0.before.lowerBound > first && $0.before.lowerBound <= last })
        else { return nil }
        let shift = newLines[target] - lines[first]
        let a = source ? left + shift : next.position(sourceOffset: start + shift)
        let b = source ? right + shift : next.position(sourceOffset: end + shift)
        let text = source ? next.source.text as NSString : next.body
        let r = NSRange(location: left, length: right - left + 1)
        let moved = NSRange(location: a, length: b - a + 1)
        guard ReadingView.identical(source ? old.source.text as NSString : old.body, r, text, moved),
            source || old.copy(r).utf8.elementsEqual(next.copy(moved).utf8) else { return nil }
        return Self(url: url, digest: next.source.digest, source: source, preserve: preserve,
                    length: text.length, base: base < focus ? a : b + 1, focus: base < focus ? b + 1 : a, cell: nil)
    }

    public func belongs(to doc: Snapshot) -> Bool {
        doc.source.url == url && doc.source.digest == digest
    }
}

extension ReadingView {
    // The previous view owns this text until the synchronous mode change
    // finishes. No substring or offscreen layout is needed for comparison.
    struct ModeSelection {
        let range: NSRange
        let text: NSString
        let original: NSRange
        let reversed: Bool
    }

    func modeSelection() -> ModeSelection? {
        let range = selection
        guard !interacting, range.length > 0, let doc, let coordinates,
            NSMaxRange(range) <= coordinates.text.length
        else { return nil }
        func convert(_ p: Int, raw: Bool) -> Int {
            raw ? doc.position(sourceOffset: p) : doc.sourcePosition(p)
        }
        let last = NSMaxRange(range) - 1
        let start = convert(range.location, raw: coordinates.source)
        let end = convert(last, raw: coordinates.source)
        guard end - start + 1 == range.length,
            convert(start, raw: !coordinates.source) == range.location,
            convert(end, raw: !coordinates.source) == last
        else { return nil }
        return ModeSelection(
            range: NSRange(location: start, length: range.length),
            text: coordinates.text, original: range, reversed: focus < base)
    }

    // Compare the exact UTF-16 units. Canonically equivalent strings can
    // still have different clipboard bytes. Use a fixed-size pair of pages
    // for bridged strings with no direct UTF-16 storage.
    static func identical(_ lhs: NSString, _ a: NSRange, _ rhs: NSString, _ b: NSRange) -> Bool {
        guard a.length == b.length, a.length > 0, a.location >= 0, b.location >= 0,
            a.location <= lhs.length - a.length, b.location <= rhs.length - b.length else { return false }
        if let l = CFStringGetCharactersPtr(lhs), let r = CFStringGetCharactersPtr(rhs) {
            return withExtendedLifetime((lhs, rhs)) {
                memcmp(l + a.location, r + b.location, a.length * 2) == 0
            }
        }
        let page = min(a.length, 4096)
        return withUnsafeTemporaryAllocation(of: unichar.self, capacity: page * 2) { storage in
            let l = storage.baseAddress!, r = l + page
            var i = 0
            while i < a.length {
                let n = min(page, a.length - i)
                lhs.getCharacters(l, range: NSRange(location: a.location + i, length: n))
                rhs.getCharacters(r, range: NSRange(location: b.location + i, length: n))
                if memcmp(l, r, n * 2) != 0 { return false }
                i += n
            }
            return true
        }
    }

    func restoreModeSelection(_ saved: ModeSelection) {
        let r = saved.range
        guard let coordinates, let doc, NSMaxRange(r) <= coordinates.text.length,
            coordinates.text.rangeOfComposedCharacterSequences(for: r) == r,
            Self.identical(saved.text, saved.original, coordinates.text, r)
        else { return }
        if !coordinates.source, !doc.blocks.isEmpty,
            case .table(let grid) = doc.blocks[doc.block(at: r.location)].kind
        {
            let rows = grid.rows
            guard !rows.isEmpty else { return }
            let row = rows.indices.floorIndex(r.location) { rows.bounds(of: $0)?.location ?? 0 }
            guard let within = rows[row].first(where: { NSIntersectionRange($0, r) == r }) else { return }
            cell = within
        }
        base = saved.reversed ? NSMaxRange(r) : r.location
        focus = saved.reversed ? r.location : NSMaxRange(r)
        changedSelection()
    }

    // Never materialize a whole selection or lay out a distant endpoint.
    // The last selected UTF-16 unit belongs to the preceding line when
    // the insertion point is already on the next one.
    func visibleSelectionEdge() -> NSRect? {
        let range = selection
        guard range.length > 0, !interacting, !model.pieces.isEmpty else { return nil }
        for p in [NSMaxRange(range) - 1, range.location] {
            guard let tile = tiles[model.index(p)],
                let run = tile.texts.first(where: { NSLocationInRange(p, $0.range) })
            else { continue }
            let rect = run.convert(run.rect(at: p), to: page)
            guard viewport.intersects(rect),
                tile.slide.map({ $0.convert($0.bounds, to: page).intersects(rect) }) ?? true
            else { continue }
            return rect
        }
        return nil
    }

    public var selectionNearBottom: Bool {
        guard let edge = visibleSelectionEdge() else { return false }
        return edge.maxY > viewport.maxY - min(100, viewport.height / 2)
    }

    public func revealSelection() {
        guard !interacting, selection.length > 0 else { return }
        jump(to: selection.location, flash: false)
    }

    public func savedSelection(preserve: Bool) -> ReadingSelection? {
        guard !interacting, selection.length > 0, let doc, let coordinates else { return nil }
        return ReadingSelection(
            url: doc.source.url, digest: doc.source.digest, source: coordinates.source,
            preserve: preserve, length: coordinates.text.length, base: base, focus: focus, cell: cell)
    }

    @discardableResult
    public func restoreSelection(
        _ saved: ReadingSelection, preserve: Bool, reveal: Bool = false, allowParking: Bool = false
    ) -> Bool {
        guard !interacting, let doc, let coordinates, saved.belongs(to: doc),
            saved.source || saved.preserve == preserve,
            (0...saved.length).contains(saved.base), (0...saved.length).contains(saved.focus)
        else { return false }
        if saved.source != coordinates.source {
            guard allowParking, selection.length == 0 else { return false }
            parkedSelection = saved
            return true
        }
        guard saved.length == coordinates.text.length else { return false }
        base = saved.base
        focus = saved.focus
        cell = saved.cell
        if reveal { jump(to: selection.location, flash: false) }
        changedSelection()
        return true
    }
}
