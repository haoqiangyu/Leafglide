import Foundation
import ReaderCore

/// Created only while the chooser is open. Never resolve a bookmark or
/// load an intermediate document to describe a previous location.
struct HistoryDestination {
    let back: Bool
    let steps: Int
    let title: String
    let detail: String
    let path: String

    var direction: String {
        if back { return L("后退 \(steps) 步", "Back \(steps)") }
        return L("前进 \(steps) 步", "Forward \(steps)")
    }

    private static func singleLine(_ value: String) -> String {
        // An anchor can include one enormous composed character. Never
        // ask for the first Character of an unbounded string on this path.
        let limited = value.utf8.count <= 1024
        var text = limited ? value : String(value.unicodeScalars.prefix(160))
        if !limited { text.removeLast() }
        let line = text.replacingOccurrences(of: "\u{fffc}", with: " ")
            .split(whereSeparator: \.isNewline).first ?? ""
        let label = line.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return limited || label.isEmpty ? label : label + "…"
    }

    static func list(_ tab: Tab, document: Snapshot?) -> [Self] {
        let urls = Set(tab.back.lazy.map { $0.ref.url } + tab.forward.lazy.map { $0.ref.url })
        let parents = Paths.tabParents(Array(urls))
        var rows = [Self]()
        rows.reserveCapacity(tab.back.count + tab.forward.count)
        for back in [true, false] {
            let stack = back ? tab.back : tab.forward
            for (index, place) in stack.reversed().enumerated() {
                let url = place.ref.url
                let current = document.flatMap { $0.source.url == url ? $0 : nil }
                let anchor = place.anchor
                let context = singleLine(anchor?.context ?? "")
                let heading = anchor?.headings.first.flatMap { id -> String? in
                    if let current, let p = current.headingPosition(id),
                        let h = current.heading(at: current.block(at: p)), h.id == id {
                        return singleLine(h.outlineLabel)
                    }
                    return singleLine(id.replacingOccurrences(of: "-", with: " "))
                } ?? ""
                let file = [parents[url], url.lastPathComponent].compactMap { $0 }.joined(separator: "/")
                let title: String
                if !context.isEmpty { title = context }
                else if !heading.isEmpty { title = heading }
                else if anchor == nil { title = L("文档开头", "Beginning of document") }
                else { title = url.lastPathComponent }
                var info = [file]
                if !heading.isEmpty && heading != title { info.append(heading) }
                if place.source {
                    if let current, let n = anchor?.sourceLine(in: current.source) {
                        info.append(L("源码第 \(n) 行", "Source line \(n)"))
                    } else { info.append(L("源码", "Source")) }
                } else if let percent = place.percent {
                    info.append("\(percent)%")
                }
                rows.append(Self(back: back, steps: index + 1, title: title,
                                 detail: info.joined(separator: "  ·  "), path: url.path))
            }
        }
        return rows
    }

    static func search(_ input: String, rows: [Self], exact: Bool = false, cancelled: () -> Bool) throws -> JumpQuery {
        let key = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if key.isEmpty { return .all }
        let length = key.utf16.count
        var indices = [Int]()
        for (i, row) in rows.enumerated() {
            if cancelled() { throw CancellationError() }
            if [row.title, row.detail, row.path].contains(where: {
                length <= 8 * $0.utf16.count && $0.range(of: key, options: exact ? .widthInsensitive : [.caseInsensitive, .widthInsensitive]) != nil
            }) { indices.append(i) }
        }
        return .matches(indices)
    }
}
