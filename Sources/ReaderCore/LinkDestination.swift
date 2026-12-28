import Foundation

extension Paths {
    public enum LinkDestination: Equatable {
        case document(URL)
        case reveal(URL)
        case system(URL)
        case confirm(URL)
        case blocked, remoteFile, invalid
    }

    fileprivate static let serverSchemes: Set<String> = [
        "smb", "cifs", "ftp", "ftps", "sftp", "afp", "ssh", "nfs", "telnet", "vnc", "webdav", "webdavs",
    ]

    // This policy is only for explicit user actions. Never pass the result
    // to image loading, parser workers or the Quick Look extension.
    public static func linkDestination(_ value: String, relativeTo document: URL) -> LinkDestination {
        guard !value.isEmpty, value.utf8.count <= 16384, !value.hasPrefix("//"),
            !value.unicodeScalars.contains(where: unsafeForDisplay) else { return .invalid }
        let url: URL
        if let colon = value.utf8.firstIndex(of: 58),
            !value.utf8[..<colon].contains(where: { $0 == 47 || $0 == 35 || $0 == 63 }) {
            let scheme = String(value[..<colon]).lowercased()
            switch scheme {
            case "javascript", "vbscript", "data", "blob", "about", "command", "jar", "shell", "x-apple.script":
                return .blocked
            case "file":
                var path = pathPart(value).dropFirst(5)
                if path.hasPrefix("//") {
                    path = path.dropFirst(2)
                    let host = path.prefix { $0 != "/" }
                    guard host.isEmpty || host.lowercased() == "localhost" else { return .remoteFile }
                    path = path.dropFirst(host.count)
                }
                guard path.hasPrefix("/"), let decoded = path.removingPercentEncoding,
                    !decoded.hasPrefix("//"), !decoded.unicodeScalars.contains(where: unsafeForDisplay) else { return .invalid }
                url = URL(fileURLWithPath: decoded).standardizedFileURL
            default:
                return externalDestination(value, scheme: scheme)
            }
        } else {
            guard let resolved = resolve(value, relativeTo: document), resolved.isFileURL else { return .invalid }
            url = resolved
        }
        if url == document || (!url.hasDirectoryPath && extensions.contains(url.pathExtension.lowercased())) {
            return .document(url)
        }
        return .reveal(url)
    }

    // Foundation can double-encode an existing %20 when it also has to
    // encode non-ASCII text. Preserve escapes in mixed paths and queries.
    private static func externalURL(_ value: String) -> URL? {
        if !value.contains("%") { return URL(string: value) }
        let allowed = CharacterSet.urlFragmentAllowed.union(CharacterSet(charactersIn: "%#[]"))
        guard let encoded = value.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
        return URL(string: encoded, encodingInvalidCharacters: false)
    }

    private static func externalDestination(_ value: String, scheme: String) -> LinkDestination {
        guard !scheme.isEmpty, !value.contains("\\"), let decoded = value.removingPercentEncoding,
            !decoded.unicodeScalars.contains(where: unsafeForDisplay),
            let url = externalURL(value), url.scheme?.lowercased() == scheme, !url.isFileURL,
            url.user == nil, url.password == nil, value.utf8.count > scheme.utf8.count + 1
        else { return .invalid }
        switch scheme {
        case "https", "http":
            guard url.host?.isEmpty == false else { return .invalid }
            return .system(url)
        case "mailto", "tel", "sms":
            guard url.host == nil, !url.path.isEmpty || (scheme == "mailto" && url.query != nil)
            else { return .invalid }
            return .system(url)
        default:
            if serverSchemes.contains(scheme), url.host?.isEmpty != false { return .invalid }
            return .confirm(url)
        }
    }

    // Keep formatting controls in the original copyable link only. In a
    // tooltip they can reorder a filename or introduce a fake second line.
    static func unsafeForDisplay(_ scalar: Unicode.Scalar) -> Bool {
        scalar.properties.isBidiControl || scalar.properties.generalCategory == .control
            || scalar.value == 0x2028 || scalar.value == 0x2029
    }

    public static func linkPreview(_ value: String, limit: Int = 240) -> String {
        let prefix = value.unicodeScalars.prefix(limit)
        var result = ""
        for scalar in prefix {
            result.unicodeScalars.append(unsafeForDisplay(scalar) ? "�" : scalar)
        }
        return prefix.endIndex == value.endIndex ? result : result + "…"
    }
}

/// Transient permission for an unchanged document in a single tab. Server
/// connections always ask, even if the application also handles other URLs.
public struct LinkApproval: Hashable {
    private let revision: UUID
    private let scheme: String
    private let application: URL

    public init?(revision: UUID, url: URL, application: URL) {
        guard let scheme = url.scheme?.lowercased(),
            !Paths.serverSchemes.contains(scheme), scheme != "shortcuts", scheme.utf8.count <= 32
        else { return nil }
        self.revision = revision
        self.scheme = scheme
        self.application = application
    }
}
