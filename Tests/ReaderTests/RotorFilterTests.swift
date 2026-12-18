import AppKit
import ReaderCore
import XCTest

@testable import ReaderRendering

final class RotorFilterTests: XCTestCase {
    private func prefix(_ row: Int, _ count: Int, _ zh: Bool) -> String {
        zh ? "第 \(row + 1) 行，共 \(count) 行" : "Row \(row + 1) of \(count)"
    }

    func testRotorFilterGeneratedLabelsAgainstFoundation() throws {
        var style = ReadingStyle()
        let keys = [
            "1", "0", "00", "01", "010", "09", "93", "10", "111", "210", "1234", "34718", "1048576000",
            "1 ", "1 行", "第 3", "第 2 行", "行，共 3", "1 行，共 34", "rOw 1", " of 34", "23 of", "2 of 3",
            "Row 2 of 34", "Row 2 of 3", "Rów 1", "ROw 1 ", "１２", "２５ of", "١٢", "٩", "③", "²",
            "row", "行", "3xyz", "é", "👋", "11\u{301}", "８ 行", "1\u{200b}0",
        ]
        for zh in [false, true] {
            style.chinese = zh
            for count in [35, 347, 3419] {
                let labels = (0..<count).map { prefix($0, count, zh) }
                for key in keys {
                    guard let filter = RotorRowFilter(key) else { continue }
                    let expected = labels.indices.filter { labels[$0].localizedStandardContains(key) }
                    let starts = [0, 1, 9, 10, 17, 28, 91, 102, 128, 199, 201, 1000, 2057, count - 1]
                    for start in starts where start < count {
                        let first = filter.prefix(from: start, count: count, forward: true, style: style)
                        let last = filter.prefix(from: start, count: count, forward: false, style: style)
                        XCTAssertEqual(first, expected.first { $0 >= start }, "\(key) \(start) / \(count)")
                        XCTAssertEqual(last, expected.last { $0 <= start }, "\(key) \(start) / \(count)")
                    }
                }
            }
        }
    }

    func testRotorFilterNearMaximumRows() throws {
        let style = ReadingStyle()
        func find(_ key: String, _ start: Int, _ next: Bool) throws -> Int? {
            try XCTUnwrap(RotorRowFilter(key)).prefix(from: start - 1, count: 599998, forward: next, style: style)
                .map { $0 + 1 }
        }
        XCTAssertEqual(try find("第 599997 行", 1, true), 599997)
        XCTAssertEqual(try find("第 2 行", 599998, false), 2)
        XCTAssertEqual(try find("00001", 100002, true), 200001)
        XCTAssertEqual(try find("00001", 300000, false), 200001)
        XCTAssertEqual(try find("0 行，共 599", 210432, true), 210440)
        XCTAssertEqual(try find("共 599998 行", 498723, false), 498723)
        XCTAssertNil(try find("0099134", 1, true))
        XCTAssertNil(RotorRowFilter(""))
        XCTAssertNil(RotorRowFilter("三"))
        XCTAssertNil(RotorRowFilter("1\u{200b}3"))
        XCTAssertNil(RotorRowFilter("1\n2"))
    }

    func testRotorFilterMixedAlphabetsAndCompatibilityExpansions() throws {
        var table = "| . | . |\n| --- | --- |\n"
        let samples = ["ß", "Straße", "Æ", "ﬃ", "Ĳ", "Léon", "e\u{301}", "ʰɐʃə", "汉字", "0", "١",
                       "２", "⑧", "₄", "〥", "〇", "𝟕", "1\u{301}3", "⑴", "３４", "２\u{200B}３", "🧭"]
        for value in samples { table += "| \(value) | . |\n" }
        for code in 0x00a1...0x036f {
            table += "| \(Unicode.Scalar(code)!) | . |\n"
        }
        let doc = try MarkdownAdapter.parse(Source(Data(table.utf8), url: URL(fileURLWithPath: "/tmp/rotor.md")))
        guard case .table(let grid) = doc.blocks.first?.kind else { return XCTFail() }
        let style = ReadingStyle()
        let keys = Array("abcdefghijklmnopqrstuvwxyz0123456789").map(String.init)
            + ["SS", "strasse", "ffi", "IJ", "leon", "13", "34", "23", "ae", "OE", "汉字"]
        for key in keys {
            let filter = try XCTUnwrap(RotorRowFilter(key))
            let expected = grid.rows.indices.filter { row in
                prefix(row, grid.rows.count, true).localizedStandardContains(key)
                    || doc.body.range(of: key, options: [.caseInsensitive, .diacriticInsensitive],
                                      range: grid.rows.bounds(of: row)!).location != NSNotFound
            }
            var row = 0
            for wanted in expected {
                let hit = filter.match(grid, text: doc.body, from: row, forward: true, style: style)
                guard hit == wanted else {
                    return XCTFail("Mismatch for \(key), expected \(wanted), got \(String(describing: hit))")
                }
                row = wanted + 1
            }
            if row < grid.rows.count {
                XCTAssertNil(filter.match(grid, text: doc.body, from: row, forward: true, style: style))
            }
        }
    }

