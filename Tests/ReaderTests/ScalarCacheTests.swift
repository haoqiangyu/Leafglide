import Foundation
import XCTest

@testable import ReaderCore

extension SearchTests {
    func testEveryScalarMatchesNativeNormalization() throws {
        // Separate consecutive inputs with an ASCII starter so the oracle
        // and streaming normalizer see the same canonical boundaries.
        XCTAssertEqual(MemoryLayout<Search.CanonicalUnit>.stride, 16)
        for flags: NSString.CompareOptions in [[], [.caseInsensitive]] {
            var total = 0
            var units = 0
            for low in stride(from: 0, to: 0x110000, by: 2048) {
                let scalars = (low..<(low + 2048)).compactMap(Unicode.Scalar.init)
                var source = ""
                for c in scalars { source.unicodeScalars.append(c); source.append("|") }
                let text = source as NSString
                var stream = Search.CanonicalStream(text, 0..<text.length, options: flags)
                var offset = 0
                for c in scalars {
                    let raw = String(c)
                    let folded = flags.isEmpty ? raw : raw.folding(options: flags, locale: nil)
                    for want in folded.decomposedStringWithCanonicalMapping.unicodeScalars {
                        guard let got = try stream.next({ false }), got.position == offset,
                            got.value == want.value, got.order == want.properties.canonicalCombiningClass.rawValue
                        else { return XCTFail("Incorrect normalization at U+\(String(c.value, radix: 16))") }
                        units += 1
                    }
                    offset += c.value > 0xffff ? 2 : 1
                    guard let bar = try stream.next({ false }), bar.position == offset, bar.value == 124 else {
                        return XCTFail("Incorrect delimiter after U+\(String(c.value, radix: 16))")
                    }
                    offset += 1
                }
                total += scalars.count
                XCTAssertNil(try stream.next({ false }))
            }
            XCTAssertEqual(total, 0x110000 - 2048)
            print("SCALAR_PROOF", flags.isEmpty ? 0 : 1, total, units)
        }
    }

    func testCacheEvictionDuringExpansionAndIndependentOptions() throws {
        func slot(_ raw: UInt32) -> UInt32 { (raw &* 2654435761) >> 25 }
        let other = try XCTUnwrap((0x2500...0x25ff).first { slot(UInt32($0)) == slot(0xfb03) })
        let text = ("ﬃ" + String(Unicode.Scalar(other)!) + "ﬃ") as NSString
        var front = Search.CanonicalStream(text, 0..<3, options: .caseInsensitive)
        var back = Search.CanonicalStream(text, 1..<3, options: .caseInsensitive, sharingWith: front)
        var exact = Search.CanonicalStream(text, 0..<3, options: [], sharingWith: front)
        let first = try XCTUnwrap(front.next { false })
        XCTAssertTrue(first.canStart)
        XCTAssertFalse(first.canEnd)
        XCTAssertEqual(try exact.next { false }?.value, 0xfb03)
        XCTAssertEqual(try back.next { false }?.value, UInt32(other))
        let second = try XCTUnwrap(front.next { false })
        XCTAssertFalse(second.canStart || second.canEnd)
        XCTAssertEqual(second.value, 102)
        let third = try XCTUnwrap(front.next { false })
        XCTAssertTrue(third.canEnd)
        XCTAssertEqual(third.value, 105)
        XCTAssertEqual(third.position, 0)
        XCTAssertEqual(try front.next { false }?.value, UInt32(other))

        let full = "Ａ" as NSString
        var same = Search.CanonicalStream(full, 0..<1, options: .caseInsensitive, sharingWith: back)
        XCTAssertEqual(try same.next { false }?.value, 0xff41)
        var half = Search.CanonicalStream(full, 0..<1, options: [.caseInsensitive, .widthInsensitive], sharingWith: same)
        XCTAssertEqual(try half.next { false }?.value, 97)
    }

