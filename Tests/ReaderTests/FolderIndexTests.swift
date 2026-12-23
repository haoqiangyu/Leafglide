import Darwin
import Foundation
import ReaderCore
import XCTest

final class FolderIndexTests: XCTestCase {
    private let fm = FileManager.default
    private func directory() throws -> URL {
        let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: dir) }
        return dir
    }
    private func scan(
        _ root: URL, _ index: Tree.Index = .init(), expanded: Set<URL> = [], hidden: Bool = false,
        query: String = ""
    ) throws -> Tree.Result {
        try Tree.snapshot(
            root, expanded: expanded, hidden: hidden, filter: query, index: index, cancelled: { false })
    }
    func testSelectionAmongRepeatedNamesAndBookmarkPaths() throws {
        let dir = try directory()
        let privatePath = dir.path.hasPrefix("/private/") ? dir.path : "/private" + dir.path
        let roots = [privatePath, String(privatePath.dropFirst("/private".count))].map {
            URL(fileURLWithPath: $0, isDirectory: true)
        }
        XCTAssertTrue(Paths.same(roots[0], roots[1]))
        let names = ["第 1 组", "第 2 组/观测 # % ? 👋", "第 3 组/观测 # % ? 👋"]
        for name in names {
            let sub = dir.appendingPathComponent(name, isDirectory: true)
            try fm.createDirectory(at: sub, withIntermediateDirectories: true)
            try Data().write(to: sub.appendingPathComponent("README.md"))
        }
        try Data().write(to: dir.appendingPathComponent("README.md"))
        for root in roots {
            let rows = try scan(root, query: "README").rows
            XCTAssertEqual(rows.count, 4)
            for base in roots {
                for (index, name) in ([""] + names).enumerated() {
                    let parent = name.isEmpty ? base : base.appendingPathComponent(name, isDirectory: true)
                    let file = parent.appendingPathComponent("README.md", isDirectory: false)
                    XCTAssertEqual(Tree.index(of: file, in: rows, root: root), index)
                    XCTAssertTrue(Paths.same(rows[index].url, file))
                }
                for dots in ["./", "第 1 组/../"] {
                    let file = base.appendingPathComponent(dots + names[2] + "/README.md", isDirectory: false)
                    XCTAssertEqual(Tree.index(of: file, in: rows, root: root), 3)
                }
                let adjacent = base.deletingLastPathComponent().appendingPathComponent("README.md")
                XCTAssertNil(Tree.index(of: adjacent, in: rows, root: root))
            }
        }
    }

    func testSelectionDoesNotGuessWhenTheParentIsMissing() throws {
        let dir = try directory()
        let sub = dir.appendingPathComponent("Reports", isDirectory: true)
        try fm.createDirectory(at: sub, withIntermediateDirectories: true)
        try Data().write(to: dir.appendingPathComponent("README.md"))
        let rows = try scan(dir).rows
        XCTAssertNil(Tree.index(of: sub, in: rows, root: dir))
        XCTAssertNil(Tree.index(of: sub.appendingPathComponent("README.md"), in: rows, root: dir))
        XCTAssertNil(Tree.index(of: dir.appendingPathComponent("readme.md"), in: rows, root: dir))
        XCTAssertNil(Tree.index(of: sub, in: [], root: dir))
    }

    func testEmptyBranchesDisappearFromBrowsingAndSearch() throws {
        let root = try directory()
        let docs = root.appendingPathComponent("docs", isDirectory: true)
        let nested = docs.appendingPathComponent("nested", isDirectory: true)
        for name in ["empty", "notes", "docs/nested", "docs/hidden", "ignored/node_modules"] {
            try fm.createDirectory(at: root.appendingPathComponent(name), withIntermediateDirectories: true)
        }
        for file in ["notes/read.txt", "docs/hidden/.draft.md", "ignored/node_modules/read.md"] {
            try Data().write(to: root.appendingPathComponent(file))
        }
        let initial = try scan(root)
        XCTAssertTrue(initial.rows.isEmpty)
        XCTAssertTrue(initial.directories.contains(nested))
        XCTAssertTrue(try scan(root, initial.index, query: "docs").rows.isEmpty)
        XCTAssertEqual(try scan(root, initial.index, expanded: [docs], hidden: true).rows.map(\.name), ["docs", "hidden"])
        let file = nested.appendingPathComponent("now.MARKDOWN")
        try Data().write(to: file)
        let updated = try scan(root, initial.index)
        XCTAssertEqual(updated.rows.map(\.name), ["docs"])
        XCTAssertEqual(try scan(root, updated.index, query: "nest").rows.map(\.name), ["nested"])
        let expanded = try scan(root, updated.index, expanded: [docs, nested])
        XCTAssertEqual(expanded.rows.map(\.url), [docs, nested, file])
        try fm.removeItem(at: file)
        XCTAssertTrue(try scan(root, expanded.index, expanded: [docs, nested]).rows.isEmpty)
    }

    func testNamesOnlyAndHiddenSettingWithWarmIndex() throws {
        let dir = try directory()
        let sub = dir.appendingPathComponent("Z", isDirectory: true)
        try fm.createDirectory(at: sub, withIntermediateDirectories: true)
        for item in ["file10.md", "file2.MD", ".private.md", "Z/中文.mkd", "file1.txt"] {
            try Data("never-match-body".utf8).write(to: dir.appendingPathComponent(item))
        }
        let start = try scan(dir)
        XCTAssertEqual(start.rows.map(\.name), ["Z", "file2.MD", "file10.md"])
        XCTAssertEqual(start.directories, [dir, sub])
        let expanded = try scan(dir, start.index, expanded: [sub], hidden: true)
        XCTAssertEqual(expanded.rows.map(\.level), [0, 1, 0, 0, 0])
        XCTAssertTrue(expanded.rows.contains { $0.name == ".private.md" })
        let filtered = try scan(dir, expanded.index, query: "中")
        XCTAssertEqual(filtered.rows.map(\.name), ["中文.mkd"])
        XCTAssertEqual(filtered.directories, [dir, sub])
        XCTAssertTrue(try scan(dir, filtered.index, query: "never-match-body").rows.isEmpty)
        XCTAssertTrue(try scan(dir, filtered.index, query: "private").rows.isEmpty)
    }
    func testReplacedFolderDoesNotReuseOldNames() throws {
        let dir = try directory()
        let sub = dir.appendingPathComponent("docs", isDirectory: true)
        try fm.createDirectory(at: sub, withIntermediateDirectories: true)
        try Data().write(to: sub.appendingPathComponent("first.md"))
        let before = try scan(dir, query: ".md")
        try fm.moveItem(at: sub, to: dir.appendingPathComponent(".trash", isDirectory: true))
        try fm.createDirectory(at: sub, withIntermediateDirectories: true)
        try Data().write(to: sub.appendingPathComponent("second.md"))
        var after = try scan(dir, before.index, query: ".md").index
        XCTAssertEqual(try scan(dir, after, query: ".md").rows.map(\.name), ["second.md"])
        after.invalidate(sub)
        let collapsed = try scan(dir, after)
        XCTAssertEqual(collapsed.directories, [dir, sub])
        XCTAssertEqual(collapsed.index.count, 2)
        try fm.removeItem(at: sub)
        XCTAssertTrue(try scan(dir, collapsed.index).rows.isEmpty)
    }
    func testCancellationWhileWalkingAndReusingNames() throws {
        let root = try directory()
        let dir = root.appendingPathComponent("sub", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        for i in 0..<400 { try Data().write(to: dir.appendingPathComponent("file \(i).md")) }
        let full = try scan(root, query: "md")
        for index in [Tree.Index(), full.index] {
            var checks = 0
            XCTAssertThrowsError(
                try Tree.snapshot(
                    root, expanded: [], hidden: false, filter: "absent", index: index,
                    cancelled: {
                        checks += 1
                        return checks >= 100
                    })
            ) { XCTAssertTrue($0 is CancellationError) }
            XCTAssertEqual(checks, 100)
        }
        XCTAssertEqual(try scan(root, full.index, query: "md").rows.count, 400)
    }
    func testBoundedWatchersAndCacheDoNotLimitMatches() throws {
        let root = try directory()
        for i in 0..<300 {
            let sub = root.appendingPathComponent("docs \(i)", isDirectory: true)
            try fm.createDirectory(at: sub, withIntermediateDirectories: true)
            try Data().write(to: sub.appendingPathComponent("hit.md"))
        }
        let match = try scan(root, query: "HIT")
        XCTAssertEqual(match.directories.count, Tree.watchLimit)
        XCTAssertTrue(match.limitedMonitoring)
        XCTAssertFalse(match.truncated)
        XCTAssertEqual(match.rows.count, 300)
        XCTAssertLessThan(match.index.count, 600)
        let reset = try scan(root, match.index)
        XCTAssertTrue(reset.limitedMonitoring)
        XCTAssertEqual(reset.directories.count, Tree.watchLimit)
        XCTAssertEqual(reset.rows.count, 300)
        XCTAssertLessThan(reset.index.count, 600)
    }
    func testVeryWideDirectoryKeepsSortedPrefixAndFindsLateMatches() throws {
        let root = try directory()
        for i in (0...20_050).reversed() {
            let url = root.appendingPathComponent("n\(i).md", isDirectory: false)
            let fd = Darwin.open(url.path, O_CREAT | O_EXCL | O_WRONLY, 0o600)
            guard fd >= 0 else { throw CocoaError(.fileWriteUnknown) }
            Darwin.close(fd)
        }
        let wide = try scan(root)
        XCTAssertEqual(wide.rows.count, 10_000)
        XCTAssertEqual(wide.rows.first?.name, "n0.md")
        XCTAssertEqual(wide.rows.last?.name, "n9999.md")
        XCTAssertTrue(wide.truncated)
        XCTAssertEqual(wide.index.count, 0)
        let single = try scan(root, wide.index, query: "n20050")
        XCTAssertEqual(single.rows.map(\.name), ["n20050.md"])
        XCTAssertFalse(single.truncated)
        XCTAssertEqual(single.index.count, 0)
        let many = try scan(root, single.index, query: ".MD")
        XCTAssertTrue(many.truncated)
        XCTAssertEqual(many.rows.last?.name, "n9999.md")
    }
    func testLinksAndPackagesDoNotEscapeTheTree() throws {
        let root = try directory()
        let outside = try directory()
        let dest = outside.appendingPathComponent("linked.md")
        try Data().write(to: dest)
        try fm.createSymbolicLink(at: root.appendingPathComponent("alias.md"), withDestinationURL: dest)
        try fm.createSymbolicLink(at: root.appendingPathComponent("loop.md"), withDestinationURL: root)
        try fm.createSymbolicLink(at: root.appendingPathComponent("linked"), withDestinationURL: outside)
        let app = root.appendingPathComponent("skip.app", isDirectory: true)
        try fm.createDirectory(at: app, withIntermediateDirectories: true)
        try Data().write(to: app.appendingPathComponent("internal.md"))
        XCTAssertTrue(try scan(root, hidden: true, query: "md").rows.isEmpty)
        XCTAssertThrowsError(try scan(root.appendingPathComponent("missing", isDirectory: true)))
    }
}

