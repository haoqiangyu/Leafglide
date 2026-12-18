import AppKit
import XCTest

@testable import ReaderCore
@testable import ReaderRendering

extension RenderingTests {
    func testVirtualSourcePiecesAcrossUnicodeAndPageBoundaries() throws {
        let widths = [0, 1, 638, 639, 640, 778, 779, 780, 781, 1560, 3900, 12]
        var input = "~~~\r\n"
        for row in 0..<273 {
            input += String(repeating: "v", count: widths[row % widths.count])
            if row.isMultiple(of: 4) { input += "👨‍👩‍👧e\u{301}" }
            input += row.isMultiple(of: 2) ? "\r\n" : "\n"
        }
        let doc = try parse(input + "~~~\n")
        let text = doc.source.text as NSString
        var model = Layout()
        model.build(doc, ReadingStyle(), 842, true, [])
        var i = 0
        for (row, start) in doc.source.lineOffsets.enumerated() {
            let end = row + 1 == doc.source.lineOffsets.count ? text.length : doc.source.lineOffsets[row + 1]
            var p = start
            repeat {
                let piece = model.pieces[i]
                let next = end - p > 780 ? NSMaxRange(text.rangeOfComposedCharacterSequence(at: p + 779)) : end
                XCTAssertEqual(piece.range, NSRange(location: p, length: next - p))
                XCTAssertEqual(piece.row, row)
                XCTAssertEqual(piece.block, -1)
                XCTAssertEqual(piece.first, p == start)
                XCTAssertEqual(piece.last, next == end)
                XCTAssertEqual(piece.softWrap, p != start || next != end || next - p > 640)
                XCTAssertEqual(model.index(p), i)
                if next > p { XCTAssertEqual(model.index(next - 1), i) }
                p = next
                i += 1
            } while p < end
        }
        XCTAssertEqual(i, model.pieces.count)
        XCTAssertEqual(model.index(text.length), i - 1)
    }

    func testSparseSourceHeightsMatchDenseReferenceAfterRepeatedMeasures() throws {
        let lines = (0..<512).map { String(repeating: "a", count: ($0 * 31) % 1350) }
        let doc = try parse("~~~\n" + lines.joined(separator: "\n") + "\n~~~")
        var model = Layout()
        for size: CGFloat in [12, 16, 21, 28] {
            var style = ReadingStyle()
            style.wrap = size == 16 || size == 28
            style.size = size
            for width: CGFloat in [375, 1041] {
                model.build(doc, style, width, true, [])
                let columns = max(10, Int(model.width / (size * 0.65)))
                var expected = model.pieces.map { ceil($0.estimate(style, line: size * style.spacing, columns: columns)) }
                func check() {
                    var top: CGFloat = 24
                    for (i, height) in expected.enumerated() {
                        XCTAssertEqual(model.top(i), top)
                        XCTAssertEqual(model.at(top), i)
                        XCTAssertEqual(model.at(top + height - 0.1), i)
                        top += height
                    }
                    XCTAssertEqual(model.full, top + 60)
                    XCTAssertEqual(model.at(top + 300), expected.count - 1)
                }
                check()
                let cold = model
                for n in 0...3000 {
                    let i = n * 541 % expected.count
                    let height = CGFloat(n % 142) + 0.2
                    model.measure(i, height)
                    model.measure(i, height)
                    expected[i] = ceil(height)
                }
                check()
                XCTAssertNotEqual(cold.full, model.full)
                XCTAssertEqual(cold.top(0), model.top(0))
            }
        }
    }

    func testVirtualSourceEmptyTrailingAndExactPages() throws {
        for n in [1, 2, 63, 64, 65, 127, 128, 129, 255, 256, 257] {
            let doc = try parse(String(repeating: "\n", count: n - 1))
            var model = Layout()
            model.build(doc, ReadingStyle(), 805, true, [])
            XCTAssertEqual(model.pieces.count, n)
            XCTAssertEqual(model.pieces.last?.range, NSRange(location: n - 1, length: 0))
            XCTAssertEqual(model.index(n - 1), n - 1)
            XCTAssertEqual(model.at(0), 0)
            model.measure(n - 1, 78)
            XCTAssertEqual(model.top(n) - model.top(n - 1), 78)
            XCTAssertEqual(model.at(model.top(n)), n - 1)
            model.build(doc, ReadingStyle(), 805, false, [])
            XCTAssertEqual(model.text, doc.body)
        }
    }

