import Foundation
import XCTest

@testable import ReaderCore

final class TabNamesTests: XCTestCase {
    func testMatchCaseInNamesAndParents() throws {
        let urls = ["/Docs/Leaf.md", "/Docs/leaf.md", "/Leaf/plan.md"].map { URL(fileURLWithPath: $0) }
        XCTAssertEqual(try JumpQuery.resolveTabs("Leaf", urls: urls, start: "Start"), .matches([0, 1, 2]))
        XCTAssertEqual(try JumpQuery.resolveTabs("Leaf", urls: urls, start: "Start", exact: true), .matches([0, 2]))
    }

    func testOnlyRepeatedNamesShowContext() {
        let a = URL(fileURLWithPath: "/A/资料/报告 100%.md")
        let b = URL(fileURLWithPath: "/B/资料/报告 100%.md")
        let c = URL(fileURLWithPath: "/C/下载/报告 100%.md")
        let unique = URL(fileURLWithPath: "/D/独立.mkd")
        let names = Paths.tabParents([a, c, unique, b])
        XCTAssertEqual(names[a], "A/资料")
        XCTAssertEqual(names[b], "B/资料")
        XCTAssertEqual(names[c], "下载")
        XCTAssertNil(names[unique])
        XCTAssertTrue(Paths.tabParents([a]).isEmpty)
    }

    func testDirectorySuffixRemainsDistinct() {
        let a = URL(fileURLWithPath: "/docs/index.md")
        let b = URL(fileURLWithPath: "/one/docs/index.md")
        let c = URL(fileURLWithPath: "/two/one/docs/index.md")
        let names = Paths.tabParents([a, b, c, c])
        XCTAssertEqual(names[a], "/docs")
        XCTAssertEqual(names[b], "/one/docs")
        XCTAssertEqual(names[c], "/two/one/docs")
    }

    func testCopiesKeepTheirOrderAndOnlyDisambiguateDistinctPaths() {
        let a = URL(fileURLWithPath: "/方案甲/文档/说明.md")
        let b = URL(fileURLWithPath: "/方案乙/文档/说明.md")
        let labels = Paths.tabContexts([a, nil, b, a, b, a])
        XCTAssertEqual(labels.map(\.parent), ["方案甲/文档", nil, "方案乙/文档", "方案甲/文档", "方案乙/文档", "方案甲/文档"])
        XCTAssertEqual(labels.map(\.position), ["1/3", nil, "1/2", "2/3", "2/2", "3/3"])
        let remaining = Paths.tabContexts([a, a])
        XCTAssertEqual(remaining.map(\.parent), [nil, nil])
        XCTAssertEqual(remaining.map(\.position), ["1/2", "2/2"])
        XCTAssertNil(Paths.tabContexts([a]).first?.position)
        XCTAssertTrue(Paths.tabContexts([]).isEmpty)
    }

    func testTabNumberingSurvivesBookmarkPathSpellingChanges() {
        for folder in ["var", "tmp", "etc", "various", "work"] {
            let urls = ["", "/private"].map {
                URL(fileURLWithPath: $0 + "/\(folder)/unavailable/a.md", isDirectory: false)
            }
            let labels = Paths.tabContexts(urls)
            if ["var", "tmp", "etc"].contains(folder) {
                XCTAssertEqual(labels.map(\.position), ["1/2", "2/2"])
                XCTAssertEqual(labels.map(\.parent), [nil, nil])
            } else {
                XCTAssertEqual(labels.map(\.position), [nil, nil])
                XCTAssertNotEqual(labels[0].parent, labels[1].parent)
            }
        }
    }

    func testDisplayPathsNormalizeOnlyDirectoryComponents() {
        let cases = [
            "/work///.notes/../a%2F.md": "/work/a%2F.md",
            "/work/./.archive/..saved/.../a.md": "/work/.archive/..saved/.../a.md",
            "/private/var/tmp/./目录/\u{301}a.md": "/var/tmp/目录/\u{301}a.md",
            "/private/various/a.md": "/private/various/a.md",
            "/test/.hidden/版本.甲/a.md": "/test/.hidden/版本.甲/a.md",
        ]
        for (path, expected) in cases {
            let url = URL(fileURLWithPath: path, isDirectory: false)
            XCTAssertEqual(Paths.displayPath(url), expected)
            XCTAssertEqual(url.path, path)
        }
    }

    func testPathSeparatorsRemainDistinctFromEscapesAndCombiningMarks() {
        let dirs = ["", "/Cafe\u{301}//\u{301}x", "/乙/\u{301}x", "/%2F", "/A #1"]
        let urls = dirs.map { URL(fileURLWithPath: $0 + "/a.md", isDirectory: false) }
        let expected = ["/", "Café/\u{301}x", "乙/\u{301}x", "%2F", "A #1"]
        let recent = Paths.tabParents(urls)
        XCTAssertEqual(urls.compactMap { recent[$0] }, expected)
        XCTAssertEqual(Paths.tabContexts(urls).compactMap(\.parent), expected)
    }

