import XCTest

@testable import ReaderCore

final class RevisionTests: XCTestCase {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var file: URL { folder.appendingPathComponent("读 % 1.md") }
    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("one".utf8).write(to: file)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }
    private func parse(_ text: String) throws -> Snapshot {
        try MarkdownAdapter.parse(Source(Data(text.utf8), url: file))
    }
    func testSkipIndexingCurrentAndPendingBytes() throws {
        let current = try FileReader.read(file)
        let pending = try parse("two")
        func read() throws -> Source? {
            try FileReader.readRevision(file, matching: current.digest, alternate: pending.source.digest).source
        }
        XCTAssertNil(try read())
        try Data("two".utf8).write(to: file, options: .atomic)
        XCTAssertNil(try read())
        try Data("three".utf8).write(to: file)
        XCTAssertEqual(try read()?.text, "three")
        try Data([0xff]).write(to: file)
        XCTAssertThrowsError(try read())
    }
    func testStreamingDeadlineAndTrailingDelivery() throws {
        var visible = [String]()
        let final = expectation(description: "Final save after the stream stops")
        let watch = FileWatch(file) { url in
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { return }
            visible.append(text)
            if text == "final" { final.fulfill() }
        }
        defer { watch.stop() }
        // The quiet period never expires while these saves are arriving.
        for i in 1...24 {
            try Data("version-\(i)".utf8).write(to: file, options: i.isMultiple(of: 2) ? .atomic : [])
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }
        XCTAssertFalse(visible.isEmpty)
        XCTAssertLessThan(visible.count, 5)
        try Data("final".utf8).write(to: file, options: .atomic)
        wait(for: [final], timeout: 1.5)
        XCTAssertEqual(visible.last, "final")
        try Data("ignored".utf8).write(to: file)
        watch.presentedItemDidChange()
        watch.stop()
        RunLoop.current.run(until: Date().addingTimeInterval(0.26))
        XCTAssertEqual(visible.last, "final")
    }
    func testStreamingPrefixMatchesRawBytesAcrossChunksAndReplacement() throws {
        let original = Data(("\u{feff}# 文档\r\n" + String(repeating: "á存储🙂\r\n", count: 27000)).utf8)
        try original.write(to: file)
        let source = try FileReader.read(file)
        XCTAssertFalse(FileReader.stillExtends(source))
        let updated = original + Data("\n\n# 后续".utf8)
        try updated.write(to: file, options: .atomic)
        XCTAssertTrue(FileReader.stillExtends(source))
        var checks = 0
        XCTAssertFalse(
            FileReader.stillExtends(
                source,
                cancelled: {
                    checks += 1
                    return checks == 4
                }))
        XCTAssertEqual(checks, 4)
        for i in [0, 131071, 131072, original.count - 1] {
            var changed = updated
            changed[i] ^= 1
            try changed.write(to: file, options: .atomic)
            XCTAssertFalse(FileReader.stillExtends(source))
        }
    }
    func testSaveWhileCheckingPrefixReopensAndRejectsChangedBytes() throws {
        let bytes = Data(repeating: 65, count: 180_000)
        try bytes.write(to: file)
        let snapshot = try FileReader.read(file)
        var indexed = bytes + Data([10])
        for edit in [false, true] {
            try indexed.write(to: file, options: .atomic)
            var calls = 0
            var didWrite = false
            let match = FileReader.stillExtends(
                snapshot,
                cancelled: {
                    calls += 1
                    // Replace the path between the first and second 128 KiB reads.
                    if calls == 4 {
                        indexed.append(66)
                        if edit { indexed[0] = 67 }
                        do {
                            try indexed.write(to: self.file, options: .atomic)
                            didWrite = true
                        } catch { XCTFail("fixture replacement failed") }
                    }
                    return false
                })
            XCTAssertTrue(didWrite)
            XCTAssertEqual(match, !edit)
        }
    }
    func testStreamingRejectsTruncationEmptyDeletionAndOversize() throws {
        let first = try FileReader.read(file)
        try Data().write(to: file)
        let empty = try FileReader.read(file)
        XCTAssertFalse(FileReader.stillExtends(first))
        try Data("one two".utf8).write(to: file)
        XCTAssertFalse(FileReader.stillExtends(empty))
        XCTAssertTrue(FileReader.stillExtends(first))
        let handle = try FileHandle(forWritingTo: file)
        try handle.truncate(atOffset: UInt64((32 << 20) + 1))
        try handle.close()
        XCTAssertFalse(FileReader.stillExtends(first))
        try FileManager.default.removeItem(at: file)
        XCTAssertFalse(FileReader.stillExtends(first))
    }
    func testBusyFolderDoesNotStarveDocument() throws {
        let seen = expectation(description: "Read during unrelated sibling writes")
        let sibling = folder.appendingPathComponent("build.log")
        var updates = 0
        let watch = FileWatch(file) { url in
            updates += 1
            if (try? FileReader.read(url).text) == "two" { seen.fulfill() }
        }
        defer { watch.stop() }
        let timer = Timer.scheduledTimer(withTimeInterval: 0.04, repeats: true) { _ in
            try? Data("log".utf8).write(to: sibling, options: .atomic)
        }
        defer { timer.invalidate() }
        try Data("two".utf8).write(to: file, options: .atomic)
        wait(for: [seen], timeout: 1.4)
        RunLoop.current.run(until: Date().addingTimeInterval(0.45))
        XCTAssertEqual(updates, 1)
    }
    func testReplacementFollowedByInPlaceEditWaitsForCompletion() throws {
        let seen = expectation(description: "Read the completed edit")
        let watch = FileWatch(file) { url in
            XCTAssertEqual(try? FileReader.read(url).text, "complete")
            seen.fulfill()
        }
        defer { watch.stop() }
        try Data("replacement".utf8).write(to: file, options: .atomic)
        watch.presentedItemDidChange()
        try Data("partial".utf8).write(to: file)
        watch.presentedItemDidChange()
        RunLoop.current.run(until: Date().addingTimeInterval(0.15))
        try Data("complete".utf8).write(to: file)
        watch.presentedItemDidChange()
        wait(for: [seen], timeout: 1.4)
    }

    func testEqualSizePreservedMTime() throws {
        let stamp: [FileAttributeKey: Any] = [.modificationDate: Date(timeIntervalSince1970: 1_600_000_000)]
        try FileManager.default.setAttributes(stamp, ofItemAtPath: file.path)
        let seen = expectation(description: "Read equal size and mtime")
        let watch = FileWatch(file) { url in
            if (try? FileReader.read(url).text) == "two" { seen.fulfill() }
        }
        defer { watch.stop() }
        try Data("two".utf8).write(to: file)
        try FileManager.default.setAttributes(stamp, ofItemAtPath: file.path)
        wait(for: [seen], timeout: 1.4)
    }
    func testTrashMoveKeepsOriginalURLAndDetectsPutBack() throws {
        let trash = folder.appendingPathComponent(".Trash", isDirectory: true)
        let moved = trash.appendingPathComponent("renamed.md")
        try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
        let removed = expectation(description: "Report removal even if the trash copy is readable")
        let restored = expectation(description: "Observe the original location after Put Back")
        let watch = FileWatch(file) { url in
            XCTAssertEqual(url, self.file)
            if Stamp(url) == nil { removed.fulfill() } else { restored.fulfill() }
        }
        defer { watch.stop() }
        try FileManager.default.moveItem(at: file, to: moved)
        watch.presentedItemDidMove(to: moved)
        wait(for: [removed], timeout: 2)
        XCTAssertTrue(watch.itemWasRemoved)
        XCTAssertEqual(watch.presentedItemURL, file)
        try FileManager.default.moveItem(at: moved, to: file)
        wait(for: [restored], timeout: 2)
        XCTAssertFalse(watch.itemWasRemoved)
    }

    func testLateTrashNotificationRechecksAnAlreadyMissingPath() throws {
        try FileManager.default.removeItem(at: file)
        let removed = expectation(description: "Move notification with no readable metadata")
        let watch = FileWatch(file) { url in
            XCTAssertEqual(url, self.file)
            removed.fulfill()
        }
        defer { watch.stop() }
        XCTAssertFalse(watch.itemWasRemoved)
        watch.presentedItemDidMove(to: URL(fileURLWithPath: "/Volumes/Docs/.Trashes/501/Folder/note.md"))
        wait(for: [removed], timeout: 2)
        XCTAssertTrue(watch.itemWasRemoved)
    }

    func testMoveOutsideTrashStillFollowsTheNewURL() throws {
        let moved = folder.appendingPathComponent(".Trash-backup/file.md")
        try FileManager.default.createDirectory(at: moved.deletingLastPathComponent(), withIntermediateDirectories: true)
        let changed = expectation(description: "Regular move")
        let watch = FileWatch(file) { url in
            XCTAssertEqual(url, moved)
            changed.fulfill()
        }
        defer { watch.stop() }
        try FileManager.default.moveItem(at: file, to: moved)
        watch.presentedItemDidMove(to: moved)
        wait(for: [changed], timeout: 2)
        XCTAssertFalse(watch.itemWasRemoved)
    }

    func testUncoordinatedRenameAndWrite() throws {
        let next = folder.appendingPathComponent("下一版.md")
        let seen = expectation(description: "Track rename")
        let written = expectation(description: "Watch the new path")
        let watch = FileWatch(file) { url in
            guard url.lastPathComponent == next.lastPathComponent else { return }
            switch try? FileReader.read(url).text {
            case "one":
                seen.fulfill()
                try? Data("two".utf8).write(to: next, options: .atomic)
            case "two": written.fulfill()
            default: break
            }
        }
        defer { watch.stop() }
        XCTAssertEqual(rename(file.path, next.path), 0)
        wait(for: [seen, written], timeout: 2, enforceOrder: true)
    }
    func testBackupRenameThenReplacementKeepsOriginalPath() throws {
        let backup = folder.appendingPathComponent("old.md")
        let seen = expectation(description: "Stay on the replacement")
        let watch = FileWatch(file) { url in
            XCTAssertEqual(url.lastPathComponent, self.file.lastPathComponent)
            if (try? FileReader.read(url).text) == "two" { seen.fulfill() }
        }
        defer { watch.stop() }
        XCTAssertEqual(rename(file.path, backup.path), 0)
        try Data("two".utf8).write(to: file)
        wait(for: [seen], timeout: 1.5)
    }
    func testDeletedParagraphKeepsAdjacentText() throws {
        let prefix = "# Title\n\n" + String(repeating: "Preamble\n\n", count: 1000) + "previous\n\n"
        let tail = "successor\n\nend"
        let before = try parse(prefix + "read here\n\n" + tail)
        let anchor = try XCTUnwrap(before.anchor(before.body.range(of: "here").location))
        let after = try parse(prefix + tail)
        XCTAssertEqual(after.restore(anchor), after.body.range(of: "successor").location)
        let truncated = try parse(prefix)
        XCTAssertEqual(truncated.restore(anchor), truncated.body.range(of: "previous").location)
    }
    func testEditedParagraphUsesLocalContext() throws {
        let repeated = String(repeating: "相同的句子", count: 12)
        let prefix = "# Log\n\n\(repeated)\n\nUnique start\n\n"
        let before = try parse(prefix + repeated + " old\n\nUnique end")
        let anchor = try XCTUnwrap(before.anchor(before.body.range(of: repeated, options: .backwards).location))
        let after = try parse(prefix + "insert \(repeated) new\n\nUnique end")
        XCTAssertEqual(after.restore(anchor), after.body.range(of: repeated, options: .backwards).location)
    }
}

