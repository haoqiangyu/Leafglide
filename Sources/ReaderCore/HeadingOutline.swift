import Foundation

/// A projection over shared snapshot storage. Each collapsed branch contributes
/// one interval, regardless of how many headings it hides.
public struct HeadingOutline: RandomAccessCollection {
    private struct Branch {
        let row: Int
        let parent: Int
        let end: Int
    }
    private let headings: [Heading]
    private var branches = [Branch]()
    private var filteredIndices: [Int]?
    public private(set) var matchRows = [Int]()
    private var highlights = HeadingHighlights()
    public var isFiltered: Bool { filteredIndices != nil }
    public let startIndex = 0
    public private(set) var endIndex: Int
    public var collapsedCount: Int { branches.count }

    public init(_ document: Snapshot? = nil, folded: Set<String> = []) {
        headings = document?.headings ?? []
        endIndex = headings.count
        guard let document, !folded.isEmpty, !headings.isEmpty else { return }
        // For a few folds, the snapshot already has a dictionary of heading
        // positions. Verify each hit before relying on it, including empty IDs.
        if folded.count <= 32 && headings.count > 512 {
            var parents = [Int]()
            for id in folded {
                guard let index = document.outlineIndex(id) else { break }
                parents.append(index)
            }
            if parents.count == folded.count {
                for i in parents.sorted() where i >= (branches.last?.end ?? 0) {
                    hideDescendants(of: i)
                }
                return
            }
        }
        collapse(folded)
    }

    package init(stream headings: [Heading], folded: Set<String>) {
        self.headings = headings
        endIndex = headings.count
        if !folded.isEmpty { collapse(folded) }
    }

    private mutating func collapse(_ folded: Set<String>) {
        var i = 0
        while i + 1 < headings.count {
            if headings[i + 1].level > headings[i].level && folded.contains(headings[i].id) {
                hideDescendants(of: i)
                i = branches.last!.end
            } else {
                i += 1
            }
        }
    }

    /// Build a temporary, fully expanded path to each literal title match.
    /// Keep only heading storage on the worker, even for very large documents.
    public init(filter: String, headings: [Heading], exact: Bool = false, cancelled: () -> Bool = { false }) throws {
        self.headings = headings
        endIndex = headings.count
        let result = try HeadingHighlights.resolve(filter, headings: headings, lines: nil, exact: exact, cancelled: cancelled)
        guard case .matches(let hits) = result.query else { return }
        highlights = result.highlights
        var rows = [Int]()
        var path = [Int]()
        for i in headings.indices {
            if matchRows.count == hits.count { break }
            if i.isMultiple(of: 256), cancelled() { throw CancellationError() }
            while let parent = path.last, headings[parent].level >= headings[i].level { path.removeLast() }
            if i == hits[matchRows.count] {
                for ancestor in path where ancestor > (rows.last ?? -1) { rows.append(ancestor) }
                matchRows.append(rows.count)
                rows.append(i)
            }
            path.append(i)
        }
        filteredIndices = rows
        endIndex = rows.count
    }

    public func preview(at row: Int) -> HeadingPreview? {
        guard !matchRows.isEmpty else { return nil }
        let hit = matchRows.floorIndex(row)
        guard matchRows[hit] == row else { return nil }
        return highlights.preview(row: hit, heading: self[row])
    }

    private mutating func hideDescendants(of parent: Int) {
        let level = headings[parent].level
        var end = parent + 1
        while end < headings.count && headings[end].level > level { end += 1 }
        guard end > parent + 1 else { return }
        let row = parent - (headings.count - endIndex)
        branches.append(Branch(row: row, parent: parent, end: end))
        endIndex -= end - parent - 1
    }

    public func headingIndex(at row: Int) -> Int {
        precondition(indices.contains(row))
        if let filteredIndices { return filteredIndices[row] }
        guard let first = branches.first, row > first.row else { return row }
        let previous = branches[branches.floorIndex(row - 1) { $0.row }]
        return previous.end + (row - previous.row - 1)
    }

    public subscript(row: Int) -> Heading { headings[headingIndex(at: row)] }

    /// A hidden match highlights its nearest visible ancestor.
    public func row(forHeading index: Int) -> Int? {
        guard headings.indices.contains(index) else { return nil }
        if let filteredIndices {
            guard !filteredIndices.isEmpty else { return nil }
            let row = filteredIndices.floorIndex(index)
            return filteredIndices[row] == index ? row : nil
        }
        guard let first = branches.first, index >= first.parent else { return index }
        let previous = branches[branches.floorIndex(index) { $0.parent }]
        return previous.row + Swift.max(0, index - previous.end + 1)
    }

    public func hasChildren(at row: Int) -> Bool {
        if isFiltered { return false }
        let i = headingIndex(at: row)
        return i + 1 < headings.count && headings[i + 1].level > headings[i].level
    }
}

extension Heading {
    /// One grapheme may contain a very large number of combining marks.
    public var outlineLabel: String {
        guard !title.isEmpty else { return "#" }
        guard title.utf8.count > 1024 else { return title }
        // Inspect only a bounded copy. The final grapheme may continue past
        // the copy, so discard it even when the next scalar is a joiner.
        var prefix = String(title.unicodeScalars.prefix(161))
        prefix.removeLast()
        return prefix + "…"
    }
}

extension Snapshot {
    fileprivate func outlineIndex(_ id: String) -> Int? {
        guard !headings.isEmpty, let offset = headingPosition(id) else { return nil }
        let index = headings.floorIndex(block(at: offset)) { $0.block }
        return headings[index].id == id ? index : nil
    }

    public func relocatedFolds(_ ids: Set<String>, from previous: Snapshot, using changes: RevisionChanges?) -> Set<String> {
        guard !ids.isEmpty, !headings.isEmpty else { return [] }
        if previous.source.digest == source.digest { return ids }
        guard let changes else { return [] }
        var result = Set<String>()
        for id in ids {
            guard let old = previous.outlineIndex(id), let i = relocatedHeading(old, from: previous, using: changes),
                i + 1 < headings.count, headings[i + 1].level > headings[i].level else { continue }
            result.insert(headings[i].id)
        }
        return result
    }


    /// Heading IDs of duplicate titles change when an earlier copy is added.
    /// Prefer a verified unchanged source line. No document or title is retained.
    public func relocatedHeading(_ index: Int, from previous: Snapshot, using changes: RevisionChanges?) -> Int? {
        guard previous.headings.indices.contains(index), !headings.isEmpty else { return nil }
        let old = previous.headings[index]
        let block = previous.blocks[old.block]
        let start = block.source.lowerBound
        let target: Int
        if previous.source.digest == source.digest {
            target = start
        } else {
            guard previous.source.url == source.url, let changes, changes.previousDigest == previous.source.digest,
                changes.revision == revision else { return nil }
            let row = previous.source.lineBytes.floorIndex(start)
            guard let mapped = changes.unchangedRow(row), source.lineBytes.indices.contains(mapped) else { return nil }
            target = source.lineBytes[mapped] + (start - previous.source.lineBytes[row])
        }
        let match = headings.floorIndex(target) { blocks[$0.block].source.lowerBound }
        let found = blocks[headings[match].block]
        guard found.source.lowerBound == target, found.fingerprint == block.fingerprint,
            headings[match].level == old.level else { return nil }
        return match
    }
}
