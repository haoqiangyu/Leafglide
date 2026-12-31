import Foundation
import ReaderCore

/// Offsets are in the representation where the user made the mark. A stream
/// offset is relative to one logical page, never to the full file.
package struct MarkPoint: Codable, Equatable {
    package let offset: Int
    package let quote: String
    let before, after: String
    package let source: Bool
    package var page: Int?
    package var byte: Int?
    package var stamp: String?
    var anchor: Anchor?
    var row: Int?
    var column: Int?
    var rawBlockOffset: Int?
    package var range: NSRange { NSRange(location: offset, length: quote.utf16.count) }

    package init?(text: NSString, range input: NSRange, source: Bool, page: Int? = nil,
                  byte: Int? = nil, stamp: String? = nil) {
        guard let r = text.markRange(input) else { return nil }
        offset = r.location
        quote = text.substring(with: r)
        let end = NSMaxRange(r)
        before = text.substring(with: NSRange(location: max(0, r.location - 40), length: min(40, r.location)))
        after = text.substring(with: NSRange(location: end, length: min(40, text.length - end)))
        self.source = source
        self.page = page
        self.byte = byte
        self.stamp = stamp
    }

    package init?(document: Snapshot, range: NSRange, source: Bool) {
        let text = source ? document.source.text as NSString : document.body
        self.init(text: text, range: range, source: source)
        let p = source ? document.position(sourceOffset: offset) : offset
        anchor = document.anchor(p)
        let raw = source ? offset : document.sourcePosition(offset)
        let line = document.source.lineOffsets.floorIndex(raw)
        row = line
        column = raw - document.source.lineOffsets[line]
        if source, !document.blocks.isEmpty {
            rawBlockOffset = offset - document.source.utf16(document.blocks[document.block(at: p)].source.lowerBound)
        }
    }

    func exact(_ text: NSString, _ p: Int) -> NSRange? {
        let n = range.length
        guard p >= 0, n > 0, p <= text.length - n else { return nil }
        let r = NSRange(location: p, length: n)
        guard text.compare(quote, options: .literal, range: r) == .orderedSame,
              text.rangeOfComposedCharacterSequences(for: r) == r else { return nil }
        return r
    }

    package func matchesRevision(of doc: Snapshot) -> Bool {
        page == nil && anchor?.matchesRevision(of: doc.source) == true
    }

    package func resolve(_ doc: Snapshot, displayingSource: Bool, changes: RevisionChanges? = nil,
                         cancelled: () -> Bool = { false }) -> MarkResolution {
        MarkResolver.resolve([self], in: doc, displayingSource: displayingSource, changes: changes,
                             cancelled: cancelled).first ?? .missing
    }
}

package enum MarkResolution: Equatable {
    case found(NSRange), otherMode, missing
    package var range: NSRange? { if case .found(let r) = self { return r }; return nil }
}

package struct ReadingMark: Codable, Equatable, Identifiable {
    package let id: UUID
    package var path: String
    package var point: MarkPoint
    package var title: String
    package var preview: String?
    package var note: String?
    package let original: String
    package var updated: Date
    package init(path: String, point: MarkPoint, title: String, note: String? = nil) {
        self.id = UUID()
        self.path = path
        self.point = point
        self.title = title
        self.note = note
        original = point.quote
        updated = Date()
    }

    package static func markdown(_ marks: [Self]) -> String {
        var lines = [String]()
        var path = ""
        func heading(_ text: String) -> String {
            let line = text.components(separatedBy: .newlines).joined(separator: " ")
            var result = ""
            for ch in line {
                if ch.isASCII && (ch.isPunctuation || ch.isSymbol) { result.append("\\") }
                result.append(ch)
            }
            return result
        }
        func literal(_ text: String) -> String {
            var longest = 0, run = 0
            for byte in text.utf8 {
                run = byte == 96 ? run + 1 : 0
                longest = max(longest, run)
            }
            let fence = String(repeating: "\u{0060}", count: max(3, longest + 1))
            return fence + "\n" + text + "\n" + fence
        }
        for mark in marks {
            if mark.path != path {
                path = mark.path
                let name = (path as NSString).lastPathComponent
                lines.append("# " + heading(name))
            }
            let title = heading(mark.title)
            if !title.isEmpty { lines.append("## " + title) }
            lines.append(literal(mark.point.quote))
            if mark.original != mark.point.quote { lines.append(literal(mark.original)) }
            if let note = mark.note { lines.append(literal(note)) }
        }
        return lines.joined(separator: "\n\n") + "\n"
    }
}