extension RevisionTests {
    func testRawComparisonIncludesEmptyMarkersAndPartialChunks() throws {
        let marker = Data([239, 187, 191])
        let chunk = 128 << 10
        for count in [0, 1, 3, 15, chunk - 1, chunk, chunk + 1, 2 * chunk - 1, 3 * chunk + 9] {
            for prefix in [Data(), marker, marker + marker] {
                let bytes = prefix + Data(repeating: 97, count: count)
                try bytes.write(to: file, options: .atomic)
                let doc = try FileReader.read(file)
                let revision = try FileReader.readRevision(
                    file, matching: doc.digest, comparing: [doc.byteReference])
                XCTAssertNil(revision.source)
                XCTAssertEqual(revision.digest, doc.digest)
                XCTAssertEqual(revision.stamp, Stamp(file))
                if !bytes.isEmpty {
                    try (bytes + Data([98])).write(to: file, options: .atomic)
                    XCTAssertTrue(FileReader.stillExtends(doc))
                }
            }
        }
    }

    func testRawComparisonReassemblesVerifiedPrefixAtUnalignedUnicode() throws {
        let chunk = 128 << 10
        var bytes = Data("\u{feff}\u{feff}".utf8)
        bytes.append(Data(repeating: 97, count: chunk - 8))
        bytes.append(Data("🧭\r\n".utf8))
        bytes.append(Data(repeating: 97, count: 2 * chunk + 3))
        let base = try Source(bytes, url: file)
        for offset in [0, 3, 6, chunk - 1, chunk, chunk + 1, chunk + 8, chunk * 2, bytes.count - 1] {
            var other = bytes
            if offset < 6 {
                other.replaceSubrange(offset..<(offset + 3), with: "ABC".utf8)
            } else {
                other[offset] ^= 1
            }
            let expected = try Source(other, url: file)
            try other.write(to: file, options: .atomic)
            let next = try FileReader.readRevision(file, matching: base.digest, comparing: [base.byteReference])
            let result = try XCTUnwrap(next.source)
            XCTAssertNotEqual(base.digest, next.digest)
            XCTAssertEqual(result.digest, expected.digest)
            XCTAssertEqual(next.digest, expected.digest)
            XCTAssertTrue(result.text.utf8.elementsEqual(expected.text.utf8))
            XCTAssertEqual(result.lineOffsets, expected.lineOffsets)
            XCTAssertEqual(result.lineBytes, expected.lineBytes)
        }
    }

