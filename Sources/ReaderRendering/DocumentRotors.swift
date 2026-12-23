import AppKit
import ReaderCore

/// The delegate belongs to one accessibility document and revision. It retains
/// neither the reader nor the document. Only loading a result may scroll.
final class DocumentRotors: NSObject, NSAccessibilityCustomRotorItemSearchDelegate, NSAccessibilityElementLoading
{
    private enum Category: Int, CaseIterable { case heading, link, image, table, row, code, math, diagram }
    private struct Item {
        let block: Int32
        let span: Int32
        init(_ block: Int, _ span: Int = -1) {
            self.block = Int32(block)
            self.span = Int32(span)
        }
    }
    private struct Cursor {
        var category: Category
        var index: Int
        var row: Int
    }
    private weak var owner: AccessibleDocument?
    private let revision: UUID
    private let identity = UUID().uuidString
    private var items = [[Item]](repeating: [], count: Category.allCases.count)
    private var categories = [Category]()
    private(set) var rotors = [NSAccessibilityCustomRotor]()
    private var snapshot: Snapshot? {
        guard let reader = owner?.reader, !reader.model.source, let doc = reader.doc, doc.revision == revision
        else { return nil }
        return doc
    }
    init(_ owner: AccessibleDocument, _ doc: Snapshot, _ style: ReadingStyle) {
        self.owner = owner
        revision = doc.revision
        super.init()
        func add(_ key: Category, _ item: Item) { items[key.rawValue].append(item) }
        for (i, b) in doc.blocks.enumerated() {
            switch b.kind {
            case .heading: add(.heading, Item(i))
            case .code: add(.code, Item(i))
            case .diagram: add(.diagram, Item(i))
            case .table(let grid):
                add(.table, Item(i))
                // Keep one entry per table. Row offsets already live in GridRows.
                if !grid.rows.isEmpty { add(.row, Item(i)) }
            default: break
            }
            for (j, span) in b.spans.enumerated() {
                switch span.style {
                case .link, .footnote: add(.link, Item(i, j))
                case .image: add(.image, Item(i, j))
                case .math: add(.math, Item(i, j))
                default: break
                }
            }
        }
        typealias Rotor = NSAccessibilityCustomRotor
        for category in Category.allCases where !items[category.rawValue].isEmpty {
            let r: Rotor
            switch category {
            case .heading: r = Rotor(rotorType: .heading, itemSearchDelegate: self)
            case .link: r = Rotor(rotorType: .link, itemSearchDelegate: self)
            case .image: r = Rotor(rotorType: .image, itemSearchDelegate: self)
            case .table: r = Rotor(rotorType: .table, itemSearchDelegate: self)
            case .row: r = Rotor(label: style.label("表格行", "Table rows"), itemSearchDelegate: self)
            case .code: r = Rotor(label: style.label("代码块", "Code blocks"), itemSearchDelegate: self)
            case .math: r = Rotor(label: style.label("公式", "Equations"), itemSearchDelegate: self)
            case .diagram: r = Rotor(label: style.label("图表", "Diagrams"), itemSearchDelegate: self)
            }
            r.itemLoadingDelegate = self
            categories.append(category)
            rotors.append(r)
        }
    }

    private func lastRow(_ cursor: Cursor, _ doc: Snapshot) -> Int {
        guard cursor.category == .row else { return 0 }
        let item = items[cursor.category.rawValue][cursor.index]
        if case .table(let grid) = doc.blocks[Int(item.block)].kind { return grid.rows.count - 1 }
        return 0
    }

    private func cursor(_ token: NSAccessibilityLoadingToken, _ doc: Snapshot) -> Cursor? {
        guard let value = token as? NSString, value.length < 90 else { return nil }
        let parts = (value as String).split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 4, parts[0] == identity, let raw = Int(parts[1]),
            let category = Category(rawValue: raw),
            let index = Int(parts[2]), items[raw].indices.contains(index), let row = Int(parts[3]), row >= 0
        else { return nil }
        let c = Cursor(category: category, index: index, row: row)
        return row <= lastRow(c, doc) ? c : nil
    }

