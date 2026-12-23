import Foundation
import XCTest

@testable import ReaderCore

final class ParserServiceTests: XCTestCase {
    private let path = URL(fileURLWithPath: "/test/输入 % 1.md")
    private func source(_ text: String) throws -> Source {
        try Source(Data(text.utf8), url: path)
    }
    private func assertEquivalent(_ doc: Snapshot, _ copy: Snapshot) {
        XCTAssertEqual(doc.revision, copy.revision)
        XCTAssertTrue(doc.body.isEqual(to: copy.body as String))
        XCTAssertTrue(doc.copy().utf8.elementsEqual(copy.copy().utf8))
        XCTAssertTrue(doc.metadata == copy.metadata && doc.targets == copy.targets)
        XCTAssertEqual(doc.blocks.count, copy.blocks.count)
        XCTAssertEqual(doc.headings.count, copy.headings.count)
        for (a, b) in zip(doc.headings, copy.headings) {
            XCTAssertTrue(a.id == b.id && a.title == b.title && a.level == b.level && a.block == b.block)
        }
        for (a, b) in zip(doc.blocks, copy.blocks) {
            guard
                a.range == b.range && a.source == b.source && a.folds == b.folds
                    && a.mappings.count == b.mappings.count && a.spans.count == b.spans.count
                    && a.fingerprint == b.fingerprint && a.spanGroups == b.spanGroups
            else { return XCTFail("block mismatch") }
            switch (a.kind, b.kind) {
            case (.table(let x), .table(let y)):
                XCTAssertTrue(
                    x.rows == y.rows && x.align == y.align && x.widths == y.widths && x.markdown == y.markdown)
            default: XCTAssertTrue(String(describing: a.kind) == String(describing: b.kind))
            }
            for (m, n) in zip(a.mappings, b.mappings) {
                if m.bytes != n.bytes || m.logical != n.logical || m.needsReplay != n.needsReplay {
                    return XCTFail("mapping mismatch")
                }
            }
            for (s, t) in zip(a.spans, b.spans) {
                if s.range != t.range || String(describing: s.style) != String(describing: t.style) {
                    return XCTFail("span mismatch")
                }
            }
        }
    }
    private let mixed = """
        ---
        title: mixed
        ---

        # 中文 👋🏿

        > **bold** *em* ~~strike~~ `mono` [link](a.md) ![image](b.png) [^n]
        > second $x$

        - [ ] task
        - plain

        ---

        | A | B |
        | :- | -: |
        |字|word|

        ```swift
        print(22)
        ```

        ```mermaid
        flowchart LR
        A --> B
        ```

        $$x+y$$

        <details>
        <summary>Title</summary>

        secret <sup>1</sup> <sub>2</sub>

        </details>

        [^n]: note
        """
    func testWirePreservesSourceAndLogicalDocument() throws {
        for raw in ["", mixed, "\u{feff}" + mixed.replacingOccurrences(of: "\n", with: "\r\n")] {
            let original = try MarkdownAdapter.parse(source(raw), preserveBreaks: true)
            let packet = try SnapshotPacket()
            try packet.encode(original)
            let copy = try packet.decode(original.source)
            assertEquivalent(original, copy)
            XCTAssertThrowsError(try packet.decode(source(raw + "new")))
        }
    }
    func testRejectMismatchedOrIncompletePackets() throws {
        let input = try source(mixed)
        let doc = try MarkdownAdapter.parse(input)
        let packet = try SnapshotPacket()
        try packet.encode(doc)
        for length in [1, 4, 133, packet.count - 1] {
            let damaged = try SnapshotPacket(capacity: length)
            packet.send { raw in
                damaged.receive { r in r.copyMemory(from: UnsafeRawBufferPointer(rebasing: raw.prefix(length))) }
            }
            XCTAssertThrowsError(try damaged.decode(input))
        }
        XCTAssertThrowsError(try SnapshotPacket(capacity: 10).encode(doc))
        XCTAssertThrowsError(try SnapshotPacket(capacity: SnapshotPacket.limit + 1))
        XCTAssertThrowsError(try packet.decode(input, cancelled: { true }))
    }
    private var executable: URL {
        Bundle(for: ParserServiceTests.self).bundleURL.deletingLastPathComponent().appendingPathComponent(
            "LeafglideParser")
    }
    func testMixedRefreshWorkerMatchesReferenceInBothBreakModes() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Fixtures/generated")
        let item = try FileReader.read(root.appendingPathComponent("C03.md"))
        XCTAssertTrue(item.prefersWorker)
        var plan = try Protection(item)
        try plan.compactLiterals(cancelled: { false })
        plan.compactBlocks(item)
        XCTAssertGreaterThan(plan.restoredCount, 0)
        XCTAssertFalse(plan.plainRows.isEmpty)
        for preserve in [false, true] {
            let reference = try MarkdownAdapter.parse(
                item, preserveBreaks: preserve, compact: true, directParagraphs: false)
            let update = try ParserService.parse(
                item, preserveBreaks: preserve, executable: executable, refreshing: true, cancelled: { false })
            assertEquivalent(reference, update)
            for pos in [0, reference.body.length / 2, reference.body.length - 1] {
                let anchor = try XCTUnwrap(reference.anchor(pos))
                XCTAssertEqual(reference.restore(anchor), update.restore(anchor))
            }
        }
        XCTAssertThrowsError(
            try ParserService.parse(
                item, preserveBreaks: false, executable: executable, refreshing: true, cancelled: { true })
        ) { XCTAssertTrue($0 is CancellationError) }
    }

    func testWorkerRoundTripAndCancellation() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Fixtures/generated")
        let input = try source("\u{feff}\u{feff}" + mixed.replacingOccurrences(of: "\n", with: "\r\n"))
        XCTAssertTrue(input.text.hasPrefix("\u{feff}"))
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: executable.path))
        for item in [
            input, try FileReader.read(root.appendingPathComponent("C03.md")),
            try FileReader.read(root.appendingPathComponent("C06.md")),
        ] {
            var peak = 0.0
            let copy = try ParserService.parse(
                item, preserveBreaks: true, executable: executable, cancelled: { false }
            ) { peak = $0 }
            XCTAssertGreaterThan(peak, 0)
            assertEquivalent(try MarkdownAdapter.parse(item, preserveBreaks: true), copy)
        }
        let big = try FileReader.read(root.appendingPathComponent("C03.md"))
        let started = ProcessInfo.processInfo.systemUptime
        XCTAssertThrowsError(
            try ParserService.parse(
                big, preserveBreaks: false, executable: executable,
                cancelled: { ProcessInfo.processInfo.systemUptime - started > 0.08 })
        ) { error in
            XCTAssertTrue(error is CancellationError)
        }
        XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - started, 1)
        XCTAssertThrowsError(
            try ParserService.parse(
                input, preserveBreaks: false, executable: path,
                cancelled: { false }))
    }
    func testCacheEvictionAndExplicitRemoval() throws {
        let cache = SnapshotCache()
        let documents = try (1...6).map { i in
            try MarkdownAdapter.parse(Source(Data("doc \(i)".utf8), url: URL(fileURLWithPath: "/\(i).md")))
        }
        for doc in documents { cache.store(doc, preserve: false) }
        XCTAssertEqual(cache.count, 3)
        XCTAssertNil(cache.take(documents[0].source.url, preserve: false))
        XCTAssertNil(cache.take(documents[5].source.url, preserve: true))
        XCTAssertNotNil(cache.take(documents[5].source.url, preserve: false))
        cache.remove(documents[4].source.url)
        XCTAssertEqual(cache.count, 1)
        cache.clear()
        XCTAssertEqual(cache.totalCost, 0)
    }
}

