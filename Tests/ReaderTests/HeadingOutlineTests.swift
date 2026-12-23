import XCTest
@testable import ReaderCore

final class HeadingOutlineTests: XCTestCase {
    private func document(_ levels: [Int]) throws -> Snapshot {
        let text = levels.enumerated().map { i, level in
            String(repeating: "#", count: level) + (i.isMultiple(of: 9) ? " 🧭" : " 重复 标题")
        }.joined(separator: "\n\n")
        return try MarkdownAdapter.parse(Source(Data(text.utf8), url: URL(fileURLWithPath: "/outline.md")))
    }

    private func verify(_ doc: Snapshot, _ folded: Set<String>) {
        let outline = HeadingOutline(doc, folded: folded)
        var expected = [Int]()
        var depth = 7
        for (i, h) in doc.headings.enumerated() {
            if h.level <= depth {
                expected.append(i)
                depth = folded.contains(h.id) ? h.level : 7
            }
            XCTAssertEqual(outline.row(forHeading: i), expected.count - 1)
        }
        XCTAssertEqual(outline.count, expected.count)
        XCTAssertNil(outline.row(forHeading: -1))
        XCTAssertNil(outline.row(forHeading: doc.headings.count))
        for (row, index) in expected.enumerated() {
            XCTAssertEqual(outline.headingIndex(at: row), index)
            XCTAssertEqual(outline[row].id, doc.headings[index].id)
            XCTAssertEqual(outline.hasChildren(at: row), index + 1 < doc.headings.count
                && doc.headings[index + 1].level > doc.headings[index].level)
        }
    }

    func testCaseSensitiveTitleAndHighlights() throws {
        let text = "# LeafＡ\n# leafA\n# LEAFA"
        let doc = try MarkdownAdapter.parse(Source(Data(text.utf8), url: URL(fileURLWithPath: "/outline.md")))
        XCTAssertEqual(try HeadingOutline(filter: "LeafA", headings: doc.headings).matchRows.count, 3)
        let exact = try HeadingOutline(filter: "LeafA", headings: doc.headings, exact: true)
        XCTAssertEqual(exact.matchRows, [0])
        XCTAssertEqual(exact.preview(at: 0)?.match, "LeafＡ")
    }

    func testFilteredPathsKeepOnlyAncestorsAndLiteralMatches() throws {
        let text = "# Other\n# A\n### Group\n#### :12 Café\n### Skip\n## :12\n### :12\n# B\n## ：12"
        let doc = try MarkdownAdapter.parse(Source(Data(text.utf8), url: URL(fileURLWithPath: "/outline.md")))
        let outline = try HeadingOutline(filter: ":12", headings: doc.headings)
        XCTAssertEqual(outline.indices.map(outline.headingIndex), [1, 2, 3, 5, 6, 7, 8])
        XCTAssertEqual(outline.matchRows, [2, 3, 4, 6])
        XCTAssertNil(outline.preview(at: 0))
        XCTAssertEqual(outline.preview(at: 6)?.match, "：12")
        XCTAssertNil(outline.row(forHeading: 0))
        XCTAssertNil(outline.row(forHeading: 4))
        XCTAssertEqual(outline.row(forHeading: 8), 6)
        XCTAssertFalse(outline.hasChildren(at: 0))
        let empty = try HeadingOutline(filter: "nothing", headings: doc.headings)
        XCTAssertTrue(empty.isEmpty)
        XCTAssertNil(empty.row(forHeading: 1))
        XCTAssertThrowsError(try HeadingOutline(filter: "A", headings: doc.headings, cancelled: { true }))
    }

    func testNestedSkippedLevelsAndEveryFoldCombination() throws {
        let doc = try document([1, 3, 5, 6, 2, 4, 2, 3, 1, 5])
        for mask in 0..<(1 << doc.headings.count) {
            verify(doc, Set(doc.headings.enumerated().compactMap { i, h in mask & (1 << i) == 0 ? nil : h.id }))
        }
    }