extension FolderIndexTests {
    func testFilterPrioritizesFullNamesAndStemsWithoutChangingBrowseOrder() throws {
        let dir = try directory()
        for path in [
            "A/old log.md", "A/LOG.mkd", "B/log 10.md", "B/log 2.md", "Log/other.md",
            "Log files/absent.md", "log.md", "log.md.markdown",
        ] {
            let file = dir.appendingPathComponent(path)
            try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data().write(to: file)
        }
        let results = try scan(dir, query: "log")
        XCTAssertEqual(
            results.rows.map(\.name),
            [
                "log.md", "LOG.mkd", "Log", "log 2.md", "log 10.md", "log.md.markdown", "Log files", "old log.md",
            ])
        let full = try scan(dir, results.index, query: "LOG.MD")
        XCTAssertEqual(full.rows.map(\.name), ["log.md", "log.md.markdown", "old log.md"])
        let root = try scan(dir, full.index)
        XCTAssertEqual(root.rows.map(\.name), ["A", "B", "Log", "Log files", "log.md", "log.md.markdown"])
    }

    func testFilterKeepsSameFirstFileWhenExtensionIsIncluded() throws {
        let dir = try directory()
        try fm.createDirectory(at: dir.appendingPathComponent("A"), withIntermediateDirectories: true)
        let root = dir.appendingPathComponent("潮汐.md")
        let nested = dir.appendingPathComponent("A/潮汐.md")
        try Data().write(to: root)
        try Data().write(to: nested)
        for term in ["潮汐", "潮汐.MD"] {
            XCTAssertEqual(try scan(dir, query: term).rows.map(\.url), [root, nested])
        }
    }