    private func target(_ cursor: Cursor, _ doc: Snapshot) -> NSRange {
        let item = items[cursor.category.rawValue][cursor.index]
        let block = doc.blocks[Int(item.block)]
        if item.span >= 0 { return block.spans[Int(item.span)].range }
        if cursor.category == .row, case .table(let grid) = block.kind {
            return grid.rows.bounds(of: cursor.row) ?? block.range
        }
        return block.range
    }
    private func label(
        _ cursor: Cursor, _ doc: Snapshot, _ style: ReadingStyle, _ filter: String, _ cached: inout [String: Bool]
    ) -> String? {
        let item = items[cursor.category.rawValue][cursor.index]
        let b = doc.blocks[Int(item.block)]
        var r = target(cursor, doc)
        var text = doc.body
        var prefix = ""
        switch cursor.category {
        case .heading:
            if case .heading(let n) = b.kind { prefix = style.label("\(n) 级标题", "Heading \(n)") }
        case .code:
            if case .code(let lang) = b.kind { prefix = lang.isEmpty ? style.label("代码", "Code") : lang }
        case .table:
            if case .table(let g) = b.kind {
                prefix = style.label(
                    "表格，\(g.rows.count) 行 \(g.align.count) 列",
                    "Table, \(g.rows.count) rows, \(g.align.count) columns")
                if !g.rows.isEmpty, let first = g.rows.bounds(of: 0) { r = first }
            }
        case .row:
            if case .table(let g) = b.kind {
                prefix = RotorRowFilter.label(cursor.row + 1, g.rows.count, style)
            }
        case .diagram:
            if case .diagram(let source) = b.kind {
                prefix = "Mermaid"
                text = source as NSString
                r = NSRange(location: 0, length: text.length)
            }
        case .math:
            if case .math(let tex) = b.spans[Int(item.span)].style {
                text = tex as NSString
                r = NSRange(location: 0, length: text.length)
            }
        case .link, .image: break
        }
        if !filter.isEmpty,
            text.range(of: filter, options: [.caseInsensitive, .diacriticInsensitive], range: r).location
                == NSNotFound
        {
            guard !prefix.isEmpty else { return nil }
            // A document may have thousands of identical heading levels and
            // language labels. Only localize their comparison once per search.
            if let match = cached[prefix] {
                if !match { return nil }
            } else {
                let match = prefix.localizedStandardContains(filter)
                if cursor.category != .row && cached.count < 16 && prefix.utf8.count <= 256 {
                    cached[prefix] = match
                }
                if !match { return nil }
            }
        }
        let clipped = r.length > 180
        if clipped {
            r.length = 180
            r = text.rangeOfComposedCharacterSequences(for: r)
        }
        let excerpt = text.substring(with: r).trimmingCharacters(in: .whitespacesAndNewlines)
        return [prefix, excerpt + (clipped ? "…" : "")].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    func rotor(
        _ rotor: NSAccessibilityCustomRotor, resultFor parameters: NSAccessibilityCustomRotor.SearchParameters
    ) -> NSAccessibilityCustomRotor.ItemResult? {
        guard let doc = snapshot, let style = owner?.reader?.style,
            let n = rotors.firstIndex(where: { $0 === rotor })
        else { return nil }
        let category = categories[n]
        let entries = items[category.rawValue]
        let forward = parameters.searchDirection == .next
        var c = Cursor(category: category, index: forward ? 0 : entries.count - 1, row: 0)
        func advance() {
            if forward {
                if c.row < lastRow(c, doc) {
                    c.row += 1
                } else {
                    c.index += 1
                    c.row = 0
                }
            } else if c.row > 0 {
                c.row -= 1
            } else {
                c.index -= 1
                if c.index >= 0 { c.row = lastRow(c, doc) }
            }
        }
        if let token = parameters.currentItem?.itemLoadingToken {
            guard let previous = cursor(token, doc), previous.category == category else { return nil }
            c = previous
            advance()
        } else if !forward {
            c.row = lastRow(c, doc)
        }
        let filter = parameters.filterString
        var cached = [String: Bool]()
        let seek = category == .row ? RotorRowFilter(filter) : nil
        while entries.indices.contains(c.index) {
            if let seek, case .table(let grid) = doc.blocks[Int(entries[c.index].block)].kind
            {
                guard let found = seek.match(grid, text: doc.body, from: c.row, forward: forward, style: style) else {
                    c.row = forward ? grid.rows.count - 1 : 0
                    advance()
                    continue
                }
                c.row = found
            }
            if let name = label(c, doc, style, filter, &cached) {
                let token = "\(identity):\(category.rawValue):\(c.index):\(c.row)" as NSString
                let result = NSAccessibilityCustomRotor.ItemResult(itemLoadingToken: token, customLabel: name)
                result.targetRange = target(c, doc)
                return result
            }
            advance()
        }
        return nil
    }

    func accessibilityElement(withToken token: NSAccessibilityLoadingToken) -> (
        any NSAccessibilityElementProtocol
    )? {
        guard let doc = snapshot, let c = cursor(token, doc), let owner, let v = owner.reader else { return nil }
        v.jump(to: target(c, doc).location, flash: false)
        return owner
    }
    func accessibilityRangeInTargetElement(withToken token: NSAccessibilityLoadingToken) -> NSRange {
        guard let doc = snapshot, let c = cursor(token, doc) else {
            return NSRange(location: NSNotFound, length: 0)
        }
        return target(c, doc)
    }
}

// A row label has one variable field. A match which changes with the row
// must include its first decimal run in that field. For each position of
// the run, test the nearest number with and without a leading digit.
// Foundation still decides whether the actual localized label matches.
final class RotorRowFilter {
    let query: String
    private let number: Int
    private let radix: Int
    private let digits: [UInt16]
    private let letters: UInt32
    private var latin = [UInt32]()

