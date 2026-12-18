import Foundation
import XCTest

@testable import ReaderCore
@testable import ReaderRendering

final class BodyLayoutTests: XCTestCase {
    private func model(_ raw: String, packet: Bool) throws -> (Snapshot, Layout) {
        let source = try Source(Data(raw.utf8), url: URL(fileURLWithPath: "/tmp/layout.md"))
        var doc = try MarkdownAdapter.parse(source)
        if packet {
            let transfer = try SnapshotPacket()
            try transfer.encode(doc)
            doc = try transfer.decode(source)
        }
        var layout = Layout()
        layout.build(doc, ReadingStyle(), 780, false, [])
        return (doc, layout)
    }

    // Deliberately use the original literal NSString operations as the oracle.
    private func verify(_ raw: String, code: Bool) throws {
        for packet in [false, true] {
            let (doc, layout) = try model(raw, packet: packet)
            let text = doc.body
            let block = try XCTUnwrap(doc.blocks.first)
            XCTAssertEqual(doc.blocks.count, 1)
            let stop = NSMaxRange(block.range)
            var start = block.range.location
            func last(_ s: String, _ a: Int, _ b: Int) -> Int? {
                let r = text.range(of: s, options: [.backwards, .literal], range: NSRange(location: a, length: b - a))
                return r.location == NSNotFound ? nil : NSMaxRange(r)
            }
            for piece in layout.pieces {
                var end = min(stop, start + (code ? 780 : 520))
                if code, block.range.length >= 4096, end - start > 320 {
                    end = last("\n", start, start + 320) ?? end
                }
                if end < stop {
                    if let split = last("\n", start, end) {
                        end = split
                    } else {
                        end = code ? min(end, start + 480) : last(" ", end - 48, end) ?? end
                        end = NSMaxRange(text.rangeOfComposedCharacterSequence(at: end - 1))
                    }
                }
                XCTAssertEqual(piece.range, NSRange(location: start, length: end - start))
                XCTAssertEqual(piece.first, start == block.range.location)
                XCTAssertEqual(piece.last, end == stop)
                start = end
            }
            XCTAssertEqual(start, stop)
        }
    }

    func testProseBoundariesOnBothSidesOfPage() throws {
        for n in [471, 472, 518, 519, 520] {
            let unit = String(repeating: "文", count: n) + " " + "e\u{301}🏳️‍🌈👩🏾‍💼"
            try verify(String(repeating: unit, count: 77), code: false)
        }
        try verify(String(repeating: "a", count: 519) + "👩‍💻" + String(repeating: "e\u{301}", count: 23000), code: false)
    }

    func testShortAndLongCodeAroundEveryCutoff() throws {
        let unit = [319, 320, 321, 479, 480, 481, 779, 780, 781].map {
            String(repeating: "x", count: $0) + "🦉\r\n"
        }.joined()
        try verify("~~~\r\n" + String(repeating: unit, count: 20) + "~~~\r\n", code: true)
        for length in [4094, 4095, 4096] {
            try verify("~~~\n" + String(repeating: "y\n", count: 200) +
                String(repeating: "z", count: length - 400) + "\n~~~", code: true)
        }
    }

    func testSurrogateAndUTF8HighlightBudget() throws {
        let start = String(repeating: "x", count: 8191) + "🦊é中\u{7ff}\u{800}"
        let padding = String(repeating: "x", count: (256 << 10) - start.utf8.count - 1)
        for extra in ["", "z"] {
            let (_, layout) = try model("~~~\n" + start + padding + extra + "\n~~~", packet: true)
            XCTAssertEqual(layout.plainCode.contains(0), !extra.isEmpty)
        }
    }
}

extension BodyLayoutTests {
    func testHeightUpdatesAcrossBinaryBoundaries() throws {
        let text = String(repeating: "Sample\n\n", count: 4097)
        let (doc, initial) = try model(text, packet: false)
        var layout = initial
        let count = layout.pieces.count
        XCTAssertEqual(count, 4097)
        var expected = (0..<count).map { layout.top($0 + 1) - layout.top($0) }
        for round in 0..<4 {
            for i in 0..<count {
                let index = (i * 1031 + round * 101) % count
                let value = CGFloat((i + round * 7) % 301) + 0.25
                layout.measure(index, value)
                layout.measure(index, value)
                expected[index] = ceil(value)
            }
            var y: CGFloat = 24
            for i in expected.indices {
                XCTAssertEqual(layout.top(i), y)
                XCTAssertEqual(layout.at(y), i)
                XCTAssertEqual(layout.at(y + expected[i] - 0.5), i)
                y += expected[i]
            }
            XCTAssertEqual(layout.top(count), y)
            XCTAssertEqual(layout.at(-.infinity), 0)
            XCTAssertEqual(layout.at(23.75), 0)
            XCTAssertEqual(layout.at(y), count - 1)
            XCTAssertEqual(layout.at(.infinity), count - 1)
        }
        layout.build(doc, ReadingStyle(), 780, false, [])
        XCTAssertEqual(layout.sums, initial.sums)
    }

    func testTinyPrefixThenLongCodeAndViceVersa() throws {
        let short = String(repeating: "q\n", count: 12000)
        let long = String(repeating: "🚀xxx", count: 54000) + "\n"
        for body in [short + long, long + short] {
            try verify("~~~\n" + body + "~~~", code: true)
        }
    }
}
