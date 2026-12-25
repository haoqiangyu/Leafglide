import Foundation
import cmark_gfm

/// The subset understood by the text reader. Never instantiate a browser or
/// an HTML attributed-string importer to decide which resources to display.
struct EmbeddedHTML {
    let name: String
    let source: String
    // Only retain supported fields. Dense API indexes otherwise
    // allocate a temporary dictionary for every named destination.
    let id, anchorName, href, src, alt: String?
    let imageWidth: Int?
    private static func letter(_ c: UInt8) -> Bool { (97...122).contains(c | 32) }
    private static func space(_ c: UInt8) -> Bool { c == 32 || (9...13).contains(c) }
    private static let addressable: Set<String> = [
        "a", "img", "br", "sup", "sub", "kbd", "div", "p", "details", "summary",
        "b", "strong", "i", "em", "s", "del", "span", "center",
        "h1", "h2", "h3", "h4", "h5", "h6",
    ]

    init(_ raw: String) {
        source = raw
        var text = raw
        var tag = ""
        var imageWidth: Int?
        var id, anchorName, href, src, alt: String?
        text.withUTF8 { bytes in
            let limit = bytes.count - 1
            guard limit > 1, bytes[0] == 60, bytes[limit] == 62 else { return }
            var i = 1
            if bytes[i] == 47 { i += 1 }
            while i < limit && (Self.letter(bytes[i]) || (48...57).contains(bytes[i]) || bytes[i] == 45) {
                i += 1
            }
            guard i > 1, i <= 32, Self.space(bytes[i]) || bytes[i] == 47 || i == limit else { return }
            tag = String(decoding: bytes[1..<i], as: UTF8.self).lowercased()
            guard i < limit, Self.addressable.contains(tag) else { return }
            // Consume values even for attributes we ignore. Text inside a
            // title or style must never be mistaken for a second attribute.
            while i < limit {
                while i < limit && Self.space(bytes[i]) { i += 1 }
                let key = i
                while i < limit && !Self.space(bytes[i]) && bytes[i] != 61 { i += 1 }
                let end = i
                while i < limit && Self.space(bytes[i]) { i += 1 }
                guard i < limit && bytes[i] == 61 else { continue }
                i += 1
                while i < limit && Self.space(bytes[i]) { i += 1 }
                guard i < limit else { break }
                let quote = bytes[i] == 39 || bytes[i] == 34 ? bytes[i] : 0
                if quote != 0 { i += 1 }
                let start = i
                while i < limit && (quote == 0 ? !Self.space(bytes[i]) : bytes[i] != quote) { i += 1 }
                let stop = i
                if quote != 0 { i += 1 }
                guard (2...5).contains(end - key) else { continue }
                let name = String(decoding: bytes[key..<end], as: UTF8.self).lowercased()
                func value() -> String { Self.decoded(String(decoding: bytes[start..<stop], as: UTF8.self)) }
                switch name {
                case "id" where id == nil: id = value()
                case "name" where tag == "a" && anchorName == nil: anchorName = value()
                case "href" where tag == "a" && href == nil: href = value()
                case "src" where tag == "img" && src == nil: src = value()
                case "alt" where tag == "img" && alt == nil: alt = value()
                case "width" where tag == "img" && imageWidth == nil:
                    if (1...5).contains(stop - start), bytes[start..<stop].allSatisfy({ (48...57).contains($0) }),
                        let width = Int(value()), width > 0 {
                        imageWidth = width
                    }
                default: break
                }
            }
        }
        name = tag
        self.id = id
        self.anchorName = anchorName
        self.href = href
        self.src = src
        self.alt = alt
        self.imageWidth = imageWidth
    }

    /// Run the same entity decoder as Markdown, only on already separated
    /// text and attribute values. Never parse its output as tags.
    static func decoded(_ raw: String) -> String {
        guard raw.containsByte(38), raw.containsByte(59), let size = Int32(exactly: raw.utf8.count) else {
            return raw
        }
        var input = raw
        return input.withUTF8 { bytes in
            var result = cmark_strbuf()
            cmark_strbuf_init(cmark_get_default_mem_allocator(), &result, 0)
            defer { cmark_strbuf_free(&result) }
            guard houdini_unescape_html(&result, bytes.baseAddress, size) != 0 else { return raw }
            return String(decoding: UnsafeBufferPointer(start: result.ptr, count: Int(result.size)), as: UTF8.self)
        }
    }

    static func isComment(_ raw: String) -> Bool {
        raw.utf8.count >= 7 && raw.hasPrefix("<!--") && raw.hasSuffix("-->")
    }

    // A separate namespace keeps HTML ids from renumbering headings and
    // shadowing private footnote destinations. Bound keys like long slugs.
    static func target(_ value: String, named: Bool, digest: String? = nil) -> String {
        if value.utf8.count > HeadingSlug.limit {
            return (named ? ":N:" : ":I:") + (digest ?? HeadingSlug.compactID(value))
        }
        return (named ? ":n:" : ":i:") + value
    }

    enum Part {
        case text(String)
        case tag(EmbeddedHTML)
        case literal(String)
        var raw: String {
            switch self {
            case .text(let value), .literal(let value): return value
            case .tag(let tag): return tag.source
            }
        }
    }

