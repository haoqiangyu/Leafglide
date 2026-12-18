import AppKit
import ReaderCore

extension ReadingView {
    // A Shift gesture has one fixed endpoint. Resolving the direction again
    // at every new paragraph would trap the selection between LTR and RTL.
    func horizontalBack(left: Bool) -> Bool {
        if let rtl = selectionRTL { return left != rtl }
        let rtl = writingDirection(at: base)
        selectionRTL = rtl
        return left != rtl
    }

    private static let strong = try? NSRegularExpression(pattern: #"[\p{bc=L}\p{bc=R}\p{bc=AL}]"#)

    private func writingDirection(at position: Int) -> Bool {
        let text = model.text
        guard text.length > 0 else { return false }
        let index = model.index(position)
        let piece = model.pieces[index]
        if !model.source, piece.block >= 0, case .table = doc.blocks[piece.block].kind, cell == nil {
            return false
        }
        // The first strong character may be far outside the visible slice.
        // Get the original paragraph start from the document's line index.
        // Ordinary on-screen paragraphs already have the resolved direction.
        if piece.first, piece.last, let run = tiles[index]?.texts.first(where: {
            $0.range.location <= position && position <= NSMaxRange($0.range)
        }), cell == nil || cell == run.range, let layout = run.textLayoutManager,
           let location = layout.location(layout.documentRange.location, offsetBy: position - run.range.location) {
            return layout.baseWritingDirection(at: location) == .rightToLeft
        }
        let scope: NSRange
        if let cell {
            scope = cell
        } else if model.source {
            let lines = doc.source.lineOffsets
            let row = lines.floorIndex(position)
            let start = lines[row]
            let end = row + 1 < lines.count ? lines[row + 1] : text.length
            scope = NSRange(location: start, length: end - start)
        } else {
            let lines = doc.bodyLines
            scope = lines.range(of: lines.line(at: position)) ?? piece.range
        }
        guard scope.length > 0 else { return false }
        var cursor = scope.location
        let end = NSMaxRange(scope)
        while cursor < end {
            // An ASCII letter at the start unambiguously fixes the base
            // direction. Avoid initializing a Unicode matcher in this case.
            let first = text.character(at: cursor)
            if (65...90).contains(first) || (97...122).contains(first) { return false }
            let hi = min(end, cursor + (cursor == scope.location ? 1024 : 8192))
            let direction: Bool? = withTextWindow(text, from: cursor, to: hi) { layout, _ in
                let origin = layout.documentRange.location
                if layout.baseWritingDirection(at: origin) == .rightToLeft { return true }
                // LTR is also the default for a neutral-only window. Don't
                // decide until the paragraph contains a strong character.
                if hi < end, let strong = Self.strong, let value = (layout.textContentManager as? NSTextContentStorage)?.attributedString,
                   strong.firstMatch(in: value.string, range: NSRange(location: 0, length: value.length)) == nil {
                    return nil
                }
                return false
            }
            if let direction { return direction }
            cursor = WordInterior.skipRepeated(text, from: hi, to: end, back: false)
        }
        return false
    }

    // For words crossing a layout slice, use a small, unattached TextKit
    // data source. Only the range around the moving endpoint is copied.
    private func withTextWindow<T>(_ text: NSString, from: Int, to: Int,
                                   _ body: (NSTextLayoutManager, Int) -> T) -> T {
        withStringWindow(text, from: from, to: to) { string, start in
            let storage = NSTextContentStorage()
            let layout = NSTextLayoutManager()
            storage.addTextLayoutManager(layout)
            storage.attributedString = string
            return withExtendedLifetime(storage) { body(layout, start) }
        }
    }

    private func withStringWindow<T>(_ text: NSString, from: Int, to: Int,
                                     _ body: (NSAttributedString, Int) -> T) -> T {
        autoreleasepool {
            let start = from > 0 && CFStringIsSurrogateLowCharacter(text.character(at: from)) ? from - 1 : from
            let end = to < text.length && CFStringIsSurrogateLowCharacter(text.character(at: to)) ? to + 1 : to
            let value = text.substring(with: NSRange(location: start, length: end - start))
            return body(NSAttributedString(string: value), start)
        }
    }

    private func endpoint(_ layout: NSTextLayoutManager, start: Int, at position: Int,
                          back: Bool, word: Bool) -> Int? {
        let origin = layout.documentRange.location
        guard let loc = layout.location(origin, offsetBy: position - start) else { return nil }
        let selection = NSTextSelection(loc, affinity: .downstream)
        guard let range = layout.textSelectionNavigation.destinationSelection(
            for: selection, direction: back ? .backward : .forward, destination: word ? .word : .character,
            extending: true, confined: false)?.textRanges.first else { return nil }
        let end = start + layout.offset(from: origin, to: back ? range.location : range.endLocation)
        return (back ? end < position : end > position) ? end : nil
    }

    func horizontalTarget(back: Bool, word: Bool, probe: Int) -> Int? {
        let text = model.text
        let bound = cell ?? NSRange(location: 0, length: text.length)
        guard NSLocationInRange(probe, bound) else { return focus }
        if !word {
            // Source tiles omit their final line terminator. Keep both
            // UTF-16 units together even when neither has mounted geometry.
            let cr = back ? focus - 2 : focus
            if cr >= bound.location, cr + 1 < NSMaxRange(bound),
               text.character(at: cr) == 13, text.character(at: cr + 1) == 10 {
                return back ? cr : cr + 2
            }
        }
        if let run = tiles[model.index(probe)]?.texts.first(where: { NSLocationInRange(probe, $0.range) }),
           let layout = run.textLayoutManager,
           let target = endpoint(layout, start: run.range.location, at: focus, back: back, word: word),
           !word || (target > run.range.location && target < NSMaxRange(run.range)
               && hasContext(run.range, NSRange(location: min(focus, target), length: abs(focus - target)), in: bound))
        {
            return boundary(target, in: bound, back: back)
        }
        guard word else { return nil }
        return wordEdge(at: focus, in: bound, back: back, click: false)
    }

    private func boundary(_ i: Int, in bound: NSRange, back: Bool) -> Int {
        let text = model.text
        guard i > bound.location && i < NSMaxRange(bound) else { return i }
        if text.character(at: i) == 10 && text.character(at: i - 1) == 13 {
            return back ? i - 1 : i + 1
        }
        let cluster = text.rangeOfComposedCharacterSequence(at: i)
        return back || i == cluster.location ? cluster.location : NSMaxRange(cluster)
    }

    private func hasContext(_ run: NSRange, _ requested: NSRange, in bound: NSRange) -> Bool {
        let text = model.text
        let start = requested.location, end = NSMaxRange(requested)
        // A punctuation mark can join words on opposite sides of a
        // split. Also leave room for dictionary-based segmentation.
        if run.location > bound.location, start - run.location < 64 {
            let previous = text.character(at: run.location - 1)
            if previous != 10 && previous != 13 { return false }
        }
        if NSMaxRange(run) < NSMaxRange(bound), NSMaxRange(run) - end < 64 {
            let following = text.character(at: NSMaxRange(run))
            if following != 10 && following != 13 { return false }
        }
        return true
    }

    func clickedWord(at position: Int, in run: NSRange, cell: NSRange?, local: NSRange) -> NSRange {
        let bound = cell ?? NSRange(location: 0, length: model.text.length)
        guard NSLocationInRange(position, bound), !hasContext(run, local, in: bound),
              let start = wordEdge(at: position, in: bound, back: true, click: true),
              let end = wordEdge(at: position, in: bound, back: false, click: true),
              start <= position, end > position else { return local }
        return NSRange(location: start, length: end - start)
    }

    private func wordEdge(at position: Int, in bound: NSRange, back: Bool, click: Bool) -> Int? {
        let text = model.text
        var cursor = position
        while back ? cursor > bound.location : cursor < NSMaxRange(bound) {
            let lo = max(bound.location, cursor - (back ? 2048 : 64))
            let hi = min(NSMaxRange(bound), cursor + (back ? 64 : 2048))
            let result: Int?
            if click {
                result = withStringWindow(text, from: lo, to: hi) { string, start in
                    let range = string.doubleClick(at: cursor - start)
                    return start + (back ? range.location : NSMaxRange(range))
                }
            } else {
                result = withTextWindow(text, from: lo, to: hi) { layout, start in
                    endpoint(layout, start: start, at: cursor, back: back, word: true)
                }
            }
            guard let result else { return nil }
            let next = boundary(result, in: bound, back: back)
            if back ? next > lo + 64 || lo == bound.location : next < hi - 64 || hi == NSMaxRange(bound) {
                return next
            }
            // Recheck both sides of a possible artificial word boundary.
            let more = back ? lo + 128 : hi - 128
            if back ? more >= cursor : more <= cursor { return next }
            let advanced = WordInterior.skip(text, in: bound, from: more, back: back)
            cursor = boundary(advanced, in: bound, back: back)
        }
        return cursor
    }
}

/// Skip an uninterrupted interior only after TextKit has exhausted a window.
/// Keep context at both ends for punctuation, mixed scripts and dictionary
/// segmentation. This is never used to decide a word's actual endpoint.
private enum WordInterior {
    // Unicode word-break classes ALetter, Hebrew_Letter and Numeric join in
    // either order. Dictionary-segmented scripts and surrogate pairs use
    // TextKit directly. The lookup contains no document data.
    private static let ascii: [UInt8] = (0..<128).map { code in
        switch code {
        case 48...57, 65...90, 97...122: return 1
        case 9, 32: return 2
        default: return 0
        }
    }