extension ParserServiceTests {
    func testUTF8CompatibilityAndNestedMarker() throws {
        let marker = "\u{feff}"
        for text in ["", marker, marker + marker, marker + "👩🏽‍💻\r\ne\u{301}"] {
            let data = Data(text.utf8)
            XCTAssertEqual(data.withUnsafeBytes(compatibleUTF8), text)
            XCTAssertEqual(data.withUnsafeBytes(strictUTF8), text)
            let expected = try source(marker + text)
            XCTAssertTrue(expected.text.utf8.elementsEqual(text.utf8))
        }
        for value in [Data([0x80]), Data([0xC0, 0xAF]), Data([0xED, 0xA0, 0x80]), Data([0xf0, 0x9f])] {
            XCTAssertNil(value.withUnsafeBytes(compatibleUTF8))
            XCTAssertNil(value.withUnsafeBytes(strictUTF8))
        }
    }
    func testAnonymousBodyLifetimeAndTruncatedLargeIndex() throws {
        let text = String(repeating: "Hello 汉字 🦊\n\n", count: 65000)
        let input = try source(text)
        let expected = try MarkdownAdapter.parse(input)
        let body: NSString = try autoreleasepool {
            let packet = try SnapshotPacket()
            try packet.encode(expected)
            var checks = 0
            XCTAssertThrowsError(
                try packet.decode(
                    input,
                    cancelled: {
                        checks += 1
                        return checks > 1000
                    }))
            let decoded = try packet.decode(input)
            XCTAssertEqual(decoded.blocks.count, 65000)
            XCTAssertEqual(decoded.blocks.last?.fingerprint, expected.blocks.last?.fingerprint)
            return decoded.body
        }
        XCTAssertTrue(body.isEqual(to: expected.body as String))
        XCTAssertEqual(body.substring(from: body.length - 2), "🦊")
    }
    func testLocalDocumentProtocolComparison() throws {
        guard let path = ProcessInfo.processInfo.environment["LEAF_COMPARE_TABLES"] else { return }
        let urls = try FileManager.default.contentsOfDirectory(
            at: URL(fileURLWithPath: path), includingPropertiesForKeys: nil)
        for url in urls where Paths.extensions.contains(url.pathExtension.lowercased()) {
            let info = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
            guard info.isSymbolicLink != true, info.isRegularFile == true, let size = info.fileSize,
                size >= 1 << 20, size <= 32 << 20
            else { continue }
            try autoreleasepool {
                let input = try FileReader.read(url)
                let doc = try MarkdownAdapter.parse(input)
                let transported = try ParserService.parse(
                    input, preserveBreaks: false, executable: executable, cancelled: { false })
                assertEquivalent(doc, transported)
                print("WORKER_PARITY", size, doc.blocks.count, doc.body.length)
            }
        }
    }