    private static func bit(_ unit: UInt16) -> UInt32 {
        (97...122).contains(unit | 32) ? 1 << (unit & 31) : 0
    }

    init?(_ query: String) {
        guard !query.isEmpty, !query.contains(where: \.isNewline),
            !query.unicodeScalars.contains(where: { $0.properties.isDefaultIgnorableCodePoint })
        else { return nil }
        self.query = query
        var value = 0, scale = 1
        var digits = [UInt16]()
        for c in query {
            if c.isNumber {
                // Chinese numerals can be plain words in a cell. A grapheme
                // with marks or a keycap need not compare as a bare digit.
                guard c.unicodeScalars.count == 1, c.unicodeScalars.first?.properties.numericType == .decimal,
                    let digit = c.wholeNumberValue, (0...9).contains(digit)
                else { return nil }
                if scale < 10_000_000 {
                    digits.append(UInt16(48 + digit))
                    value = value * 10 + digit
                    scale *= 10
                }
            } else if scale > 1 {
                break
            }
        }
        number = value
        radix = scale
        self.digits = digits
        letters = digits.isEmpty ? query.utf16.reduce(0) { $0 | Self.bit($1) } : 0
    }

    static func label(_ row: Int, _ count: Int, _ style: ReadingStyle) -> String {
        style.label("第 \(row) 行，共 \(count) 行", "Row \(row) of \(count)")
    }

