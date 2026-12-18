import XCTest

@testable import ReaderRendering

final class DiagramFailuresTests: XCTestCase {
    private let a = Data([1]), b = Data([2]), c = Data([3])

    func testThreeMalformedGraphsPauseOnlyTheirDocument() {
        var state = DiagramFailures()
        for _ in 0..<2 { state.record([a], success: false, reset: false) }
        XCTAssertFalse(state.paused(a))
        state.record([b], success: true, reset: false)
        state.record([a], success: false, reset: false)
        XCTAssertTrue(state.paused(a))
        XCTAssertFalse(state.paused(b))
        state.forget(a)
        XCTAssertFalse(state.paused(a))
        XCTAssertTrue(state.isEmpty)
    }

    func testSharedJobCountsOneCrashRegardlessOfWindowCount() {
        var state = DiagramFailures()
        for _ in 0..<2 { state.record([a, b], success: false, reset: true) }
        XCTAssertFalse(state.paused(a))
        XCTAssertFalse(state.paused(c))
        state.record([c], success: false, reset: true)
        state.forget(c)
        XCTAssertTrue(state.paused(c))
        state.retry(a)
        XCTAssertFalse(state.paused(c))
        state.record([a, b], success: false, reset: false)
        XCTAssertTrue(state.paused(b))
        XCTAssertFalse(state.paused(a))
    }

    func testHealthyServiceBreaksCrashStreak() {
        var state = DiagramFailures()
        for _ in 0..<2 { state.record([a], success: false, reset: true) }
        state.record([a, b], success: true, reset: false)
        state.record([c], success: false, reset: true)
        XCTAssertFalse(state.paused(a))
        XCTAssertFalse(state.paused(c))
    }

    func testHistoryEvictsOldestDocument() {
        var state = DiagramFailures()
        for id in 0...128 {
            for _ in 0..<3 { state.record([Data([UInt8(id)])], success: false, reset: false) }
        }
        XCTAssertFalse(state.paused(Data([0])))
        XCTAssertTrue(state.paused(a))
        XCTAssertTrue(state.paused(Data([128])))
    }

    func testClosingWindowsOnlyClearsFailuresForTheLastViewOfAFile() {
        let paths = ["one", "two", "three"].map { URL(fileURLWithPath: "/\($0)/README.md", isDirectory: false) }
        let keys = paths.map(Mermaid.fileKey)
        var state = DiagramFailures()
        for _ in 0..<3 { state.record(Set(keys), success: false, reset: false) }
        state.forgetClosed([paths[0], paths[1], paths[0]], keeping: [paths[1], paths[1]])
        XCTAssertFalse(state.paused(keys[0]))
        XCTAssertTrue(state.paused(keys[1]))
        XCTAssertTrue(state.paused(keys[2]))
        state.forgetClosed([paths[1], paths[2]], keeping: [])
        XCTAssertTrue(state.isEmpty)
    }

    func testEmptyFailureListDoesNotEvaluateOtherWindows() {
        var state = DiagramFailures()
        let path = URL(fileURLWithPath: "/work/a.md", isDirectory: false)
        let unseen = [path].lazy.map { url in
            XCTFail("A healthy window should not scan its peers")
            return url
        }
        state.forgetClosed(unseen, keeping: unseen)
        state.record([a], success: false, reset: false)
        state.forgetClosed([path], keeping: unseen)
        XCTAssertFalse(state.isEmpty)
    }

    func testClosingAliasKeepsPausedDocumentAndServiceCrashBudget() {
        let url = URL(fileURLWithPath: "/work/a.md", isDirectory: false)
        let alias = URL(fileURLWithPath: "/work/./a.md", isDirectory: false)
        let key = Mermaid.fileKey(url)
        var state = DiagramFailures()
        for _ in 0..<3 { state.record([key], success: false, reset: false) }
        state.forgetClosed([url], keeping: [alias])
        XCTAssertTrue(state.paused(key))
        for _ in 0..<3 { state.record([key], success: false, reset: true) }
        state.forgetClosed([alias], keeping: [])
        XCTAssertTrue(state.isEmpty)
        XCTAssertTrue(state.paused(key))
    }
}