    func testSourceLineLengthBoundSurvivesSharedAndReusedIndex() throws {
        let raw = "\u{feff}~~~\r\n" + String(repeating: "🧭汉字", count: 300) + "\r\n~~~\n"
        let doc = try parse(raw)
        let original = doc.source
        let copy = try XCTUnwrap(doc.independentRevision(at: original.url, matching: original.digest))
        let restored = try Source(Data(raw.utf8), url: original.url, digest: original.digest, reuse: original.index)
        for source in [original, copy.source, restored] {
            XCTAssertEqual(source.lineLengthBound, 3002)
            var rows = [Int]()
            source.lineOffsets.forEachLine(longerThan: 780, endingAt: source.text.utf16.count) { i, start, end in
                XCTAssertEqual(end - start, 1202)
                rows.append(i)
            }
            XCTAssertEqual(rows, [1])
        }
    }

    func testSourceIndexIsLazyCancellableSharedAndRevisionSpecific() throws {
        let text = "~~~\n" + String(repeating: "🧭e\u{301}abc\n", count: 60000) + "~~~\n"
        let doc = try parse(text)
        _ = ReadingCoordinates(doc, source: false)
        XCTAssertNil(doc.sourceIndex.withLock { $0 })
        var polls = 0
        doc.prepareSourceIndex {
            polls += 1
            return polls >= 4
        }
        XCTAssertEqual(polls, 4)
        XCTAssertNil(doc.sourceIndex.withLock { $0 })
        let other = try XCTUnwrap(doc.independentRevision(at: doc.source.url, matching: doc.source.digest))
        other.prepareSourceIndex(cancelled: { false })
        let cached = try XCTUnwrap(doc.sourceIndex.withLock { $0 })
        XCTAssertLessThanOrEqual(cached.byteCost, AnchorIndex.estimatedCost(upperBound: doc.source.size))
        let coordinates = ReadingCoordinates(doc, source: true)
        let anchor = try XCTUnwrap(coordinates.anchor(at: 290004))
        XCTAssertEqual(anchor.rawEdges, cached.edges(coordinates.text, at: 290004))
        let next = try parse("# extra\n\n" + text)
        XCTAssertNil(next.sourceIndex.withLock { $0 })
        let updated = ReadingCoordinates(next, source: true)
        XCTAssertEqual(updated.restore(anchor), 290013)
        XCTAssertNotNil(next.sourceIndex.withLock { $0 })
    }

    @MainActor func testSourceAtMaximumLineCountKeepsCopyAndAccessibleLineNumbers() throws {
        let input = "~~~\n" + String(repeating: "x\n", count: 599996) + "target🧭\n~~~\n"
        let doc = try parse(input)
        let reader = reader()
        defer { reader.closeDocument() }
        reader.show(doc, source: true, style: ReadingStyle(), anchor: nil)
        XCTAssertEqual(reader.model.pieces.count, 600000)
        XCTAssertLessThan(reader.model.indexBytes, 256 << 10)
        let hits = Search.matches(in: reader.model.text, query: "target🧭")
        XCTAssertEqual(hits.count, 1)
        reader.search(hits, index: 0, jump: true)
        let index = reader.model.index(hits[0].location)
        XCTAssertEqual(index, 599997)
        let tile = try XCTUnwrap(reader.tiles[index])
        XCTAssertEqual(tile.piece.row, index)
        XCTAssertTrue(tile.frame.intersects(reader.viewport))
        XCTAssertEqual(reader.page.documentElement.accessibilityLine(for: hits[0].location), index)
        XCTAssertEqual(reader.page.documentElement.accessibilityRange(forLine: index), tile.piece.range)
        reader.base = NSMaxRange(hits[0])
        reader.focus = hits[0].location
        reader.changedSelection()
        XCTAssertEqual(reader.selectedText, "target🧭")
        reader.setFrameSize(NSSize(width: 490, height: 770))
        XCTAssertEqual(reader.selectedText, "target🧭")
        XCTAssertEqual(reader.model.pieces[index].range, tile.piece.range)
    }

    @MainActor func testSourceFitsPaneIndependentlyOfReadingWidthAndSidebar() throws {
        let doc = try parse("# Sample\n\n" + String(repeating: "long line ", count: 40))
        let view = reader()
        defer { view.closeDocument() }
        var style = ReadingStyle()
        style.width = 620
        view.show(doc, source: false, style: style, anchor: nil)
        XCTAssertEqual(view.model.width, 620)
        view.show(doc, source: true, style: style, anchor: nil)
        for width: CGFloat in [1420, 1184, 1420, 704, 1680] {
            view.setFrameSize(NSSize(width: width, height: 650))
            XCTAssertEqual(view.model.width, view.viewport.width - 32)
            XCTAssertEqual(view.tiles[0]?.frame.minX, 16)
            let band = try XCTUnwrap(view.tiles[2]?.slide)
            XCTAssertEqual(band.frame.maxX, view.viewport.maxX - 16)
        }
        view.show(doc, source: false, style: style, anchor: nil)
        XCTAssertEqual(view.model.width, 620)
        style.width = 0
        view.show(doc, source: false, style: style, anchor: nil)
        XCTAssertEqual(view.model.width, view.viewport.width - 64)
    }
}
