import Foundation
import ReaderCore
import XCTest

final class RecentFolderTests: XCTestCase {
    private let root = URL(fileURLWithPath: "/tmp/Leafglide Notes", isDirectory: true)

    private func file(_ name: String) -> Reference {
        Reference(root.appendingPathComponent(name, isDirectory: false))
    }

    func testSnapshotExcludesUnrelatedTabsAndKeepsSelectedView() throws {
        let a = file("one.md"), b = file("nested/two.md"), outside = file("../Leafglide Notes-old/one.md")
        let source = Place(ref: a, anchor: .streamed(progress: 0.75), folds: [9], source: true, percent: 75)
        var folder = RecentFolder(Reference(root))
        folder.note([a, b, a])
        folder.snapshot([Place(ref: a), Place(ref: outside), Place(ref: b), source], active: 3)
        let saved = try JSONDecoder().decode(RecentFolder.self, from: JSONEncoder().encode(folder))
        XCTAssertEqual(saved.selected, 2)
        XCTAssertEqual(saved.tabs.map(\.ref.url), [a.url, b.url, a.url])
        XCTAssertEqual(saved.tabs.last?.anchor, source.anchor)
        XCTAssertEqual(saved.tabs.last?.percent, 75)
        XCTAssertEqual(saved.tabs.last?.folds, [9])
        XCTAssertEqual(saved.tabs.last?.source, true)
        XCTAssertEqual(saved.visits.map(\.url), [a.url, b.url])
        XCTAssertTrue(saved.visits.allSatisfy { $0.bookmark == nil })
    }

    func testClosingTabsPreservesVisitsWithoutRestoringClosedFiles() {
        let a = file("a.md"), b = file("b.md"), c = file("closed.md")
        var folder = RecentFolder(Reference(root))
        folder.note([a, b, c])
        folder.snapshot([Place(ref: a), Place(ref: b)], active: nil)
        XCTAssertEqual(folder.selected, 1)
        folder.snapshot([], active: nil)
        XCTAssertNil(folder.selected)
        XCTAssertTrue(folder.tabs.isEmpty)
        XCTAssertEqual(folder.visits.map(\.url), [c.url, b.url, a.url])
    }

    func testMovesKeepRecordsInsideTheCorrectFolder() {
        let a = file("a.md"), b = file("notes/100% #1.md")
        var folder = RecentFolder(Reference(root))
        folder.note([a, b])
        folder.snapshot([Place(ref: a), Place(ref: b)], active: 1)
        folder.move(a.url, to: file("../outside.md"))
        XCTAssertEqual(folder.selected, 0)
        XCTAssertEqual(folder.visits.map(\.url), [b.url])
        let renamed = URL(fileURLWithPath: "/tmp/New Notes", isDirectory: true)
        folder.renew(Reference(renamed))
        XCTAssertEqual(folder.visits.first?.url.path, "/tmp/New Notes/notes/100% #1.md")
        XCTAssertEqual(folder.tabs.first?.ref.url, folder.visits.first?.url)
    }

    func testVisitLimitDoesNotLimitRestorableTabs() {
        let refs = (0..<41).map { file("\($0).md") }
        var folder = RecentFolder(Reference(root))
        folder.note(refs)
        folder.snapshot(refs.map { Place(ref: $0) }, active: 0)
        XCTAssertEqual(folder.visits.count, 30)
        XCTAssertEqual(folder.tabs.count, 41)
        XCTAssertEqual(folder.selected, 0)
        XCTAssertEqual(folder.visits.first?.url, refs.last?.url)
    }
}
