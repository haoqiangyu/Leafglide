import CryptoKit
import Foundation

/// Keep a compact outline ID even for a multi-megabyte heading. For duplicate
/// headings the public fragment receives its suffix *before* shortening, while
/// existing outline and bookmark IDs keep their historic suffix after the hash.
struct HeadingSlug {
    private static let valid = CharacterSet.alphanumerics.union(.nonBaseCharacters)
    private static let trim = CharacterSet.whitespacesAndNewlines
    static let limit = 512
    // Maximum internal suffix at the document's 250,000 block limit.
    static let maxID = limit + 7
    private static let hex = Array("0123456789abcdef".utf8)
    private let state: SHA256?
    let id: String

    init(_ title: String) {
        let scalars = title.unicodeScalars
        let trim = scalars.first.map(Self.trim.contains) == true || scalars.last.map(Self.trim.contains) == true
        let value = (trim ? title.trimmingCharacters(in: Self.trim) : title).lowercased()
        var result = [UInt8]()
        result.reserveCapacity(min(value.utf8.count, 8192))
        var hash: SHA256?
        func consume() {
            if hash == nil { hash = SHA256() }
            result.withUnsafeBytes { hash!.update(bufferPointer: $0) }
            result.removeAll(keepingCapacity: true)
        }
        var space = false
        for scalar in value.unicodeScalars {
            switch scalar.value {
            case 32, 45, 48...57, 65...90, 95, 97...122: break
            case 0...127: continue
            default: guard Self.valid.contains(scalar) else { continue }
            }
            if space {
                // The previous algorithm replaced spaces after filtering.
                // A space with a combining mark may be an indivisible match.
                if scalar.value > 127 && CharacterSet.nonBaseCharacters.contains(scalar) {
                    let pair = " " + String(scalar)
                    result.append(pair.replacingOccurrences(of: " ", with: "-").utf8.first!)
                } else {
                    result.append(45)
                }
                space = false
            }
            switch scalar.value {
            case 32: space = true
            case 0...127: result.append(UInt8(scalar.value))
            default: result.append(contentsOf: scalar.utf8)
            }
            if result.count >= 8192 { consume() }
        }
        if space { result.append(45) }
        if hash != nil || result.count > Self.limit {
            if !result.isEmpty { consume() }
            state = hash
            id = Self.short(hash!)
        } else {
            state = nil
            id = String(decoding: result, as: UTF8.self)
        }
    }

    private static func short(_ hash: SHA256) -> String {
        var bytes = Array("long-".utf8)
        bytes.reserveCapacity(69)
        for b in hash.finalize() {
            bytes.append(hex[Int(b >> 4)])
            bytes.append(hex[Int(b & 15)])
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    static func compactID(_ slug: String) -> String {
        var raw = slug
        var hash = SHA256()
        raw.withUTF8 { hash.update(bufferPointer: UnsafeRawBufferPointer($0)) }
        return short(hash)
    }

    func linkID(_ suffix: String, internalID: String) -> String {
        if var hash = state {
            hash.update(data: Data(suffix.utf8))
            return Self.short(hash)
        }
        guard internalID.utf8.count > Self.limit else { return internalID }
        return Self.compactID(internalID)
    }
}

extension Snapshot {
    /// The caller supplies only the fragment after the first '#'. Decode it
    /// once. An empty fragment means the document start, even when a heading
    /// composed entirely of punctuation has an empty internal ID.
    public func fragmentPosition(_ fragment: String) -> Int? {
        guard !fragment.isEmpty else { return 0 }
        let decoded = fragment.utf8.contains(37) ? fragment.removingPercentEncoding ?? fragment : fragment
        if decoded.utf8.count <= HeadingSlug.maxID, decoded.utf8.first != 58,
            let p = primaryTargets[decoded] { return p }
        // A normal long URL fragment is already a slug. Avoid re-normalizing
        // megabytes on the main thread. Only a miss needs title conversion.
        let digest = decoded.utf8.count > HeadingSlug.limit ? HeadingSlug.compactID(decoded) : nil
        if let digest, let p = primaryTargets[digest] { return p }
        // Match exact HTML anchors before trying the forgiving title spelling.
        // An existing exact heading keeps its public URL.
        if let p = namedAnchors.position(decoded, digest: digest) { return p }
        let id = MarkdownAdapter.slug(decoded)
        guard !id.isEmpty else { return nil }
        if let p = primaryTargets[id] { return p }
        return spacingVariant(id)
    }

    // Some TOC generators keep the space before a trailing comment, or
    // trim the separator left behind when they strip a final emoji. Match
    // only when the rendered heading actually has the corresponding form.
    // Never rewrite literal hyphens, other fragment types or an exact hit.
    private func spacingVariant(_ id: String) -> Int? {
        guard id.utf8.count <= HeadingSlug.limit else { return nil }
        var base = id, suffix = ""
        if let split = id.lastIndex(of: "-") {
            let n = id[id.index(after: split)...]
            if !n.isEmpty, n.utf8.allSatisfy({ (48...57).contains($0) }) {
                base = String(id[..<split])
                suffix = String(id[split...])
            }
        }
        guard !base.isEmpty else { return nil }
        let space = base.hasSuffix("-")
        let key = (space ? String(base.dropLast()) : base + "-") + suffix
        guard !key.isEmpty, let p = primaryTargets[key], !blocks.isEmpty else { return nil }
        let b = blocks[block(at: p)]
        guard case .heading = b.kind, b.range.length > 0 else { return nil }
        if space {
            return body.character(at: NSMaxRange(b.range) - 1) == 32 ? p : nil
        }
        guard let h = heading(at: block(at: p)), h.title.utf8.count <= 2048,
            let symbol = h.title.last, symbol.unicodeScalars.contains(where: { $0.properties.isEmojiPresentation }),
            h.title.dropLast().last == " " else { return nil }
        return p
    }
}