    /// Keep raw elements inert, including any Markdown-like links, math and
    /// image tags they contain. A single pass bounds work on unfinished tags.
    static let inert: Set<String> = [
        "script", "style", "pre", "textarea", "iframe", "form", "table", "svg", "object", "template",
    ]
    struct OpenElement {
        let name: String
        let depth: Int
    }

    static func mayCrossBlankLine(_ input: String) -> Bool {
        // Script, style, pre and textarea already have raw-text end
        // markers in cmark. Avoid a second tag parse for link indexes.
        var text = input
        return text.withUTF8 { bytes in
            for i in bytes.indices where bytes[i] == 60 && i + 1 < bytes.count {
                switch bytes[i + 1] | 32 {
                case 102, 105, 111, 115, 116: return true // form, iframe, object, svg, table or template
                default: continue
                }
            }
            return false
        }
    }
    @discardableResult
    static func scan(
        _ input: String, continuing element: OpenElement? = nil, cancelled: () -> Bool,
        emit: (Part) throws -> Void
    ) throws -> OpenElement? {
        var text = input
        return try text.withUTF8 { bytes in
            var i = 0
            var start = 0
            var raw = element?.name ?? ""
            var depth = element?.depth ?? 0
            var nextCheck = 0
            func check() throws {
                if i >= nextCheck {
                    nextCheck = i + 4096
                    if cancelled() { throw CancellationError() }
                }
            }
            func string(_ range: Range<Int>) -> String {
                String(decoding: bytes[range], as: UTF8.self)
            }
            while i < bytes.count {
                try check()
                guard bytes[i] == 60, i + 1 < bytes.count else {
                    i += 1
                    continue
                }
                let opening = i
                i += 1
                if bytes[i] == 33 && bytes[i...].starts(with: [33, 45, 45]) {
                    i += 3
                    while i < bytes.count && !(bytes[i] == 45 && bytes[i...].starts(with: [45, 45, 62])) {
                        i += 1
                        try check()
                    }
                    i = min(bytes.count, i + 3)
                    if raw.isEmpty {
                        if start < opening { try emit(.text(string(start..<opening))) }
                        try emit(.literal(string(opening..<i)))
                        start = i
                    }
                    continue
                }
                if bytes[i] == 47 { i += 1 }
                guard i < bytes.count, letter(bytes[i]) else { continue }
                // A quoted '>' does not terminate a tag. A second unquoted
                // '<' restarts scanning there, without revisiting the prefix.
                var quote: UInt8 = 0
                while i < bytes.count {
                    try check()
                    let c = bytes[i]
                    if quote != 0 {
                        if quote == c { quote = 0 }
                    } else if c == 39 || c == 34 {
                        quote = c
                    } else if c == 60 || c == 62 {
                        break
                    }
                    i += 1
                }
                guard i < bytes.count, bytes[i] == 62 else { continue }
                i += 1
                let value = EmbeddedHTML(string(opening..<i))
                if !raw.isEmpty {
                    if value.name == raw && !value.source.hasSuffix("/>") { depth += 1 }
                    if value.name == "/" + raw {
                        depth -= 1
                        if depth == 0 {
                            try emit(.literal(string(start..<i)))
                            raw = ""
                            start = i
                        }
                    }
                    continue
                }
                if start < opening { try emit(.text(string(start..<opening))) }
                if inert.contains(value.name) && !value.source.hasSuffix("/>") {
                    raw = value.name
                    depth = 1
                    start = opening
                } else {
                    try emit(.tag(value))
                    start = i
                }
            }
            if start < bytes.count {
                let tail = string(start..<bytes.count)
                try emit(raw.isEmpty ? .text(tail) : .literal(tail))
            }
            return raw.isEmpty ? nil : OpenElement(name: raw, depth: depth)
        }
    }

    static func imageLabel(_ path: String) -> String {
        // No-alt images contribute a filename, never credentials, query strings
        // or the payload of a data URL, to display, copy and accessibility.
        guard !path.isEmpty, path.utf8.count <= 8192, !path.lowercased().hasPrefix("data:") else {
            return "Image"
        }
        let leaf: String
        if let url = URL(string: path), url.scheme != nil || url.host != nil {
            guard !url.path.isEmpty else { return "Image" }
            leaf = url.lastPathComponent
        } else {
            let base = path.prefix { $0 != "?" && $0 != "#" }
            let component = (String(base) as NSString).lastPathComponent
            leaf = component.removingPercentEncoding ?? component
        }
        return leaf.isEmpty || leaf == "/" ? "Image" : leaf
    }
}

extension Snapshot {
    /// Look up a visible HTML image using its original source mapping. This
    /// keeps sizes out of URLs, search results and the snapshot wire format.
    public func htmlImageWidth(at location: Int) -> Int? {
        guard !blocks.isEmpty else { return nil }
        let mappings = blocks[block(at: location)].mappings
        guard !mappings.isEmpty else { return nil }
        let item = mappings[mappings.floorIndex(location) { $0.logical.location }]
        let range = item.bytes
        guard item.logical.location == location, (5...8192).contains(range.count),
            range.upperBound <= source.text.utf8.count else { return nil }
        let bytes = source.text.utf8
        let start = bytes.index(bytes.startIndex, offsetBy: range.lowerBound)
        guard bytes[start] == 60 else { return nil }
        let end = bytes.index(start, offsetBy: range.count)
        return EmbeddedHTML(String(decoding: bytes[start..<end], as: UTF8.self)).imageWidth
    }
}