    // The public row coordinates are zero based, while labels start at 1.
    func prefix(from row: Int, count: Int, forward: Bool, style: ReadingStyle) -> Int? {
        // Neither the current row nor the total can supply this many digits.
        if radix / 10 > count { return nil }
        // Fixed words in the two generated labels cannot depend on row numbers.
        if (style.chinese || style.language == .english) && radix == 1 && query.utf8.allSatisfy({ $0 < 128 }) {
            let words = style.chinese ? 0 : "row of".utf16.reduce(UInt32(0)) { $0 | Self.bit($1) }
            if letters & ~words != 0 { return nil }
        }
        let start = row + 1
        func matches(_ n: Int) -> Bool { Self.label(n, count, style).localizedStandardContains(query) }
        if matches(start) { return row }  // Includes a match in the total row count.
        guard radix > 1 else { return nil }
        var best: Int?
        func consider(_ n: Int) {
            guard n > 0 && n <= count, forward ? n > start : n < start,
                best.map({ forward ? n < $0 : n > $0 }) ?? true, matches(n)
            else { return }
            best = n
        }
        // A placement denotes repeating intervals. For example, "03" with
        // one trailing digit selects 1030...1039, 2030...2039 and so on.
        var step = 1
        while radix / 10 * step <= count {
            let low = number * step
            let high = low + step - 1
            let period = radix * step
            if number >= radix / 10 {
                consider(forward ? max(start, low) : min(start, high))
            }
            let base = start / period * period
            if forward {
                let next = base == 0 || start > base + high ? base + period : base
                consider(max(start, next + low))
            } else if base > 0 {
                let previous = start < base + low ? base - period : base
                if previous > 0 { consider(min(start, previous + high)) }
            }
            step *= 10
        }
        return best.map { $0 - 1 }
    }

    // Latin, IPA and combining marks are common in bilingual tables.
    // Keep every possible ASCII letter from a folded expansion (ß → ss).
    // Bit zero marks an initialized entry. Other scripts are never excluded.
    private func letterMask(_ unit: UInt16) -> UInt32 {
        switch unit {
        case 0x2000...0x206f, 0x3000...0x303f, 0x4e00...0x9fff,
             0xff01...0xff20, 0xff3b...0xff40, 0xff5b...0xff65:
            return 0
        case 0x0080...0x036f:
            let i = Int(unit)
            if latin.isEmpty { latin = .init(repeating: 0, count: 0x370) }
            if latin[i] == 0 {
                let expanded = String(Unicode.Scalar(unit)!).decomposedStringWithCompatibilityMapping
                    .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
                latin[i] = expanded.utf16.reduce(1) { $0 | Self.bit($1) }
            }
            return latin[i]
        default: return .max
        }
    }

    // A necessary condition only. Keep numerical candidates even across
    // accents, punctuation or ignored characters. For other numeral systems
    // and compatibility forms let Foundation compare the entire row.
    private func possible(_ p: UnsafePointer<UInt16>, length: Int) -> Bool {
        if !digits.isEmpty {
            var j = 0
            for i in 0..<length {
                let c = p[i]
                if c == digits[j] {
                    j += 1
                    if j == digits.count { return true }
                } else if c > 127 {
                    switch c {
                    case 0x0080...0x00af, 0x00c0...0x036f, 0x2000...0x206f,
                         0x3000...0x3006, 0x3008...0x3020, 0x302a...0x303f,
                         0x4e00...0x9fff, 0xff01...0xff0f, 0xff1a...0xff65:
                        continue
                    default: return true
                    }
                }
            }
            return false
        }
        var missing = letters
        for i in 0..<length {
            let c = p[i]
            missing &= ~(c < 128 ? Self.bit(c) : letterMask(c))
            if missing == 0 { return true }
        }
        return false
    }

    // Foundation can match digits in different scripts within one row but
    // miss the same digits over a longer range. Use the exact label range.
    func match(_ grid: Grid, text: NSString, from row: Int, forward: Bool, style: ReadingStyle) -> Int? {
        let rows = grid.rows
        let label = prefix(from: row, count: rows.count, forward: forward, style: style)
        if label == row { return row }
        let options: NSString.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        let stop = label ?? (forward ? rows.count : -1)
        return withUnsafeTemporaryAllocation(of: UInt16.self, capacity: 2048) { buffer in
            let p = buffer.baseAddress!
            for i in stride(from: row, to: stop, by: forward ? 1 : -1) {
                guard let r = rows.bounds(of: i) else { continue }
                if r.length <= buffer.count && (!digits.isEmpty || letters != 0) {
                    text.getCharacters(p, range: r)
                    if !possible(p, length: r.length) { continue }
                }
                if text.range(of: query, options: options, range: r).location != NSNotFound { return i }
            }
            return label
        }
    }
}