    func testDirectoryHintsMatchExhaustiveSuffixSearch() {
        let dirs = ["/", "/资料/", "/甲/资料/", "/乙/资料/", "/丙/甲/资料/", "/甲/", "/甲/甲/", "/a/", "/A/"]
        let urls = dirs.map { URL(fileURLWithPath: $0 + "README.md", isDirectory: false) }
        let components = urls.map { Array($0.deletingLastPathComponent().pathComponents.reversed()) }
        for mask in 1..<(1 << urls.count) {
            let subset = urls.indices.filter { mask & (1 << $0) != 0 }
            let expected = subset.map { i -> String? in
                guard subset.count > 1 else { return nil }
                let parts = components[i]
                for n in 1...parts.count {
                    let suffix = parts.prefix(n)
                    if !subset.contains(where: { $0 != i && components[$0].starts(with: suffix) }) {
                        return NSString.path(withComponents: Array(suffix.reversed()))
                    }
                }
                return nil
            }
            let files = subset.map { urls[$0] }
            XCTAssertEqual(Paths.tabContexts(files).map(\.parent), expected)
            let recent = Paths.tabParents(files)
            XCTAssertEqual(files.map { recent[$0] }, expected)
        }
    }

    func testFileIdentityTracksLinksAndAtomicReplacements() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let a = folder.appendingPathComponent("source 100%.md")
        let b = folder.appendingPathComponent("同一份.markdown")
        let c = folder.appendingPathComponent("快捷方式.mkd")
        XCTAssertNil(Paths.FileID(a))
        try Data("First".utf8).write(to: a)
        try FileManager.default.linkItem(at: a, to: b)
        try FileManager.default.createSymbolicLink(at: c, withDestinationURL: a)
        let original = try XCTUnwrap(Paths.FileID(a))
        XCTAssertEqual(Paths.FileID(b), original)
        XCTAssertEqual(Paths.FileID(c), original)
        try Data("New".utf8).write(to: a, options: .atomic)
        XCTAssertNotEqual(Paths.FileID(a), original)
        XCTAssertEqual(Paths.FileID(b), original)
        XCTAssertEqual(Paths.FileID(a), Paths.FileID(c))
    }
}

extension TabNamesTests {
    func testTabSearchPrefersNamesAndRetainsOrderAcrossFolders() throws {
        let urls = ["/Report/x.md", "/A/My Report.md", "/B/Report 3.md", "/A/Report", "/D/Report 1.md"]
            .map { URL(fileURLWithPath: $0) }
        XCTAssertEqual(
            try JumpQuery.resolveTabs("REPORT", urls: urls, start: "Start"),
            .matches([3, 2, 4, 1, 0]))
        XCTAssertEqual(try JumpQuery.resolveTabs(" 3  /b/ ", urls: urls, start: "Start"), .matches([2]))
    }

    func testTabSearchAcceptsUnicodeAndDoesNotParseLineNumbers() throws {
        let urls: [URL?] = [
            nil, URL(fileURLWithPath: "/设计组/本周/Café 预算：12.md"),
            URL(fileURLWithPath: "/研发组/本周/Cafe 预算.md"),
        ]
        XCTAssertEqual(try JumpQuery.resolveTabs("研发组 ｃＡＦＥ", urls: urls, start: "Start"), .matches([2]))
        XCTAssertEqual(try JumpQuery.resolveTabs(":12", urls: urls, start: "Start"), .matches([1]))
        XCTAssertEqual(try JumpQuery.resolveTabs("start", urls: urls, start: "Start"), .matches([0]))
        XCTAssertEqual(try JumpQuery.resolveTabs("  ", urls: urls, start: "Start"), .all)
    }

    func testTabSearchCancellationAndLargePaste() throws {
        let urls = [URL?](repeating: nil, count: 300)
        var calls = 0
        XCTAssertThrowsError(
            try JumpQuery.resolveTabs("name", urls: urls, start: "Start") {
                calls += 1
                return calls == 4
            }
        ) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertEqual(
            try JumpQuery.resolveTabs(
                String(repeating: "x ", count: 100_000), urls: urls,
                start: "Start"), .matches([]))
    }
}

extension TabNamesTests {
    func testLongRepeatedTermsKeepCompletePhraseRanking() throws {
        let phrase = Array(repeating: "report", count: 12).joined(separator: " ")
        let urls = ["/report/budget.md", "/A/report.md", "/B/\(phrase) 1.md", "/D/\(phrase)"]
            .map { URL(fileURLWithPath: $0) }
        XCTAssertEqual(try JumpQuery.resolveTabs(phrase, urls: urls, start: "Start"), .matches([3, 2, 1, 0]))
    }

    func testRecentSearchCombinesFolderAndNameWithoutReorderingTies() throws {
        let urls = ["/研发组/本周/Café 预算 90%.md", "/设计组/本周/Cafe 预算 90%.md",
                    "/研发组/上周/Cafe 预算 90%.md"].map { URL(fileURLWithPath: $0) }
        let repeated = String(repeating: "ＣＡＦＥ café 预算 90% ", count: 300)
        XCTAssertEqual(try JumpQuery.resolveTabs(repeated + "研发组", urls: urls, start: "Start"), .matches([0, 2]))
        XCTAssertEqual(try JumpQuery.resolveTabs(repeated + "本周 设计组", urls: urls, start: "Start"), .matches([1]))
        XCTAssertEqual(try JumpQuery.resolveTabs(repeated + "未知", urls: urls, start: "Start"), .matches([]))
    }

    func testCancelWhileSplittingLongSearchBeforeReadingRows() {
        var calls = 0
        XCTAssertThrowsError(try JumpQuery.resolveTabs(String(repeating: "a ", count: 4096), urls: [], start: "Start") {
            calls += 1
            return calls == 3
        }) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertEqual(calls, 3)
    }
}
