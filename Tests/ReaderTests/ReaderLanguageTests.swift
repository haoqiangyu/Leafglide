import XCTest
@testable import ReaderCore

final class ReaderLanguageTests: XCTestCase {
    func testPreferencesAndLegacySettings() {
        XCTAssertNil(ReaderLanguage(rawValue: 0))
        XCTAssertEqual(ReaderLanguage(rawValue: 1), .chinese)
        XCTAssertEqual(ReaderLanguage(rawValue: 2), .english)
        XCTAssertEqual(ReaderLanguage.preferred([]), .english)
    }

    func testBundleLanguages() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let file = root.appendingPathComponent("Resources/Languages.json")
        let registry = try JSONSerialization.jsonObject(with: Data(contentsOf: file))
        let languages = ReaderLanguage.languages(registry)
        func preferred(_ tags: String...) -> String {
            ReaderLanguage.preferred(tags, supported: languages).code
        }
        for language in languages { XCTAssertEqual(preferred(language.code), language.code) }
        XCTAssertEqual(preferred("eo", "pt-BR", "en-US"), "pt")
        XCTAssertEqual(preferred("es-419"), "es")
        XCTAssertEqual(preferred("zh"), "zh-Hans")
        XCTAssertEqual(preferred("zh-Hans-HK"), "zh-Hans")
        for tag in ["zh-TW", "zh_HK", "zh-MO", "zh-Hant-SG"] {
            XCTAssertEqual(preferred(tag, "zh-Hans"), "zh-Hant")
        }
        XCTAssertEqual(preferred("de-AT"), "de")
        XCTAssertEqual(preferred("de-CH"), "de")
        XCTAssertEqual(preferred("ja-JP"), "ja")
        XCTAssertEqual(preferred("ko-KR"), "ko")
        XCTAssertEqual(preferred("no-NO"), "nb")
        for code in ["ar", "ur"] {
            XCTAssertTrue(try XCTUnwrap(languages.first { $0.code == code }).rightToLeft)
        }
        XCTAssertFalse(ReaderLanguage.chinese.rightToLeft)
        XCTAssertEqual(Set(languages).count, languages.count)
    }

    func testPlaceholdersAreIsolatedAndNeverReinterpreted() {
        let path = "notes/{1}/ملاحظات.md"
        let message: ReaderMessage = "Open \(path) in \("Editor")"
        XCTAssertEqual(message.render("{1} · {0}", rtl: false), "Editor · \(path)")
        XCTAssertEqual(message.render("{0} · {1}", rtl: true), "\u{2068}\(path)\u{2069} · \u{2068}Editor\u{2069}")
        XCTAssertEqual(ReaderLanguage.english.text("", message), "Open \(path) in Editor")
    }
}