    func testChoosingWorkerByShape() throws {
        let text = String(repeating: "z", count: 512 << 10)
        XCTAssertFalse(try source(text).prefersWorker)
        XCTAssertFalse(try source(String(repeating: "**a** ", count: 20000)).prefersWorker)
        XCTAssertTrue(try source(String(repeating: "**item** [link](file.md) ", count: 23000)).prefersWorker)
        XCTAssertTrue(try source(String(repeating: "plain paragraph text\n\n", count: 25000)).prefersWorker)
        XCTAssertTrue(try source(String(repeating: "plain paragraph text\r\n\r\n", count: 25000)).prefersWorker)
        XCTAssertTrue(try source(String(repeating: "界", count: 700000)).prefersWorker)
        XCTAssertTrue(
            try source(String(repeating: "a\n", count: 2) + String(repeating: "a", count: 3 << 20)).prefersWorker)
        XCTAssertFalse(try source(String(repeating: "a|b|c|d|e|f|g|h|i|j\n", count: 30000)).prefersWorker)
        let code = "```python\n" + String(repeating: "    read(1000)\n", count: 100000) + "```"
        XCTAssertFalse(try source(code).prefersWorker)
    }

    func testWorkerMixedScriptSearchAgainstNativeText() throws {
        let line = String(repeating: "中日文かな 한글 café e\u{301} 👩🏽‍💻 שלום العربية 0 ", count: 900)
        let text = String(repeating: line + "\n\n", count: 35) + "GLIDE-END"
        let input = try source(text)
        XCTAssertTrue(input.prefersWorker)
        let doc = try ParserService.parse(
            input, preserveBreaks: false, executable: executable, cancelled: { false })
        let local = try MarkdownAdapter.parse(input)
        assertEquivalent(local, doc)
        for (word, count) in [("0", 31500), ("É", 63000), ("שלום", 31500), ("👩", 31500), ("GLIDE-END", 1)] {
            let actual = Search.matches(in: doc.body, query: word)
            XCTAssertEqual(actual.count, count)
            XCTAssertTrue(actual.elementsEqual(Search.matches(in: local.body, query: word)))
        }
    }

}