    func testRawComparisonRequiresEligibleDigestAndStillChecksPeers() throws {
        let bytes = Data(repeating: 97, count: 280_000)
        try bytes.write(to: file)
        let current = try FileReader.read(file)
        let pending = try Source(bytes.dropLast() + Data([98]), url: file)
        let refs = [pending.byteReference, current.byteReference]
        let miss = try FileReader.readRevision(file, matching: pending.digest, comparing: refs)
        XCTAssertEqual(miss.source?.digest, current.digest)
        let same = try FileReader.readRevision(
            file, matching: current.digest, alternate: pending.digest, comparing: refs)
        XCTAssertNil(same.source)
        XCTAssertEqual(same.digest, current.digest)
        try Data(pending.text.utf8).write(to: file)
        let staged = try FileReader.readRevision(
            file, matching: current.digest, alternate: pending.digest, comparing: refs)
        XCTAssertNil(staged.source)
        XCTAssertEqual(staged.digest, pending.digest)
        let peer = try FileReader.readRevision(
            file, matching: nil, reusable: [pending.digest], comparing: refs)
        XCTAssertNil(peer.source)
        XCTAssertEqual(peer.digest, pending.digest)
    }

    func testRawComparisonDoesNotHideEncodingOrSizeErrors() throws {
        var bytes = Data(repeating: 97, count: 480_000)
        let previous = try Source(bytes, url: file)
        for value: UInt8 in [0, 255] {
            bytes[bytes.count - 1] = value
            try bytes.write(to: file, options: .atomic)
            XCTAssertThrowsError(try FileReader.readRevision(
                file, matching: previous.digest, comparing: [previous.byteReference])
            ) { XCTAssertEqual($0 as? Failure, .encoding) }
        }
        bytes[bytes.count - 1] = 97
        try bytes.write(to: file)
        XCTAssertThrowsError(try FileReader.readRevision(
            file, limit: bytes.count - 1, matching: previous.digest, comparing: [previous.byteReference])
        ) { XCTAssertEqual($0 as? Failure, .tooLarge) }
    }