    func testCachedMarksAcrossSurrogateAndReplayBoundaries() throws {
        let run = "é" + String(repeating: "\u{301}\u{327}", count: 302)
        let text = (String(repeating: "a", count: 511) + "🦊ﬃ" + run + "\n" + run) as NSString
        var cursor = Search.CanonicalStream(text, 0..<text.length, options: .caseInsensitive)
        var output = ""
        while let x = try cursor.next({ false }) { output.unicodeScalars.append(try XCTUnwrap(Unicode.Scalar(x.value))) }
        let reference = (text as String).folding(options: .caseInsensitive, locale: nil).decomposedStringWithCanonicalMapping
        XCTAssertTrue(output.utf8.elementsEqual(reference.utf8))
        // A bounded scan must keep the earliest of equally ordered
        // marks, even if a lower class arrives on the far side of a page.
        for n in [1, 2, 3, 15, 255, 510, 511] {
            let prefix = String(repeating: "x", count: 511 - n)
            let marks = String(repeating: "\u{301}", count: n)
            let source = (prefix + "a" + marks + "\u{300}\u{327}b") as NSString
            for shortcut in [true, false] {
                var bounded = Search.CanonicalStream(
                    source, prefix.utf16.count..<source.length, options: .caseInsensitive,
                    maxMarks: n, allowScalarShortcut: shortcut)
                XCTAssertEqual(try bounded.next { false }?.value, 97)
                let first = try XCTUnwrap(bounded.next { false })
                XCTAssertEqual(first.value, 0x327)
                XCTAssertEqual(first.position, 513)
                for i in 0..<(n - 1) {
                    let mark = try XCTUnwrap(bounded.next { false })
                    XCTAssertEqual(mark.value, 0x301)
                    XCTAssertEqual(mark.position, 512 - n + i)
                }
                XCTAssertEqual(try bounded.next { false }?.value, UInt32.max)
                XCTAssertEqual(try bounded.next { false }?.value, 98)
                XCTAssertNil(try bounded.next { false })
            }
        }
        for length in [255, 256, 257, 131071, 131072, 131073] {
            let query = String(repeating: "æ", count: length - 1) + "é"
            let haystack = ("x" + query.uppercased()) as NSString
            XCTAssertTrue(try Search.aligned(haystack, start: 1, query: query, exact: false, cancelled: { false }))
            XCTAssertFalse(try Search.aligned(haystack, start: 1, query: query, exact: true, cancelled: { false }))
        }
    }
}

extension SearchTests {
    func testReusedHeadingPatternAtByteThreshold() throws {
        let options: NSString.CompareOptions = [.caseInsensitive, .widthInsensitive]
        for size in [255, 256, 257, 1024] {
            let tail = "ｶﾞ É ß 가 🐈"
            let query = String(repeating: "x", count: size - tail.utf8.count) + tail
            let variants = [
                query, query.uppercased(), query.replacingOccurrences(of: "ｶﾞ", with: "ガ"),
                query.decomposedStringWithCanonicalMapping, query.replacingOccurrences(of: "ß", with: "ss"),
                query.replacingOccurrences(of: "가", with: "가"), query + "!", String(query.dropLast()) + "a",
            ]
            var headings = [Heading]()
            for i in 0..<512 {
                let body = i.isMultiple(of: 4) ? String(repeating: "カ", count: 120) : variants[i % variants.count]
                let title = "Chapter \(i) · " + body + " — End"
                headings.append(Heading(id: String(i), title: title, level: 1, block: i))
            }
            let expected = headings.indices.filter { headings[$0].title.range(of: query, options: options) != nil }
            let found = try JumpQuery.resolve(query, headings: headings, lines: headings.count)
            XCTAssertEqual(found, .matches(expected))
            var checks = 0
            XCTAssertThrowsError(try JumpQuery.resolve(query, headings: headings, lines: headings.count) {
                checks += 1
                return checks >= 17
            }) { XCTAssertTrue($0 is CancellationError) }
            XCTAssertEqual(checks, 17)
        }
    }
}