extension ParserServiceTests {
    func testFailedWorkerExitsAreReapedBeforeFollowingRequest() throws {
        for overLimit in [true, false, true, false] {
            var published = false
            XCTAssertThrowsError(
                try ParserService.exchange(executable: executable, cancelled: { false }, measured: { _ in published = true }) {
                    input, output, writer in
                    if overLimit {
                        try ParserService.sendNumber(input, UInt64(ParserService.maximumInput + 1) << 1)
                    }
                    try writer.close()
                    return try ParserService.number(output)
                }
            ) { error in
                XCTAssertEqual(error as? Failure, overLimit ? .complexity : .parser)
            }
            XCTAssertFalse(published)
        }
        let input = try source("Still responsive")
        var callbacks = 0
        let doc = try ParserService.parse(input, preserveBreaks: false, executable: executable, cancelled: { false }) {
            XCTAssertGreaterThan($0, 0)
            callbacks += 1
        }
        XCTAssertEqual(callbacks, 1)
        assertEquivalent(try MarkdownAdapter.parse(input), doc)
    }

    func testCancellationWhenWorkerIsWaitingForInput() throws {
        let start = DispatchTime.now()
        let cancelAt = start + .milliseconds(75)
        var sent = false
        XCTAssertThrowsError(
            try ParserService.exchange(
                executable: executable, cancelled: { DispatchTime.now() >= cancelAt },
                measured: { _ in XCTFail("Published cancelled worker result") }
            ) { input, output, _ in
                try ParserService.sendNumber(input, 64)
                sent = true
                // Blocked in a read on both ends until the watchdog intervenes.
                return try ParserService.number(output)
            }
        ) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertTrue(sent)
        XCTAssertLessThan(DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds, 2_000_000_000)
    }
}

extension ParserServiceTests {
    func testScalarCoordinatesAtCheckpointsAndLineEndings() throws {
        let units = ["é", "漢", "🚀", "e\u{301}", "🏳️‍🌈"]
        var text = ""
        var boundaries = [(byte: 0, offset: 0)]
        for (n, scalar) in units.enumerated() {
            for padding in 2044...2049 {
                text += String(repeating: "A", count: padding)
                text += String(repeating: scalar, count: 1400)
                text += n.isMultiple(of: 2) ? "\r\n" : "\n"
                boundaries.append((text.utf8.count, text.utf16.count))
            }
        }
        text += "尾部👩🏾‍💻"
        let doc = try source("\u{FEFF}" + text)
        XCTAssertEqual(Array(doc.lineBytes), boundaries.map(\.byte))
        XCTAssertEqual(Array(doc.lineOffsets), boundaries.map(\.offset))
        let utf8 = Array(text.utf8)
        for (byte, offset) in boundaries.dropLast() {
            for width in [2046, 2047, 2048, 2049, 2050, 2051, 4095, 4096, 4097] {
                let part = String(decoding: utf8[byte..<(byte + width)], as: UTF8.self)
                XCTAssertEqual(doc.utf16(byte + width), offset + part.utf16.count)
            }
        }
        XCTAssertEqual(doc.utf16(doc.size), text.utf16.count)
    }

