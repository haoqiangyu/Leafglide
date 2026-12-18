import XCTest

@testable import ReaderCore

extension DocumentTests {
    func testContiguousBytePredicatesMatchUTF8() {
        let values = [
            "", "a", "短文😃", "a\u{0}b", "\u{E000}7\u{E001}",
            "cafe\u{301} $^\\ @", String(repeating: "标题 العربية 🧑🏽‍💻", count: 500),
        ]
        for value in values {
            let bytes = Set(value.utf8)
            for b in UInt8.min...UInt8.max {
                XCTAssertEqual(value.containsByte(b), bytes.contains(b))
            }
        }
    }

    func testByteOffsetsFromSlicedDataAndLongUnicodeLines() throws {
        let line = String(repeating: "字e\u{301}📘", count: 1400)
        let text = line + "\r\n\n# next\n" + line
        let input = Data(("discard\u{feff}" + text).utf8).dropFirst(7)
        XCTAssertNotEqual(input.startIndex, 0)
        let doc = try Source(input, url: path)
        XCTAssertEqual(doc.text, text)
        XCTAssertEqual(Array(doc.lineBytes), [0, line.utf8.count + 2, line.utf8.count + 3, line.utf8.count + 10])
        XCTAssertEqual(Array(doc.lineOffsets), [0, line.utf16.count + 2, line.utf16.count + 3, line.utf16.count + 10])
        var byte = 0
        var offset = 0
        for s in text.unicodeScalars {
            XCTAssertEqual(doc.utf16(byte), offset)
            byte += s.utf8.count
            offset += s.utf16.count
        }
        XCTAssertEqual(doc.utf16(byte), offset)
        XCTAssertEqual(doc.size, input.count)
    }

    func testNullAndInvalidBytesRejectedAfterBOM() throws {
        for payload in [[0], [65, 0], [0xc0, 0x80], [0xed, 0xa0, 0x80], [0x80]] as [[UInt8]] {
            let input = Data([0xff, 0xef, 0xbb, 0xbf] + payload).dropFirst(1)
            XCTAssertThrowsError(try Source(input, url: path)) {
                XCTAssertEqual($0 as? Failure, .encoding)
            }
        }
        XCTAssertEqual(try Source(Data([0xef, 0xbb, 0xbf]), url: path).text, "")
    }

    func testLiteralPrivateUseMarkerAndLateFeatures() throws {
        let prefix = String(repeating: "常规正文与标点。\n\n", count: 12000)
        let marker = "\u{E000}0\u{E001}"
        let doc = try parse(prefix + marker + " $x$ \\(z\\) [^id]\n\n[^id]: 注释\n")
        XCTAssertTrue(doc.copy().contains(marker))
        XCTAssertEqual(doc.objects.map { $0.1 }, ["x", "z"])
        XCTAssertNotNil(doc.targets["fn-1"])
        for (address, expected) in [
            ("www.example.org", "https://www.example.org"),
            ("https://example.org", "https://example.org"),
            ("contact@example.org", "mailto:contact@example.org"),
        ] {
            let link = try parse("中文段落 " + address)
            let targets = link.blocks[0].spans.compactMap { span -> String? in
                if case .link(let value) = span.style { return value }
                return nil
            }
            XCTAssertEqual(targets, [expected])
        }
    }
}
