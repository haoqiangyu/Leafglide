import AppKit
import XCTest

@testable import ReaderCore
@testable import ReaderRendering

final class BodyLineTests: XCTestCase {
    @MainActor private func check(_ text: String, file: StaticString = #filePath, line: UInt = #line) {
        let index = BodyLineIndex(text as NSString)
        var starts = [0]
        let units = Array(text.utf16)
        for (i, c) in units.enumerated() {
            switch c {
            case 10 where i > 0 && units[i - 1] == 13: starts[starts.count - 1] = i + 1
            case 10, 13, 0x2028, 0x2029: starts.append(i + 1)
            default: break
            }
        }
        XCTAssertEqual(index.line(at: -1), NSNotFound)
        XCTAssertEqual(index.line(at: units.count + 1), NSNotFound)
        XCTAssertNil(index.range(of: -1))
        XCTAssertNil(index.range(of: Int.max))
        XCTAssertEqual(index.scanned, 0)
        for row in starts.indices {
            let a = starts[row], end = row + 1 == starts.count ? units.count : starts[row + 1]
            let range = NSRange(location: a, length: end - a)
            guard range == index.range(of: row) else {
                return XCTFail("Row \(row) differs from \(range)", file: file, line: line)
            }
            for p in a..<end where index.line(at: p) != row {
                return XCTFail("Position \(p) should be on row \(row)", file: file, line: line)
            }
        }
        XCTAssertEqual(index.line(at: units.count), starts.count - 1)
        XCTAssertNil(index.range(of: starts.count))
        for i in starts.indices.reversed() {
            XCTAssertEqual(index.range(of: i)?.location, starts[i], file: file, line: line)
        }
        XCTAssertLessThanOrEqual(index.byteCost, BodyLineIndex.estimatedCost(length: units.count))
    }

    @MainActor func testBodyLinesEveryUTF16PositionAndBoundary() {
        for sample in ["", "\n", "\r\n", "\r\r\n", "字🦊\r\n\r\n", "\u{85}\u{2028}z\u{2029}"] { check(sample) }
        for n in [63, 64, 127, 128, 8191, 8192, 8193, 16383] {
            let prefix = String(repeating: "x", count: n)
            check(prefix)
            check(prefix + "\r\n\r\na🧭\u{2029}")
            check(String(repeating: "\u{2028}", count: n) + "\r\n\n")
        }
    }

    @MainActor func testBodyLinesAdaptiveThresholdAndSparseGaps() {
        var text = ""
        for n in [255, 256, 257, 8192, 0, 0, 1, 256, 0, 8189, 0, 257] {
            text += String(repeating: "x", count: 8192 - n) + String(repeating: "\n", count: n)
        }
        check(text)
        check(String(repeating: "🧭\u{2028}\r\nab汉字\r\r\n\u{2029}\u{301}", count: 2601))
    }

    @MainActor func testBodyLinesFirstRequestIsIncrementalAndLongLinesAreExact() {
        let text = "x\n" + String(repeating: "a", count: 2 << 20) + "\r\nβ"
        let index = BodyLineIndex(text as NSString)
        XCTAssertEqual(index.byteCost, 0)
        XCTAssertEqual(index.line(at: 1), 0)
        XCTAssertEqual(index.scanned, 8192)
        XCTAssertEqual(index.range(of: 0), NSRange(location: 0, length: 2))
        XCTAssertEqual(index.scanned, 8192)
        XCTAssertEqual(index.range(of: 1), NSRange(location: 2, length: (2 << 20) + 2))
        XCTAssertEqual(index.scanned, text.utf16.count)
        XCTAssertLessThan(index.byteCost, 8192)
    }

    func testBodyLinesSimultaneousRangeAndLineRequests() {
        let n = 100000
        let index = BodyLineIndex(String(repeating: "a\r\n🧭\u{2029}", count: n) as NSString)
        DispatchQueue.concurrentPerform(iterations: 4) { reader in
            for step in 0..<4096 {
                let row = (reader * 32771 + step * 15485863) % (n * 2)
                let range = NSRange(location: row * 3, length: 3)
                if index.range(of: row) != range || index.line(at: range.location + step % 3) != row {
                    XCTFail("Unexpected range on row \(row)")
                    return
                }
            }
        }
        XCTAssertEqual(index.range(of: 2 * n), NSRange(location: 6 * n, length: 0))
    }

    @MainActor func testBodyLinesPacketAndIndependentRevisionSharing() throws {
        let raw = "~~~\n" + String(repeating: "x\u{2028}", count: 1_200_000) + "end\n~~~"
        let source = try Source(Data(raw.utf8), url: URL(fileURLWithPath: "/tmp/lines.md"))
        let worker = try MarkdownAdapter.parse(source, compact: true, indexAnchors: false)
        let packet = try SnapshotPacket()
        try packet.encode(worker)
        let d = try packet.decode(source)
        XCTAssertEqual(worker.bodyLines.scanned, 0)
        let location = d.body.range(of: "end").location
        var ids = Set<UUID>()
        for _ in 0..<8 {
            let copy = try XCTUnwrap(d.independentRevision(at: source.url, matching: source.digest))
            ids.insert(copy.revision)
            XCTAssertTrue(copy.bodyLines === d.bodyLines)
            XCTAssertEqual(copy.bodyLines.line(at: location), 1_200_000)
            XCTAssertEqual(copy.bodyLines.range(of: 1_200_000)?.location, location)
        }
        XCTAssertEqual(ids.count, 8)
        XCTAssertLessThan(d.bodyLines.byteCost, 128 << 10)
        let next = try packet.decode(source)
        XCTAssertFalse(d.bodyLines === next.bodyLines)
        XCTAssertEqual(next.bodyLines.scanned, 0)
    }
}

extension RenderingTests {
    @MainActor func testBodyLinesAXResetsAcrossDocumentsAndModes() throws {
        let v = reader()
        let a = try parse("~~~\n" + String(repeating: "x\u{2028}", count: 50000) + "target\n~~~")
        let b = try parse("# target\n")
        let proxy = v.page.documentElement
        v.show(a, source: true, style: ReadingStyle(), anchor: nil)
        XCTAssertEqual(proxy.accessibilityLine(for: v.model.text.range(of: "target").location), 1)
        XCTAssertEqual(a.bodyLines.scanned, 0)
        v.show(a, source: false, style: ReadingStyle(), anchor: nil)
        let p = a.body.range(of: "target").location
        XCTAssertEqual(proxy.accessibilityLine(for: p), 50000)
        XCTAssertEqual(proxy.accessibilityRange(forLine: 50000).location, p)
        v.show(b, source: false, style: ReadingStyle(), anchor: nil)
        XCTAssertEqual(proxy.accessibilityLine(for: 0), 0)
        XCTAssertEqual(proxy.accessibilityRange(forLine: 50000).location, NSNotFound)
        v.closeDocument()
        XCTAssertEqual(proxy.accessibilityLine(for: 0), NSNotFound)
        XCTAssertEqual(proxy.accessibilityRange(forLine: 0).location, NSNotFound)
    }
}