    func testNonASCIIResetsMarkerDepthAndPreservesLimits() throws {
        let deep = String(repeating: "> ", count: 96)
        for scalar in ["é", "文", "🍎"] {
            XCTAssertNoThrow(try source(deep + scalar + deep))
            XCTAssertThrowsError(try source(scalar + deep + ">")) { XCTAssertEqual($0 as? Failure, .complexity) }
            XCTAssertThrowsError(try source(String(repeating: scalar + "|", count: 1025))) {
                XCTAssertEqual($0 as? Failure, .complexity)
            }
        }
        let marks = String(repeating: "\u{301}", count: 514)
        XCTAssertThrowsError(try source("A" + marks)) { XCTAssertEqual($0 as? Failure, .complexity) }
        XCTAssertNoThrow(try source(String(repeating: "汉🍎", count: 1000)))
    }
}

extension ParserServiceTests {
    func testPacketBodyPageAndAdoptionBoundaries() throws {
        let input = try source("sample")
        let page = Int(getpagesize())
        let cut = 1 << 19
        // Header, 32 digest bytes encoded as words, body length.
        let boundary = cut + (page - 136) / 2
        for n in [0, 1, cut - 1, cut, cut + 1, boundary - 1, boundary, boundary + 1, boundary + page] {
            try autoreleasepool {
                let text = String(repeating: "文", count: n) as NSString
                let doc = Snapshot(source: input, body: text, blocks: BlockList([]), headings: [],
                    metadata: "tail🧭", targets: [:], objects: [], indexAnchors: false)
                let writer = try SnapshotPacket()
                try writer.encode(doc)
                let packet = try SnapshotPacket(capacity: writer.count)
                writer.send { bytes in packet.receive { $0.copyMemory(from: bytes) } }
                let result = try packet.decode(input, consuming: true)
                XCTAssertEqual(result.body.length, n)
                XCTAssertTrue(result.body.isEqual(to: text as String))
                XCTAssertEqual(result.metadata, "tail🧭")
                XCTAssertEqual(packet.count, 0)
                XCTAssertThrowsError(try packet.decode(input))
                XCTAssertThrowsError(try packet.encode(doc))
            }
        }
    }

    func testPacketBodyCanBeRetriedAfterCancellationOrDigestMismatch() throws {
        let doc = try MarkdownAdapter.parse(source("~~~\n" + String(repeating: "sample\n", count: 90000)
            + "~~~\n\n# Title\n\n" + mixed))
        let packet = try SnapshotPacket()
        try packet.encode(doc)
        let count = packet.count
        XCTAssertThrowsError(try packet.decode(source("another"), consuming: true))
        var calls = 0
        XCTAssertThrowsError(try packet.decode(doc.source, consuming: true, cancelled: {
            calls += 1
            return calls > doc.blocks.count
        })) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertEqual(packet.count, count)
        let replay = try packet.decode(doc.source)
        let final = try packet.decode(doc.source, consuming: true)
        assertEquivalent(doc, replay)
        assertEquivalent(doc, final)
    }

    func testPacketBodyMalformedTailDoesNotTransferPages() throws {
        let doc = try MarkdownAdapter.parse(source("~~~\n" + String(repeating: "中文🧭\n", count: 130000) + "~~~"))
        let writer = try SnapshotPacket()
        try writer.encode(doc)
        for count in [135, 136, 136 + 2 * doc.body.length, writer.count - 1, writer.count + 1] {
            let bad = try SnapshotPacket(capacity: count)
            writer.send { bytes in
                bad.receive { dest in
                    let n = min(count, bytes.count)
                    dest.baseAddress!.copyMemory(from: bytes.baseAddress!, byteCount: n)
                }
            }
            XCTAssertThrowsError(try bad.decode(doc.source, consuming: true))
            XCTAssertEqual(bad.count, count)
            XCTAssertThrowsError(try bad.decode(doc.source))
        }
    }