    func testFilterRanksCanonicalMatchesAndKeepsDistinctPaths() throws {
        let dir = try directory()
        for path in ["A/👩🏽‍💻-é.mdown", "B/e\u{301}.markdown", "C/É.md", "É.年报.md"] {
            let file = dir.appendingPathComponent(path)
            try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data().write(to: file)
        }
        let result = try scan(dir, query: "é")
        XCTAssertEqual(result.rows.map(\.name), ["é.markdown", "É.md", "É.年报.md", "👩🏽‍💻-é.mdown"])
        XCTAssertEqual(Set(result.rows.map(\.url)).count, 4)
    }
}

extension FolderIndexTests {
    func testExactMatchesBeyondLimitDisplacePartialNames() throws {
        let dir = try directory()
        let bulk = dir.appendingPathComponent("A", isDirectory: true)
        let nested = dir.appendingPathComponent("Z", isDirectory: true)
        for folder in [bulk, nested] { try fm.createDirectory(at: folder, withIntermediateDirectories: true) }
        for n in 1...20_035 {
            let item = bulk.appendingPathComponent("archive \(n) log.md", isDirectory: false)
            let fd = Darwin.open(item.path, O_CREAT | O_EXCL | O_WRONLY, 0o600)
            guard fd >= 0 else { throw CocoaError(.fileWriteUnknown) }
            Darwin.close(fd)
        }
        let exact = [dir, bulk, nested].map { $0.appendingPathComponent("log.md", isDirectory: false) }
        for url in exact { try Data().write(to: url) }
        try Data().write(to: nested.appendingPathComponent("log 2.md"))
        for query in ["log", "LOG.MD"] {
            let result = try scan(dir, query: query)
            XCTAssertTrue(result.truncated)
            XCTAssertEqual(result.rows.count, Tree.rowLimit)
            XCTAssertEqual(result.rows.prefix(3).map(\.url), exact)
            XCTAssertEqual(result.rows[3].name, query == "log" ? "log 2.md" : "archive 1 log.md")
            XCTAssertEqual(result.rows.last?.name, query == "log" ? "archive 9996 log.md" : "archive 9997 log.md")
        }
    }

