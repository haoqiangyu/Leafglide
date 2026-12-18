import AppKit
import XCTest

@testable import ReaderCore
@testable import ReaderRendering

extension DocumentTests {
    func testSourceByteCopyAcrossEveryUTF16Endpoint() throws {
        for value in ["", "abc\n", "\u{feff}a👨‍👩‍👧‍👦🇺🇳\r\n汉e\u{301}📝\r\n", "שלום عربى\n新年🧭"] {
            let s = try Source(Data(value.utf8), url: URL(fileURLWithPath: "/tmp/utf8.md"))
            let text = s.text as NSString
            for i in 0...text.length {
                for j in i...text.length {
                    let r = NSRange(location: i, length: j - i)
                    let expected = Data(text.substring(with: r).utf8)
                    XCTAssertEqual(s.copyUTF8(r), expected, "\(r)")
                    XCTAssertEqual(Data(s.substring(r).utf8), expected, "\(r)")
                }
            }
            XCTAssertEqual(s.copyUTF8(NSRange(location: 0, length: Int.max)), Data(s.text.utf8))
            XCTAssertEqual(s.copyUTF8(NSRange(location: NSNotFound, length: 1)), Data())
        }
    }

    func testLongLinesCheckpointsSurrogatesAndReusedIndexes() throws {
        let long = String(repeating: "𐍈🧭e\u{301}中文-abc", count: 4096)
        let data = Data(("\u{feff}title\r\n" + long + "\n.\n" + long + "\r\nend").utf8)
        let first = try Source(data, url: URL(fileURLWithPath: "/tmp/index.md"))
        let s = try Source(data, url: first.url, digest: first.digest, reuse: first.index)
        let text = s.text as NSString
        var seed: UInt64 = 103
        for i in 0..<1200 {
            seed = seed &* 6364136223846793005 &+ 1
            let start = Int(seed % UInt64(text.length))
            let r = NSRange(location: start, length: min(text.length - start, i * 7))
            let expected = Data(text.substring(with: r).utf8)
            XCTAssertEqual(s.copyUTF8(r), expected, "\(r)")
            XCTAssertEqual(Data(s.substring(r).utf8), expected, "\(r)")
        }
    }

    func testDenseObjectCopyAcrossEncodingChunks() throws {
        let a = "🧭e\u{301} 文件 $\\frac{3}{4}$ "
        let b = "ab $y$ " + String(repeating: "z", count: 41) + " $z$👩🏽‍💻\n\n"
        let doc = try parse(String(repeating: a + b, count: 2300))
        XCTAssertEqual(doc.objects.count, 6900)
        for i in [0, 1, 9, 4093, 65533, 65537] {
            let range = NSRange(location: i, length: doc.body.length - i - 3)
            XCTAssertEqual(doc.copyUTF8(range), Data(doc.copy(range).utf8))
        }
    }

    func testDenseLiteralMarkersNeverReplaceOrdinaryText() throws {
        let segments = (1...1600).map { i in
            String(repeating: "ƒ", count: i % 7) + "👩🏽‍💻Mermaid\n\n$x_\(i)$ 汉字 + $α_\(i)$ "
        }
        let d = try parse(segments.joined())
        XCTAssertEqual(d.objects.count, 3200)
        let packet = try SnapshotPacket()
        try packet.encode(d)
        for doc in [d, try packet.decode(d.source)] {
            for start in [0, 1, 2, 3, 7, 101, 1025, 8193, 16384, 32768] {
                for length in [13, 101, 16384, doc.body.length - start - 2] {
                    let range = NSRange(location: start, length: length)
                    XCTAssertEqual(doc.copyUTF8(range), Data(doc.copy(range).utf8), "\(range)")
                }
            }
        }
    }

    func testCancelInsideSingleTableSourceOrObject() throws {
        let value = String(repeating: "中文", count: 250000)
        let doc = try parse("head\n\n```mermaid\n" + value + "\n```\n\ntail")
        let scope = NSRange(location: 0, length: doc.body.length)
        let table = try parse("|Name|Value|\n|---|---|\n|item|" + value + "|\n")
        guard case .table(let grid) = table.blocks[0].kind else { return XCTFail("missing table") }
        XCTAssertEqual(grid.markdownUTF8(), Data(grid.markdown.utf8))
        XCTAssertEqual(doc.copyUTF8(scope), Data(doc.copy().utf8))
        let jobs: [ReadingView.PrepareBytes] = [
            { grid.markdownUTF8(cancelled: $0) },
            { doc.source.copyUTF8(NSRange(location: 0, length: Int.max), cancelled: $0) },
            { doc.copyUTF8(scope, cancelled: $0) }
        ]
        for job in jobs {
            var checks = 0
            XCTAssertNil(job { checks += 1; return checks >= 4 })
            XCTAssertEqual(checks, 4)
            XCTAssertNil(job { true })
        }
    }
}

extension RenderingTests {
    @MainActor func testDeferredBytesPinDocumentAcrossViewReplacement() throws {
        let view = reader()
        defer { view.closeDocument() }
        let doc = try parse(String(repeating: "段落 **格式** 🧭 abc\r\n\r\n", count: 8500))
        let replacement = try parse("new version")
        var pending: ReadingView.PrepareBytes?
        view.onLargeByteCopy = { pending = $0 }
        view.onLargeCopy = { _ in XCTFail("Unexpected intermediate string") }
        view.onCopy = { _ in XCTFail("Unexpected synchronous copy") }
        for raw in [true, false] {
            view.show(doc, source: raw, style: ReadingStyle(), anchor: nil)
            let scope = NSRange(location: 2, length: view.model.text.length - 6)
            view.copyRange(scope)
            view.show(replacement, source: raw, style: ReadingStyle(), anchor: nil)
            let job = try XCTUnwrap(pending)
            let expected = raw ? (doc.source.text as NSString).substring(with: scope) : doc.copy(scope)
            XCTAssertNil(job { true })
            XCTAssertEqual(job { false }, Data(expected.utf8))
            pending = nil
        }
        let table = try parse("| A | B |\n|---|---|\n" + String(repeating: "|甲乙|item|\n", count: 24000))
        guard case .table(let grid) = table.blocks[0].kind else { return XCTFail("missing table") }
        view.show(table, source: false, style: ReadingStyle(), anchor: nil)
        view.copyTable(grid)
        view.closeDocument()
        let job = try XCTUnwrap(pending)
        XCTAssertNil(job { true })
        XCTAssertEqual(job { false }, Data(grid.markdown.utf8))
    }
}