    func testPacketBodyIndependentReadAndLateCopy() throws {
        let input = try source("# Title\n\n~~~\n" + String(repeating: "字🪴e\u{301}\n", count: 110000)
            + "last\n~~~\n\n" + mixed)
        let (replay, transferred) = try autoreleasepool { () -> (Snapshot, Snapshot) in
            let packet = try SnapshotPacket()
            try packet.encode(MarkdownAdapter.parse(input))
            let replay = try packet.decode(input)
            let other = try MarkdownAdapter.parse(source("different"))
            try packet.encode(other)
            XCTAssertEqual(try packet.decode(other.source).copy(), other.copy())
            try packet.encode(replay)
            return (replay, try packet.decode(input, consuming: true))
        }
        assertEquivalent(replay, transferred)
        let retained = try XCTUnwrap(transferred.independentRevision(at: input.url, matching: input.digest))
        XCTAssertTrue(retained.body === transferred.body)
        XCTAssertTrue(retained.copy().contains("last"))
        let p = retained.body.range(of: "last").location
        XCTAssertNotEqual(p, NSNotFound)
        XCTAssertEqual(retained.restore(retained.anchor(p)), p)
        XCTAssertEqual(Search.matches(in: retained.body, query: "last").first?.location, p)
    }

    func testPacketBodySurvivesCacheRemovalDuringCopy() throws {
        let marker = "🧭end"
        let body: NSString = try autoreleasepool {
            let input = try source("~~~\n" + String(repeating: "汉字\n", count: 200000) + marker + "\n~~~")
            let doc = try MarkdownAdapter.parse(input)
            let packed = try XCTUnwrap(PackedSnapshot(doc, cancelled: { false }))
            var calls = 0
            XCTAssertNil(packed.restore(input, cancelled: { calls += 1; return calls > 3 }))
            let restored = try XCTUnwrap(packed.restore(input, cancelled: { false }))
            return restored.body
        }
        let found = body.range(of: marker)
        XCTAssertNotEqual(found.location, NSNotFound)
        if found.location != NSNotFound { XCTAssertEqual(body.substring(with: found), marker) }
    }
}

extension ParserServiceTests {
    func testSingleUseMediumBodyAndSharedPageBoundaries() throws {
        let input = try source("header")
        let cut = 128 << 10
        let aligned = cut + (Int(getpagesize()) - 136) / 2
        for size in [cut - 1, cut, cut + 1, aligned - 1, aligned, aligned + 1, 524287] {
            for endsWithHan in [false, true] {
                try autoreleasepool {
                    let body = String(repeating: "x", count: size - 1) + (endsWithHan ? "字" : "y")
                    let tail = "尾部 🧭" + String(repeating: "q", count: 300000)
                    let inputDoc = Snapshot(source: input, body: body as NSString, blocks: BlockList([]),
                        headings: [], metadata: tail, targets: [:], objects: [], indexAnchors: false)
                    let packet = try SnapshotPacket()
                    try packet.encode(inputDoc)
                    let address = packetBodyAddress(packet)
                    let doc = try packet.decodeOnce(input, cancelled: { false })
                    XCTAssertEqual(packet.count, 0)
                    XCTAssertTrue(doc.body.isEqual(to: body))
                    XCTAssertEqual(doc.metadata, tail)
                    let pointer = CFStringGetCharactersPtr(doc.body).map { UInt(bitPattern: $0) }
                    XCTAssertEqual(pointer == address, endsWithHan && size >= cut)
                }
            }
        }
    }

    private func packetBodyAddress(_ packet: SnapshotPacket) -> UInt {
        var address: UInt = 0
        packet.send { address = UInt(bitPattern: $0.baseAddress!) + 136 }
        return address
    }

    func testSingleUseTableCancellationAndRetryableReader() throws {
        let text = "| A | B | C |\n| --- | --- | --- |\n" + String(repeating: "| abc | 汉 | 3 |\n", count: 20000)
        let doc = try MarkdownAdapter.parse(source(text))
        XCTAssertEqual(doc.blocks.count, 1)
        let packet = try SnapshotPacket()
        try packet.encode(doc)
        let bytes = packet.count
        var calls = 0
        XCTAssertThrowsError(try packet.decode(doc.source, consuming: true, cancelled: {
            calls += 1
            return calls == 12
        })) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertEqual(packet.count, bytes)
        assertEquivalent(doc, try packet.decode(doc.source))
        calls = 0
        XCTAssertThrowsError(try packet.decodeOnce(doc.source, cancelled: {
            calls += 1
            return calls == 12
        })) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertEqual(calls, 12)
        XCTAssertEqual(packet.count, 0)
        XCTAssertThrowsError(try packet.decode(doc.source))
        XCTAssertThrowsError(try packet.encode(doc))
    }