    func testDeferredPathsPreserveLiteralComponentsAndFolderType() throws {
        let dir = try directory()
        let nested = dir.appendingPathComponent("本月 100% # 📚", isDirectory: true)
        try fm.createDirectory(at: nested, withIntermediateDirectories: true)
        let file = nested.appendingPathComponent("文档%23 🍃 #1?.md", isDirectory: false)
        try Data().write(to: file)
        var monitored = [URL]()
        let result = try Tree.snapshot(
            dir, expanded: [nested], hidden: false, filter: "", willMonitor: { monitored.append($0) },
            cancelled: { false })
        XCTAssertEqual(monitored, [dir, nested])
        XCTAssertEqual(result.rows.map(\.id), [nested, file])
        XCTAssertEqual(result.rows.map(\.directory), [dir, nested])
        XCTAssertEqual(result.rows.map { $0.url.hasDirectoryPath }, [true, false])
    }
}

extension FolderIndexTests {
    func testCancelledDirectoryScansRetireUnpublishedWatches() throws {
        let dir = try directory()
        var info = stat()
        XCTAssertEqual(stat(dir.path, &info), 0)
        func openHandles() -> Int {
            var count = 0
            for fd: Int32 in 0..<min(getdtablesize(), 4096) {
                var current = stat()
                if fstat(fd, &current) == 0 && current.st_dev == info.st_dev && current.st_ino == info.st_ino {
                    count += 1
                }
            }
            return count
        }
        let initial = openHandles()
        autoreleasepool {
            var watches = [FileWatch]()
            for _ in 0..<32 { watches.append(FileWatch(dir, directory: true) { _ in }) }
            withExtendedLifetime(watches) { XCTAssertEqual(openHandles(), initial + 32) }
            // The operation was superseded before it could publish or explicitly stop the watches.
        }
        let deadline = Date().addingTimeInterval(3)
        while openHandles() != initial && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
        }
        XCTAssertEqual(openHandles(), initial)
    }
    func testNewWatchDetectsWriteDuringDirectoryEnumeration() throws {
        let dir = try directory()
        let sub = dir.appendingPathComponent("章节", isDirectory: true)
        try fm.createDirectory(at: sub, withIntermediateDirectories: true)
        let update = expectation(description: "write during listing")
        let completion = expectation(description: "scan published")
        DispatchQueue.global(qos: .userInitiated).async {
            var watch: FileWatch?
            let result = try? Tree.snapshot(
                dir, expanded: [], hidden: false, filter: "新增",
                willMonitor: { url in
                    guard url == sub else { return }
                    watch = FileWatch(url, directory: true) { changed in
                        XCTAssertTrue(Thread.isMainThread)
                        XCTAssertEqual(changed, sub)
                        update.fulfill()
                    }
                    try? Data().write(to: sub.appendingPathComponent("新增.md"))
                }, cancelled: { false })
            DispatchQueue.main.async { [watch] in
                XCTAssertEqual(result?.rows.first?.name, "新增.md")
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    watch?.stop()
                    completion.fulfill()
                }
            }
        }
        wait(for: [update, completion], timeout: 4)
    }
}