    func testRawComparisonRejectsConcurrentReplacementAndTruncation() throws {
        let bytes = Data(repeating: 97, count: 3 << 20)
        let base = try Source(bytes, url: file)
        for truncate in [false, true] {
            try bytes.write(to: file, options: .atomic)
            var calls = 0
            XCTAssertThrowsError(try FileReader.readRevision(
                file, matching: base.digest, comparing: [base.byteReference],
                cancelled: {
                    calls += 1
                    if calls == 4 {
                        do {
                            if truncate {
                                let handle = try FileHandle(forWritingTo: self.file)
                                try handle.truncate(atOffset: 16)
                                try handle.close()
                            } else {
                                try bytes.write(to: self.file, options: .atomic)
                            }
                        } catch { XCTFail("Concurrent write failed") }
                    }
                    return false
                })
            ) { XCTAssertEqual($0 as? Failure, .unstable) }
            XCTAssertGreaterThanOrEqual(calls, 4)
        }
    }

    func testRevisionCancellationReachableInComparisonReadAndIndex() throws {
        let bytes = Data(repeating: 97, count: 2 << 20)
        try bytes.write(to: file)
        let original = try Source(bytes, url: file)
        for references in [[original.byteReference], []] {
            for stop in [1, 3, 6, 13] {
                var calls = 0
                XCTAssertThrowsError(try FileReader.readRevision(
                    file, matching: references.isEmpty ? nil : original.digest, comparing: references,
                    cancelled: {
                        calls += 1
                        return calls >= stop
                    })
                ) { XCTAssertTrue($0 is CancellationError) }
                XCTAssertEqual(calls, stop)
            }
        }
        var clusters = 0
        XCTAssertThrowsError(try Source.checkClusters(original.text as NSString, cancelled: {
            clusters += 1
            return clusters >= 2
        })) { XCTAssertTrue($0 is CancellationError) }
    }
}
