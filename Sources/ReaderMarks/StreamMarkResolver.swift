import Foundation
import ReaderCore

package struct StreamLocation {
    package var page: Int?
    package var resolution: MarkResolution = .missing
    private var score = 0

    package init(page: Int? = nil, resolution: MarkResolution = .missing) {
        self.page = page
        self.resolution = resolution
    }

    mutating func consider(_ hit: MarkPoint.Candidate, on index: Int) {
        guard hit.score > 0, hit.score >= score else { return }
        if hit.score > score, let range = hit.range {
            page = index
            resolution = .found(range)
        } else {
            page = nil
            resolution = .missing
        }
        score = hit.score
    }
}

package enum StreamMarkResolver {
    /// Group work by the page being read, not by the mark. A shifted
    /// boundary can move text into either neighbor. Keep just one page
    /// alive and refuse ties, including ties across page boundaries.
    package static func resolve(_ points: [MarkPoint], source: Bool, revision: String,
                                pageCount: Int, cancelled: () -> Bool = { false },
                                load: (Int) throws -> NSString) -> [StreamLocation] {
        var results = [StreamLocation](repeating: StreamLocation(), count: points.count)
        var work = [Int: [Int]]()
        for (i, point) in points.enumerated() {
            if cancelled() { return [] }
            guard let page = point.page, page >= 0 else { continue }
            if point.source != source {
                results[i].resolution = .otherMode
            } else if page > pageCount {
                continue
            } else if point.stamp == revision {
                if page < pageCount {
                    results[i].page = page
                    results[i].resolution = .found(point.range)
                }
            } else {
                for index in max(0, page - 1)..<min(pageCount, page + 2) {
                    work[index, default: []].append(i)
                }
            }
        }
        for page in work.keys.sorted() {
            if cancelled() { return [] }
            guard let ids = work[page] else { continue }
            autoreleasepool {
                guard let text = try? load(page) else {
                    for i in ids { results[i].consider(.ambiguous, on: page) }
                    return
                }
                let index = QuoteIndex(text, points: ids.map { points[$0] }, cancelled: cancelled)
                for i in ids {
                    if cancelled() { return }
                    let hit = points[i].match(in: text, index: index, cancelled: cancelled)
                    // Leave weak short matches for the global comparison.
                    if hit.score >= 2 || points[i].range.length >= 8 {
                        results[i].consider(hit, on: page)
                    }
                }
            }
        }
        return cancelled() ? [] : results
    }
}
