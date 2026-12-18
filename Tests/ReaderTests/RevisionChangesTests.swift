import Foundation
import XCTest

@testable import ReaderCore

final class RevisionChangesTests: XCTestCase {
    let url = URL(fileURLWithPath: "/tmp/change-review.md")
    func value(_ text: String) throws -> Source { try Source(Data(text.utf8), url: url) }

    func testParagraphBreaksCannotMaskShiftedText() throws {
        let body = "甲\n\n乙\n\n丙\n"
        let old = try value("一\n\n二\n\n" + body + "尾注")
        let new = try value(body)
        let diff = try XCTUnwrap(RevisionChanges.compare(old, new))
        XCTAssertEqual(diff.regions.map(\.before), [0..<4, 9..<10])
        XCTAssertEqual(diff.regions.map(\.after), [0..<0, 5..<5])
    }

    func testMultipleRegionsAndEncodingChanges() throws {
        let old = try value("heading\nitem\nold\nend\n")
        let new = try value("header\nitem\nnew\nend\ntail\n")
        XCTAssertNil(try RevisionChanges.compare(old, old))
        XCTAssertNil(
            try RevisionChanges.compare(old, Source(Data("other".utf8), url: url.deletingLastPathComponent())))
        let diff = try XCTUnwrap(RevisionChanges.compare(old, new))
        XCTAssertEqual(diff.regions.map(\.before), [0..<1, 2..<3, 4..<4])
        XCTAssertEqual(diff.regions.map(\.after), [0..<1, 2..<3, 4..<5])
        XCTAssertEqual(diff.regions.map(\.sourcePosition), [4, 12, 20])
        let format = try XCTUnwrap(RevisionChanges.compare(old, value("\u{feff}" + old.text)))
        XCTAssertTrue(format.bomChanged && format.hasBOM && format.regions.isEmpty)
        let line = try XCTUnwrap(RevisionChanges.compare(value("a\r\nb"), value("a\nb"))?.regions.first)
        XCTAssertEqual(line.endings?.0, "CRLF")
        XCTAssertEqual(line.endings?.1, "LF")
        XCTAssertEqual(line.oldText, "a")
        let eof = try XCTUnwrap(RevisionChanges.compare(value("a\n"), value("a"))?.regions.first)
        XCTAssertEqual(eof.endings?.1, "EOF")
        XCTAssertThrowsError(try RevisionChanges.compare(old, new, cancelled: { true }))
    }

    func testChangesRespectClustersAndLongLines() throws {
        let prefix = String(repeating: "a", count: 1_000_000)
        for (a, b) in [("👩🏽‍💻", "👩🏽‍🔧"), ("e\u{301}", "e\u{302}"), ("⛰️", "⛰"), ("中文", "中间")] {
            let extra = String(repeating: "尾巴", count: 999)
            let lhs = try value(prefix + a + extra)
            let rhs = try value(prefix + b + extra)
            let r = try XCTUnwrap(RevisionChanges.compare(lhs, rhs)?.regions.first)
            XCTAssertEqual(r.sourcePosition, prefix.utf16.count + (a == "中文" ? 1 : 0))
            XCTAssertTrue(r.oldText.contains(a))
            XCTAssertTrue(r.newText.contains(b))
            XCTAssertFalse(r.newText.contains("�"))
            XCTAssertLessThan(r.newText.utf8.count, 200)
        }
        let long = String(repeating: "e\u{301} ", count: 9_000)
        let r = try XCTUnwrap(RevisionChanges.compare(value(long + "a"), value(long + "b"))?.regions.first)
        XCTAssertEqual(r.sourcePosition, long.utf16.count)
        XCTAssertTrue(r.newText.hasSuffix("b"))
        var polls = 0
        XCTAssertThrowsError(
            try RevisionChanges.compare(
                value(prefix + "a"), value(prefix + "b"),
                cancelled: {
                    polls += 1
                    return polls == 10
                }))
    }
    func testRebuildsExactBytesForRandomEdits() throws {
        var state = UInt64(423)
        func random(_ n: Int) -> Int {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int((state >> 19) % UInt64(n))
        }
        let samples = ["ab", "a", "abc", "\n", "\r", "\r\n", "\n\n", "中文", "🌊", "A\u{301}", "Á", "空白  ", "# h"]
        func token() -> String { samples[random(samples.count)] }
        for _ in 0..<1500 {
            var array = (0..<random(125)).map { _ in token() }
            let old = try value(array.joined())
            for _ in 0...random(20) {
                if !array.isEmpty && random(2) == 0 {
                    array.remove(at: random(array.count))
                } else {
                    array.insert(token(), at: random(array.count + 1))
                }
            }
            let new = try value(array.joined())
            try verify(old, new)
        }
    }
    func testAppendedParagraphWhenLastLineHadNoBreak() throws {
        let a = try value("first")
        let b = try value("first\r\n\r\nnew paragraph")
        let added = try XCTUnwrap(RevisionChanges.compare(a, b)?.regions.first)
        XCTAssertTrue(added.displayedBefore.isEmpty)
        XCTAssertEqual(added.displayedAfter, 1..<3)
        XCTAssertEqual(added.newText, "new paragraph")
        XCTAssertEqual(added.sourcePosition, 9)
        let removed = try XCTUnwrap(RevisionChanges.compare(b, a)?.regions.first)
        XCTAssertTrue(removed.displayedAfter.isEmpty)
        XCTAssertEqual(removed.oldText, "new paragraph")
        XCTAssertEqual(removed.sourcePosition, 5)
    }
    func testDenseAndDistantChanges() throws {
        let repeated = String(repeating: "p\n", count: 550_000)
        let a = try value("start\n" + repeated + "old")
        let b = try value("title\n" + repeated + "new")
        let diff = try XCTUnwrap(RevisionChanges.compare(a, b))
        XCTAssertEqual(diff.regions.map(\.after), [0..<1, 550001..<550002])
        let old = try value(String(repeating: "a\nsame\n", count: 2000))
        let new = try value(String(repeating: "b\nsame\n", count: 2000))
        try verify(old, new)
        XCTAssertEqual(try RevisionChanges.compare(old, new)?.regions.count, 12)
    }
    private func verify(_ a: Source, _ b: Source) throws {
        let delta = try RevisionChanges.compare(a, b)
        let lhs = Array(a.text.utf8)
        let rhs = Array(b.text.utf8)
        XCTAssertEqual(delta == nil, lhs == rhs)
        guard let delta else { return }
        func offset(_ src: Source, _ row: Int) -> Int {
            row < src.lineBytes.count ? src.lineBytes[row] : src.text.utf8.count
        }
        var pos = 0
        var reconstructed = [UInt8]()
        XCTAssertLessThanOrEqual(delta.regions.count, 12)
        for r in delta.regions {
            XCTAssertFalse(r.before.isEmpty && r.after.isEmpty)
            let low = offset(a, r.before.lowerBound)
            let start = offset(b, r.after.lowerBound)
            reconstructed += lhs[pos..<low]
            XCTAssertEqual(reconstructed.count, start)
            reconstructed += rhs[start..<offset(b, r.after.upperBound)]
            pos = offset(a, r.before.upperBound)
            XCTAssertGreaterThanOrEqual(r.sourcePosition, b.utf16(start))
            XCTAssertLessThanOrEqual(r.sourcePosition, b.utf16(offset(b, r.after.upperBound)))
        }
        reconstructed += lhs[pos...]
        XCTAssertEqual(reconstructed, rhs)
    }
}
