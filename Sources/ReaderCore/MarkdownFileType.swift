import Foundation
import UniformTypeIdentifiers

/// Finder changes its default application by content type. Display aliases
/// together and never fall through to a less specific alternative type.
public struct MarkdownFileType: Identifiable, Equatable {
    public let type: UTType?
    public private(set) var suffixes: [String]
    public var id: String { type?.identifier ?? "unavailable-\(suffixes[0])" }

    public static func resolve(_ suffix: String) -> UTType? {
        let key = suffix.lowercased()
        // For a dynamic UTI, unconstrained tag lookup and a file URL can
        // yield different identifiers. Use the preferred file type.
        guard Paths.extensions.contains(key), let type = UTType(filenameExtension: key),
            accepts(key, identifier: type.identifier, suffixes: type.tags[.filenameExtension] ?? [],
                    text: type.conforms(to: .plainText), dynamic: type.isDynamic)
        else { return nil }
        return type
    }

    static func accepts(_ key: String, identifier: String, suffixes: [String], text: Bool, dynamic: Bool) -> Bool {
        let tags = Set(suffixes.map { $0.lowercased() })
        guard tags.contains(key), tags.isSubset(of: Paths.extensions),
            ![UTType.plainText, .text, .data, .item, .sourceCode, .content].contains(where: {
                $0.identifier == identifier
            }) else { return false }
        if dynamic { return tags.count == 1 }
        return text || identifier == "net.daringfireball.markdown" || identifier == "public.markdown"
    }

    public static func groups(resolve lookup: (String) -> UTType? = resolve) -> [Self] {
        var rows = [Self]()
        for suffix in Paths.extensions {
            let type = lookup(suffix)
            if let type, let index = rows.firstIndex(where: { $0.type == type }) {
                rows[index].suffixes.append(suffix)
            } else {
                rows.append(Self(type: type, suffixes: [suffix]))
            }
        }
        return rows
    }
}