    func testSingleUseMetadataSurvivesLateFailureAndCacheRetry() throws {
        let input = try source(String(repeating: "# 标题🪴\n\n**strong** [label](a.md)\n\n", count: 4200))
        let doc = try MarkdownAdapter.parse(input)
        let writer = try SnapshotPacket()
        try writer.encode(doc)
        XCTAssertGreaterThan(writer.count - doc.body.length * 2, 512 << 10)
        let truncated = try SnapshotPacket(capacity: writer.count - 1)
        writer.send { bytes in
            truncated.receive { $0.copyMemory(from: UnsafeRawBufferPointer(rebasing: bytes.dropLast())) }
        }
        XCTAssertThrowsError(try truncated.decodeOnce(input, cancelled: { false }))
        XCTAssertEqual(truncated.count, 0)
        XCTAssertThrowsError(try truncated.decode(input))
        let packed = try XCTUnwrap(PackedSnapshot(doc, cancelled: { false }))
        var calls = 0
        XCTAssertNil(packed.restore(input, cancelled: {
            calls += 1
            return calls >= doc.blocks.count
        }))
        assertEquivalent(doc, try XCTUnwrap(packed.restore(input, cancelled: { false })))
        assertEquivalent(doc, try writer.decodeOnce(input, cancelled: { false }))
    }

    func testSingleUseLongSpanAndMappingArrays() throws {
        let count = 40000
        let string = String(repeating: "z", count: count)
        let input = try source(string)
        let spans = (0..<count).map { Span(range: NSRange(location: $0, length: 1), style: .italic) }
        let mappings = (0..<count).map { Mapping(bytes: $0..<($0 + 1), logical: NSRange(location: $0, length: 1)) }
        let block = Block(range: NSRange(location: 0, length: count), source: 0..<count, kind: .paragraph,
            spans: spans, folds: [], mappings: mappings, fingerprint: 123, spanGroups: Block.spanGroups(spans))
        let doc = Snapshot(source: input, body: string as NSString, blocks: BlockList([block]), headings: [],
            metadata: nil, targets: [:], objects: [])
        let packet = try SnapshotPacket()
        try packet.encode(doc)
        for stop in [16, 32] {
            var calls = 0
            XCTAssertThrowsError(try packet.decode(input, cancelled: {
                calls += 1
                return calls == stop
            })) { XCTAssertTrue($0 is CancellationError) }
            XCTAssertEqual(calls, stop)
        }
        assertEquivalent(doc, try packet.decodeOnce(input, cancelled: { false }))
    }

    func testSingleUseNestedDecodeAndWrongRevision() throws {
        let doc = try MarkdownAdapter.parse(source(mixed))
        let packet = try SnapshotPacket()
        try packet.encode(doc)
        var attempted = false
        let result = try packet.decodeOnce(doc.source, cancelled: {
            if !attempted {
                attempted = true
                do {
                    _ = try packet.decodeOnce(doc.source, cancelled: { false })
                    XCTFail("Nested read must not consume the outer packet")
                } catch { XCTAssertEqual(error as? Failure, .unreadable) }
            }
            return false
        })
        XCTAssertTrue(attempted)
        assertEquivalent(doc, result)
        let wrong = try SnapshotPacket()
        try wrong.encode(doc)
        XCTAssertThrowsError(try wrong.decodeOnce(source("wrong file"), cancelled: { false })) {
            XCTAssertEqual($0 as? Failure, .unstable)
        }
        XCTAssertEqual(wrong.count, 0)
    }
}