    func testSparseAndDenseFoldsMapBothWaysWithDuplicateNames() throws {
        let doc = try document((0..<150).flatMap { _ in [1, 2, 5, 3, 6, 2, 4, 6] })
        for count in [0, 1, 2, 31, 32, 33, 150, 1200] {
            let ids = Set((0..<count).map { doc.headings[($0 * 113) % 1200].id })
            verify(doc, ids)
            verify(doc, ids.union(["no-longer-present"]))
        }
        let single = HeadingOutline(doc, folded: [doc.headings[0].id, doc.headings[1].id])
        XCTAssertEqual(single.collapsedCount, 1)
        XCTAssertEqual(single.count, doc.headings.count - 7)
    }

    func testLeafEmptyAndSingleHugeGrapheme() throws {
        let empty = HeadingOutline()
        XCTAssertTrue(empty.isEmpty)
        XCTAssertNil(empty.row(forHeading: 0))
        let doc = try document([6])
        verify(doc, [doc.headings[0].id])
        func label(_ title: String) -> String { Heading(id: "", title: title, level: 1, block: 0).outlineLabel }
        XCTAssertEqual(label(""), "#")
        XCTAssertEqual(label("测试👨‍👩‍👧‍👦"), "测试👨‍👩‍👧‍👦")
        let title = "e" + String(repeating: "\u{301}", count: 300_000)
        XCTAssertEqual(label(title), "…")
        let filler = String(repeating: "a", count: 159)
        let rest = String(repeating: "文", count: 1000)
        XCTAssertEqual(label(filler + "👩‍💻" + rest), filler + "…")
        XCTAssertEqual(label(filler + "B" + rest), filler + "B…")
        XCTAssertEqual(label(filler + "e\u{301}\u{301}" + rest), filler + "…")
    }

    private func sample(_ text: String, _ path: String = "/list.md") throws -> Snapshot {
        try MarkdownAdapter.parse(Source(Data(text.utf8), url: URL(fileURLWithPath: path)))
    }

    func testHeadingCursorTracksDuplicateAcrossInsertionsAndDeletions() throws {
        let first = "# 示例\r\n\r\n甲\r\n\r\n"
        let last = "# 示例\r\n\r\n乙\r\n\r\n"
        let old = try sample(first + last)
        let new = try sample("# 示例\r\n\r\n前言\r\n\r\n" + first + last)
        let insert = try RevisionChanges.compare(old.source, new.source)
        XCTAssertNotEqual(old.headings[1].id, new.headings[2].id)
        XCTAssertEqual(new.relocatedHeading(1, from: old, using: insert), 2)
        let remove = try RevisionChanges.compare(new.source, old.source)
        XCTAssertEqual(old.relocatedHeading(2, from: new, using: remove), 1)
        XCTAssertEqual(old.relocatedHeading(1, from: old, using: nil), 1)
        XCTAssertNil(old.relocatedHeading(-1, from: new, using: remove))
        XCTAssertNil(old.relocatedHeading(0, from: new, using: insert))
    }

    func testHeadingCursorRejectsChangedLevelMissingHeadingAndUnrelatedRevision() throws {
        let old = try sample("# A\n\n## B\n\n## C")
        for edited in ["# A\n\n### B\n\n## C", "# A\n\n## C", "# A\n\n## D\n\n## C"] {
            let next = try sample(edited)
            let changes = try RevisionChanges.compare(old.source, next.source)
            XCTAssertNil(next.relocatedHeading(1, from: old, using: changes))
            XCTAssertNil(next.relocatedHeading(0, from: old, using: nil))
            let other = try sample(edited, "/other.md")
            XCTAssertNil(other.relocatedHeading(0, from: old, using: changes))
        }
    }

    func testNestedFoldsKeepTheirOwnDescendantsAfterDuplicateInsertion() throws {
        let section = "# 调查\n\n## 复核\n\n### 甲\n\n# 调查\n\n## 复核\n\n### 乙\n\n"
        let old = try sample(section)
        let next = try sample("# 调查\n\n## 复核\n\n### 前言\n\n" + section)
        let changes = try RevisionChanges.compare(old.source, next.source)
        let ids: Set<String> = [old.headings[3].id, old.headings[4].id, old.headings[5].id, "missing"]
        let restored = next.relocatedFolds(ids, from: old, using: changes)
        XCTAssertEqual(restored, [next.headings[6].id, next.headings[7].id])
        verify(next, restored)
        verify(next, restored.subtracting([next.headings[6].id]))
        XCTAssertTrue(next.relocatedFolds(ids, from: old, using: nil).isEmpty)
    }
}
