import Foundation

extension ReadingCoordinates {
    /// Search a temporary reading transcript. Keep layout, anchors and selections in
    /// the original UTF-16 coordinate space, including one slot per inline formula.
    public func matches(
        query: String, chinese: Bool, exactCase: Bool = false,
        first: ((NSRange) -> Void)? = nil, cancelled: () -> Bool = { false }
    ) -> SearchHits {
        matches(query: query, language: chinese ? .chinese : .english, exactCase: exactCase,
                first: first, cancelled: cancelled)
    }

    public func matches(
        query: String, language: ReaderLanguage, exactCase: Bool = false,
        first: ((NSRange) -> Void)? = nil, cancelled: () -> Bool = { false }
    ) -> SearchHits {
        let objects = document.objects
        let fallbacks = document.imageFallbacks
        guard !query.isEmpty, !cancelled() else { return [] }
        if source || (fallbacks.isEmpty && objects.isEmpty) {
            return Search.matches(
                in: text, query: query, exactCase: exactCase, first: first, cancelled: cancelled)
        }
        let equation = Array(language.text("公式", "Equation").utf16)
        let chart = Array(language.text("Mermaid 图表", "Mermaid diagram").utf16)
        // Reserve the longest possible canonical expansion, a full cluster
        // and the native scanner's short-tail margin. Unlike separator-based
        // chunking, this also bounds unbroken runs of a single character.
        let plan = Search.Plan(query, exactCase: exactCase)
        let m = plan.length
        let overlap = 8 * m + 1024
        let window = max(32768, overlap) + overlap
        let direct = !objects.isEmpty && m <= 65536 && plan.plain
        var skip = 0
        var start = 0
        var object = 0
        var fallback = 0
        var lastEnd = 0
        var results: SearchHits = []
        var scratch = [SearchHits.Match]()
        struct Replacement {
            var projected: NSRange
            var original: NSRange
        }
        var replacements = [Replacement]()
        var buffer = [UInt16]()
        // A matching node or TeX expression highlights the whole object once.
        // Merge in reading order without expanding the transcript or exposing
        // source offsets to the layout engine.
        var payload = 0
        func includeObjects(before limit: Int) {
            while payload < objects.count && objects[payload].0.location < limit {
                if cancelled() { return }
                let (range, content) = objects[payload]
                payload += 1
                guard range.location >= lastEnd,
                    content.range(of: query, options: exactCase ? [] : .caseInsensitive) != nil else { continue }
                if results.isEmpty { first?(range) }
                results.append(range, scratch: &scratch)
                lastEnd = NSMaxRange(range)
            }
        }
        while start < text.length {
            if cancelled() { return [] }
            // A no-alt image is a boundary. Scanning up to it instead of
            // filtering hits afterwards also preserves the next valid match
            // when a non-overlapping search would have consumed its prefix.
            let stop = fallback < fallbacks.count ? fallbacks[fallback].location : text.length
            if start == stop {
                start = NSMaxRange(fallbacks[fallback])
                fallback += 1
                continue
            }
            if object == objects.count || objects[object].0.location >= stop {
                guard
                    Search.collect(
                        in: text, within: start..<stop, plan: plan,
                        first: first, cancelled: cancelled, results: &results, scratch: &scratch)
                else { return [] }
                start = stop
                continue
            }
            // A long plain prefix can go straight into the final compressed
            // pages. Keep enough simple text at its end to restart any partial
            // prefix without searching inside a completed non-overlapping hit.
            let plainEnd = objects[object].0.location - 1
            if direct, plainEnd - start > 32768 + m,
                (plainEnd - m - 65...plainEnd).allSatisfy({
                    let u = text.character(at: $0)
                    return u >= 32 && Search.plainPattern(u)
                })
            {
                guard Search.collect(
                    in: text, within: start..<plainEnd, plan: plan,
                    first: first, cancelled: cancelled, results: &results, scratch: &scratch)
                else { return [] }
                let consumed: Int
                if let tail = scratch.last {
                    consumed = Int(tail.start) + Int(tail.length)
                } else {
                    consumed = results.last.map(NSMaxRange) ?? 0
                }
                start = max(plainEnd - m + 1, consumed)
                continue
            }

            // Bound the projected size as well as the source span. A run of
            // adjacent equations can expand eightfold. Keep whole labels in
            // storage even when a new scan resumes partway through one.
            replacements.removeAll(keepingCapacity: true)
            var extra = 0
            let base = object
            var end = min(start + window, stop)
            while object < objects.count, objects[object].0.location < end {
                if object % 1024 == 0 && cancelled() { return [] }
                let original = objects[object].0
                let count = original.length == 1 ? equation.count : chart.count
                let projected = NSRange(location: original.location - start + extra, length: count)
                replacements.append(Replacement(projected: projected, original: original))
                extra += count - original.length
                object += 1
                end = min(max(NSMaxRange(original), start + window - extra), stop)
            }
            if end < stop, UTF16.isLeadSurrogate(text.character(at: end - 1)) { end += 1 }
            // Fill one reusable buffer backwards to expand the placeholders in
            // place. Never insert TeX or Mermaid payloads into the reading index.
            let size = end - start + extra
            if buffer.count < size { buffer = [UInt16](repeating: 0, count: size) }
            text.getCharacters(&buffer, range: NSRange(location: start, length: end - start))
            var cursor = end - start
            for entry in replacements.reversed() {
                let from = NSMaxRange(entry.original) - start
                let to = NSMaxRange(entry.projected)
                while cursor > from {
                    cursor -= 1
                    buffer[to + cursor - from] = buffer[cursor]
                }
                let label = entry.original.length == 1 ? equation : chart
                for i in label.indices { buffer[entry.projected.location + i] = label[i] }
                cursor = entry.original.location - start
            }
            let output: (SearchHits, Int)? = autoreleasepool {
                let projected = NSString(characters: buffer, length: size)
                let boundary = end == stop ? size :
                    projected.rangeOfComposedCharacterSequence(at: size - overlap).location
                // Source validation caps clusters at 512 units. Also guarantee
                // progress if markup removal joins a longer cluster.
                let cutoff = boundary > skip ? boundary : NSMaxRange(projected.rangeOfComposedCharacterSequence(at: skip))
                var page: SearchHits = []
                var pending = [SearchHits.Match]()
                guard Search.collect(
                    in: projected, within: skip..<size, plan: plan,
                    first: nil, cancelled: cancelled, results: &page, scratch: &pending)
                else { return nil }
                page.seal(&pending)
                return (page, cutoff)
            }
            guard let (hits, cutoff) = output else { return [] }
            var resume = cutoff
            var i = 0
            var shift = start
            func position(_ offset: Int, trailing: Bool) -> Int {
                while i < replacements.count {
                    let entry = replacements[i]
                    if offset <= entry.projected.location { break }
                    if offset < NSMaxRange(entry.projected) {
                        return trailing ? NSMaxRange(entry.original) : entry.original.location
                    }
                    shift = NSMaxRange(entry.original) - NSMaxRange(entry.projected)
                    i += 1
                }
                return offset + shift
            }
            for (n, hit) in hits.enumerated() {
                if n % 1024 == 0 && cancelled() { return [] }
                if hit.location >= cutoff { break }
                resume = max(resume, NSMaxRange(hit))
                let lower = position(hit.location, trailing: false)
                let upper = position(NSMaxRange(hit), trailing: true)
                // Multiple letters in a single label identify one atomic object.
                includeObjects(before: lower)
                guard lower >= lastEnd else { continue }
                let range = NSRange(location: lower, length: upper - lower)
                if results.isEmpty { first?(range) }
                results.append(range, scratch: &scratch)
                lastEnd = upper
            }
            // A hit crossing the seam consumes its suffix, even if the
            // atomic label was already highlighted. Resume inside that label
            // in projected coordinates, without re-emitting previous hits.
            start = position(resume, trailing: false)
            includeObjects(before: start)
            object = base + i
            skip = i < replacements.count ? max(0, resume - replacements[i].projected.location) : 0
        }
        results.seal(&scratch)
        return cancelled() ? [] : results
    }
}