extension ParserServiceTests {
    func testInterruptedCacheWriteSingleBlockAndSelection() throws {
        let table = "| Index | Name | Other |\n| --- | --- | --- |\n"
            + String(repeating: "| 123 | 中文 | cell |\n", count: 28000)
        let code = "~~~\n" + String(repeating: "a", count: 65535) + "🪴"
            + String(repeating: "a🧭e\u{301}\n", count: 47000) + "~~~"
        for text in [table, code] {
            let doc = try MarkdownAdapter.parse(source(text))
            XCTAssertEqual(doc.blocks.count, 1)
            let packet = try SnapshotPacket()
            try packet.encode(doc)
            let size = packet.count
            for cut in [size / 5, size / 2, size * 3 / 4] {
                var seen = 0
                XCTAssertThrowsError(try packet.encode(doc, cancelled: {
                    seen = packet.count
                    return seen >= cut
                })) { XCTAssertTrue($0 is CancellationError) }
                XCTAssertLessThanOrEqual(seen - cut, 128 << 10)
                XCTAssertEqual(packet.count, 0)
                XCTAssertThrowsError(try packet.decode(doc.source))
                packet.send { XCTAssertTrue($0.isEmpty) }
            }
            try packet.encode(doc)
            let restored = try packet.decodeOnce(doc.source, cancelled: { false })
            assertEquivalent(doc, restored)
            let selected = NSRange(location: doc.body.length - 37, length: 31)
            XCTAssertEqual(restored.body.substring(with: selected), doc.body.substring(with: selected))
            for pos in [selected.location, NSMaxRange(selected)] {
                XCTAssertEqual(restored.sourcePosition(pos), doc.sourcePosition(pos))
            }
        }
    }

    func testInterruptedCacheWriteAfterBlocksAndInsideString() throws {
        let input = try source("input")
        let packet = try SnapshotPacket()
        let targets = Dictionary(uniqueKeysWithValues: (0..<18000).map { ("target-\($0)", 0) })
        let tail = String(repeating: "ab🧭x", count: 100000)
        let doc = Snapshot(source: input, body: "x", blocks: BlockList([]), headings: [],
                           metadata: tail, targets: targets, objects: [])
        for cut in [100000, 600000] {
            var seen = 0
            XCTAssertThrowsError(try packet.encode(doc, cancelled: {
                seen = packet.count
                return seen >= cut
            })) { XCTAssertTrue($0 is CancellationError) }
            XCTAssertLessThanOrEqual(seen - cut, 128 << 10)
            XCTAssertEqual(packet.count, 0)
        }
        try packet.encode(doc)
        let result = try packet.decodeOnce(input, cancelled: { false })
        XCTAssertEqual(result.metadata, tail)
        XCTAssertEqual(result.targets, targets)
    }

    func testInterruptedCacheWriteRejectsReentryAndCanBeRetried() throws {
        let doc = try MarkdownAdapter.parse(source("~~~\n" + String(repeating: "line\n", count: 90000) + "~~~"))
        let packet = try SnapshotPacket()
        var calls = 0
        try packet.encode(doc, cancelled: {
            calls += 1
            if calls == 2 {
                let size = packet.count
                do {
                    try packet.encode(doc)
                    XCTFail("Overwrote a pending packet")
                } catch { XCTAssertEqual(error as? Failure, .unreadable) }
                do {
                    _ = try packet.decodeOnce(doc.source, cancelled: { false })
                    XCTFail("Read an incomplete packet")
                } catch { XCTAssertEqual(error as? Failure, .unreadable) }
                XCTAssertEqual(packet.count, size)
            }
            return false
        })
        XCTAssertGreaterThan(calls, 2)
        assertEquivalent(doc, try packet.decode(doc.source))
        calls = 0
        XCTAssertNil(PackedSnapshot(doc, cancelled: { calls += 1; return calls == 4 }))
        let cache = try XCTUnwrap(PackedSnapshot(doc, cancelled: { false }))
        let result = try XCTUnwrap(cache.restore(doc.source, cancelled: { false }))
        assertEquivalent(doc, result)
    }
}
