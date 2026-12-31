import Foundation
import ReaderCore

/// One disclosure / permission covers a single origin, never a suffix.
public struct RemoteImageSite: Hashable {
    public let secure: Bool
    public let address: String

    public init?(_ url: URL) {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
            url.user == nil, url.password == nil, let host = url.host?.lowercased(), !host.isEmpty,
            host.utf8.count <= 253, url.port.map({ (1...65535).contains($0) }) ?? true
        else { return nil }
        let name: String
        if host.contains(":") {
            guard validIPv6Address(host) else { return nil }
            name = "[\(host)]"
        } else {
            guard host.split(separator: ".", omittingEmptySubsequences: false).allSatisfy({ label in
                (1...63).contains(label.utf8.count) && label.first != "-" && label.last != "-"
                    && label.utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) || $0 == 45 }
            }) else { return nil }
            name = host
        }
        secure = scheme == "https"
        if let port = url.port, port != (secure ? 443 : 80) {
            address = "\(name):\(port)"
        } else {
            address = name
        }
    }

    public static func trustedAddress(_ input: String) -> String? {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.utf8.count <= 1024, !value.contains(where: { "/?#@%\\*".contains($0) }),
            !value.hasSuffix(":"), let url = URL(string: "https://" + value) else { return nil }
        return Self(url)?.address
    }
}

private func validIPv6Address(_ host: String) -> Bool {
    var address = in6_addr()
    return inet_pton(AF_INET6, host, &address) == 1
}

public struct RemoteImagePolicy: Equatable, Codable {
    public enum Mode: String, Codable { case manual, trusted, allHTTPS }
    public var mode: Mode
    public var trusted = Set<String>()

    public init(mode: Mode = .manual) { self.mode = mode }

    public func allows(_ site: RemoteImageSite) -> Bool {
        site.secure && (mode == .allHTTPS || (mode == .trusted && trusted.contains(site.address)))
    }

    public mutating func trust(_ address: String) {
        guard let normalized = RemoteImageSite.trustedAddress(address) else { return }
        trusted.insert(normalized)
        if mode == .manual { mode = .trusted }
    }
}

/// Count parsed Markdown/HTML images, not URLs in code or normal links.
/// The caller runs this once per displayed snapshot, off the main thread.
public struct RemoteImageCatalog {
    public let revision: UUID
    public private(set) var counts: [RemoteImageSite: Int] = [:]
    public let sites: [RemoteImageSite]

    public init?(_ document: Snapshot, cancelled: () -> Bool = { false }) {
        revision = document.revision
        for block in document.blocks {
            if cancelled() { return nil }
            for span in block.spans {
                guard case .image(let value) = span.style else { continue }
                if cancelled() { return nil }
                guard value.utf8.count <= 16384,
                    value.hasPrefix("h") || value.hasPrefix("H"),
                    let url = URL(string: value), let site = RemoteImageSite(url) else { continue }
                counts[site, default: 0] += 1
            }
        }
        sites = counts.keys.sorted { a, b in
            a.secure != b.secure ? a.secure : a.address < b.address
        }
    }
}
