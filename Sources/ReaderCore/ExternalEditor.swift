import Foundation

/// The preference belongs to this reader. Never change Launch Services defaults
/// or resolve a missing editor by looking up another copy with the same ID.
public struct ExternalEditor: Codable {
    public enum Issue: Error { case reader, unavailable }
    public private(set) var application: Reference
    public let identifier: String
    public var name: String { application.url.deletingPathExtension().lastPathComponent }

    public init(choosing url: URL) throws {
        identifier = try Self.check(url)
        application = Reference(url)
    }

    public mutating func resolve() throws -> Scope {
        let scope = application.access()
        guard try Self.check(scope.url) == identifier else { throw Issue.unavailable }
        return scope
    }

    private static func check(_ url: URL) throws -> String {
        // Read the current bundle on disk. Bundle(url:) can cache the identity
        // of an application that used to occupy the same path.
        // The sandbox permits Launch Services to open an app even when
        // access(X_OK) denies executing its binary inside this process.
        guard url.isFileURL, url.pathExtension.lowercased() == "app",
            let info = CFBundleCopyInfoDictionaryForURL(url as CFURL) as? [String: Any],
            info["CFBundlePackageType"] as? String == "APPL",
            let id = info["CFBundleIdentifier"] as? String, !id.isEmpty,
            let binary = info["CFBundleExecutable"] as? String, !binary.isEmpty, !binary.contains("/"),
            binary != ".", binary != "..",
            let attributes = try? FileManager.default.attributesOfItem(
                atPath: url.appendingPathComponent("Contents/MacOS").appendingPathComponent(binary)
                    .resolvingSymlinksInPath().path),
            attributes[.type] as? FileAttributeType == .typeRegular,
            let mode = attributes[.posixPermissions] as? NSNumber, mode.intValue & 0o111 != 0
        else { throw Issue.unavailable }
        let readerIDs = ["app.leafglide.reader", "app.leafglide.bench", Bundle.main.bundleIdentifier ?? ""]
        guard !readerIDs.contains(where: { $0.caseInsensitiveCompare(id) == .orderedSame }),
            url.resolvingSymlinksInPath().standardizedFileURL
                != Bundle.main.bundleURL.resolvingSymlinksInPath().standardizedFileURL
        else { throw Issue.reader }
        return id
    }
}