    private static let word: [UInt8] = {
        let units = (0...0xffff).map { (0xd800...0xdfff).contains($0) ? 0 : UInt16($0) }
        let sample = String(decoding: units, as: UTF16.self)
        var flags = [UInt8](repeating: 0, count: units.count)
        let rule = try? NSRegularExpression(pattern: #"[\p{WB=ALetter}\p{WB=Hebrew_Letter}\p{WB=Numeric}\p{WB=Extend}]+"#)
        rule?.enumerateMatches(in: sample, range: NSRange(location: 0, length: units.count)) { match, _, _ in
            if let match {
                for i in match.range.location..<NSMaxRange(match.range) { flags[i] = 1 }
            }
        }
        for i in [9, 32] { flags[i] = 2 }
        return flags
    }()

    static func skip(_ text: NSString, in bounds: NSRange, from cursor: Int, back: Bool) -> Int {
        let end = back ? bounds.location : NSMaxRange(bounds)
        guard abs(end - cursor) > 2048 else { return cursor }
        // Test repeated text *only* against a region TextKit just
        // traversed without finding an endpoint. A repeated separator may
        // contain multiple scalars, modifiers and joiners. Never assume that
        // all symbols or all emoji behave as separators.
        let changed = skipRepeated(text, from: cursor, to: end, back: back)
        if changed != cursor { return changed }
        let first = Int(text.character(at: back ? cursor - 1 : cursor))
        let table = first < 128 ? ascii : word
        let kind = table[first]
        guard kind != 0 else { return cursor }
        let size = 8192
        return withUnsafeTemporaryAllocation(of: UInt16.self, capacity: size) { buffer in
            let p = buffer.baseAddress!
            var i = cursor
            while abs(end - i) > 256 {
                let count = min(size, abs(end - i) - 128)
                text.getCharacters(p, range: NSRange(location: back ? i - count : i, length: count))
                for j in 0..<count {
                    let code = Int(p[back ? count - 1 - j : j])
                    if code < table.count && table[code] == kind { continue }
                    let n = max(0, abs(cursor - i) + j - 128)
                    return back ? cursor - n : cursor + n
                }
                i += back ? -count : count
            }
            return i
        }
    }

    static func skipRepeated(_ text: NSString, from cursor: Int, to end: Int, back: Bool) -> Int {
        let sample = 256, size = 8192
        return withUnsafeTemporaryAllocation(of: UInt16.self, capacity: sample + size) { buffer in
            let unit = buffer.baseAddress!
            text.getCharacters(unit, range: NSRange(location: back ? cursor : cursor - sample, length: sample))
            guard let period = (1...64).first(where: { length in
                unit[0] == unit[length] && memcmp(unit, unit + length, (sample - length) * 2) == 0
            }) else { return cursor }
            let chunk = size - size % period
            let p = unit + sample
            var i = cursor
            while abs(end - i) > 256 {
                let n = min(chunk, abs(end - i) - 128)
                let count = n - n % period
                text.getCharacters(p, range: NSRange(location: back ? i - count : i, length: count))
                let pattern = back ? unit : unit + sample - period
                if memcmp(p, pattern, period * 2) != 0 || memcmp(p, p + period, (count - period) * 2) != 0 {
                    // The block may end inside a single token. Restart
                    // before the first possible change, in original order.
                    var j = 0
                    while j < count && p[back ? count - 1 - j : j] == pattern[back ? period - 1 - j % period : j % period] {
                        j += 1
                    }
                    let safe = max(0, abs(cursor - i) + j - 128)
                    return back ? cursor - safe : cursor + safe
                }
                i += back ? -count : count
            }
            return i
        }
    }
}