    func testRotorFilterRowsAndPrefixCompeteInBothDirections() throws {
        var table = "| Field | Value |\n| --- | --- |\n"
        for i in 1...1560 {
            let cell = [1, 2, 248, 511, 512, 513, 997, 1024, 1536, 1559].contains(i)
                ? "Café🦊 Row 103 of 1561 第 103 行，共 1561 行" : "text"
            table += "| \(cell) | \(i * 21) |\n"
        }
        let doc = try MarkdownAdapter.parse(Source(Data(table.utf8), url: URL(fileURLWithPath: "/tmp/rotor.md")))
        guard case .table(let grid) = doc.blocks[0].kind else { return XCTFail() }
        var style = ReadingStyle()
        for zh in [false, true] {
            style.chinese = zh
            for key in ["103", "Row 103", "第 103 行", "1561", "cafe", "café🦊", "text\t21", "Ａ",
                        "000", "441", "７", "１２", "3 of", "08", "x", "行", "of 15", "5", "١"] {
                let filter = try XCTUnwrap(RotorRowFilter(key))
                let expected = grid.rows.indices.filter { row in
                    let range = grid.rows.bounds(of: row)!
                    return prefix(row, grid.rows.count, zh).localizedStandardContains(key)
                        || doc.body.range(of: key, options: [.caseInsensitive, .diacriticInsensitive], range: range)
                            .location != NSNotFound
                }
                for forward in [true, false] {
                    var row = forward ? 0 : grid.rows.count - 1
                    var hits = [Int]()
                    while grid.rows.indices.contains(row),
                        let hit = filter.match(grid, text: doc.body, from: row, forward: forward, style: style)
                    {
                        guard forward ? hit >= row : hit <= row else { return XCTFail("Revisited a previous row") }
                        hits.append(hit)
                        row = hit + (forward ? 1 : -1)
                    }
                    let ref = forward ? expected : Array(expected.reversed())
                    XCTAssertTrue(hits == ref, "\(key) \(zh) \(forward) \(hits.count) / \(ref.count)")
                }
            }
        }
    }
}

extension RenderingTests {
    @MainActor func testRotorFilterTraversalAcrossLargeTablesAndRevisionExpiry() throws {
        let v = reader()
        defer { v.closeDocument() }
        var style = ReadingStyle()
        style.chinese = false
        let table = "| Column | Name |\n| --- | --- |\n" + String(repeating: "| x | value |\n", count: 511)
            + "| 三 | 13 |\n"
            + "| x | LeafID2026 |\n"
        let doc = try parse(table + "\n## Middle\n\n" + table)
        v.show(doc, source: false, style: style, anchor: nil)
        let ax = v.page.documentElement
        let rotor = try XCTUnwrap(ax.accessibilityCustomRotors().first { $0.label == "Table rows" })
        let delegate = try XCTUnwrap(rotor.itemSearchDelegate)
        let loader = try XCTUnwrap(rotor.itemLoadingDelegate)
        let p = NSAccessibilityCustomRotor.SearchParameters()
        p.searchDirection = .next
        p.filterString = "LeafID2026"
        let origin = v.viewport
        let visible = v.tiles.mapValues(ObjectIdentifier.init)
        let a = try XCTUnwrap(delegate.rotor(rotor, resultFor: p))
        p.currentItem = a
        let b = try XCTUnwrap(delegate.rotor(rotor, resultFor: p))
        XCTAssertTrue(b.customLabel?.hasPrefix("Row 514 of 514") == true)
        XCTAssertGreaterThan(b.targetRange.location, a.targetRange.location)
        p.currentItem = b
        XCTAssertNil(delegate.rotor(rotor, resultFor: p))
        p.searchDirection = .previous
        XCTAssertEqual(delegate.rotor(rotor, resultFor: p)?.targetRange, a.targetRange)
        for key in ["三", "1\u{200b}3", "１３"] {
            p.currentItem = nil
            p.filterString = key
            let hit = try XCTUnwrap(delegate.rotor(rotor, resultFor: p))
            XCTAssertEqual(doc.body.substring(with: hit.targetRange), "三\t13")
        }
        XCTAssertEqual(origin, v.viewport)
        XCTAssertEqual(visible, v.tiles.mapValues(ObjectIdentifier.init))
        let token = try XCTUnwrap(b.itemLoadingToken)
        v.show(try parse("# Other"), source: false, style: style, anchor: nil)
        XCTAssertNil(loader.accessibilityElement(withToken: token))
        XCTAssertNil(delegate.rotor(rotor, resultFor: p))
    }
}
