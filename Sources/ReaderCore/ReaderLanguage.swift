import Foundation
import os

/// The numeric identifiers are stored in v1 preferences. Zero follows macOS.
public struct ReaderLanguage: RawRepresentable, CaseIterable, Hashable, Sendable {
    public let rawValue: Int
    public let code: String
    public let name: String
    public let rightToLeft: Bool
    private let catalog: OSAllocatedUnfairLock<[String: String]?>

    private init(_ id: Int, _ code: String, _ name: String) {
        rawValue = id
        self.code = code
        self.name = name
        rightToLeft = Locale.Language(identifier: code).characterDirection == .rightToLeft
        catalog = OSAllocatedUnfairLock(initialState: nil)
    }

    public static func == (lhs: Self, rhs: Self) -> Bool { lhs.rawValue == rhs.rawValue }
    public func hash(into hasher: inout Hasher) { hasher.combine(rawValue) }

    // Both built-in languages also work in SwiftPM tools without an app bundle.
    public static let chinese = Self(1, "zh-Hans", "简体中文")
    public static let english = Self(2, "en", "English")
    public static let allCases = languages(Bundle.main.infoDictionary?["LeafglideLanguages"])
    private static let byID = Dictionary(uniqueKeysWithValues: allCases.map { ($0.rawValue, $0) })
    public static let system = preferred(Locale.preferredLanguages)

    public init?(rawValue: Int) {
        guard let language = Self.byID[rawValue] else { return nil }
        self = language
    }

    static func languages(_ registry: Any?) -> [Self] {
        guard let entries = registry as? [[String: Any]] else { return [.chinese, .english] }
        return entries.compactMap { entry in
            guard let id = entry["id"] as? Int, let code = entry["code"] as? String,
                  let name = entry["name"] as? String else { return nil }
            return Self(id, code, name)
        }
    }

    static func preferred(_ preferences: [String], supported: [Self] = allCases) -> Self {
        for tag in preferences {
            let locale = Locale(identifier: tag).language
            guard let code = locale.languageCode?.identifier else { continue }
            if let script = locale.script?.identifier,
               let match = supported.first(where: { $0.code == code + "-" + script }) { return match }
            if let match = supported.first(where: { $0.code == code }) { return match }
            if code == "zh" { return .chinese }
        }
        return .english
    }

    public var guide: URL? {
        guard let resources = Bundle.main.resourceURL else { return nil }
        let path: String
        switch self {
        case .chinese: path = "使用指南.md"
        case .english: path = "Getting Started.md"
        default:
            // Bundle's localized name lookup can miss decomposed accents on disk.
            path = code + ".lproj/" + text("使用指南", "User guide") + ".md"
        }
        let url = resources.appendingPathComponent(path, isDirectory: false)
        if FileManager.default.isReadableFile(atPath: url.path) { return url }
        return self == .english ? nil : ReaderLanguage.english.guide
    }

    // Each process reads only its own signed resources. Share a lazy cache across
    // all copies of this language, including background preview and search jobs.
    private func translation(for key: String) -> String? {
        catalog.withLock { table in
            if table == nil {
                let file = Bundle.main.resourceURL?.appendingPathComponent(code + ".lproj/Leafglide.json")
                table = file.flatMap { try? Data(contentsOf: $0) }
                    .flatMap { try? JSONDecoder().decode([String: String].self, from: $0) } ?? [:]
            }
            return table?[key]
        }
    }

    public func text(_ chinese: String, _ english: ReaderMessage) -> String {
        if self == .chinese { return chinese }
        let translation = self == .english ? nil : translation(for: english.key)
        return english.render(translation ?? english.key, rtl: rightToLeft)
    }
}

/// Keep runtime values (including document text and paths) out of catalog keys.
/// Translations can reorder arguments. Never interpret a value as another slot.
public struct ReaderMessage: ExpressibleByStringInterpolation {
    fileprivate let key: String
    private let values: [String]

    public init(stringLiteral value: String) {
        key = value
        values = []
    }
    public init(stringInterpolation parts: StringInterpolation) {
        key = parts.key
        values = parts.values
    }
    public struct StringInterpolation: StringInterpolationProtocol {
        fileprivate var key = ""
        fileprivate var values = [String]()
        public init(literalCapacity: Int, interpolationCount: Int) {
            key.reserveCapacity(literalCapacity + 3 * interpolationCount)
            values.reserveCapacity(interpolationCount)
        }
        public mutating func appendLiteral(_ literal: String) { key += literal }
        public mutating func appendInterpolation<T>(_ value: T) {
            key += "{\(values.count)}"
            values.append(String(describing: value))
        }
    }

    func render(_ pattern: String, rtl: Bool) -> String {
        guard !values.isEmpty else { return pattern }
        var result = ""
        var rest = pattern[...]
        while let start = rest.firstIndex(of: "{"), let end = rest[start...].firstIndex(of: "}"),
              let index = Int(rest[rest.index(after: start)..<end]), values.indices.contains(index) {
            result += rest[..<start]
            result += rtl ? "\u{2068}" + values[index] + "\u{2069}" : values[index]
            rest = rest[rest.index(after: end)...]
        }
        return result + rest
    }
}
