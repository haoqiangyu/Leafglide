import Foundation
import XCTest

@testable import ReaderCore

final class WorkLaneTests: XCTestCase {
    private final class Payload: Sendable {}
    @MainActor func testEarlySubmitHappensOnlyOnceAndRespectsCancellation() async throws {
        let lane = WorkLane(limit: 1)
        let done = expectation(description: "One search")
        done.assertForOverFulfill = true
        let stale = BlockOperation { XCTFail("Superseded search") }
        let old = lane.schedule(stale, after: 0.03)
        stale.cancel()
        old.submitNow()
        let operation = BlockOperation { done.fulfill() }
        let pending = lane.schedule(operation, after: 0.03)
        XCTAssertEqual(lane.count, 0)
        pending.submitNow()
        pending.submitNow()
        XCTAssertEqual(lane.count, 1)
        await fulfillment(of: [done], timeout: 2)
        try await Task.sleep(nanoseconds: 60_000_000)
        withExtendedLifetime((operation, stale)) {}
    }

    @MainActor func testRapidReplacementRetainsOnlyLastPendingCapture() async throws {
        let lane = WorkLane(limit: 1)
        let gate = DispatchSemaphore(value: 0)
        let started = expectation(description: "Worker occupied")
        let first = BlockOperation {
            started.fulfill()
            _ = gate.wait(timeout: .now() + 3)
        }
        lane.submit(first)
        await fulfillment(of: [started], timeout: 1)
        var latest: BlockOperation?
        weak var previousPayload: Payload?
        for _ in 0..<1_000 {
            latest?.cancel()
            latest = nil
            XCTAssertNil(previousPayload)
            let payload = Payload()
            previousPayload = payload
            latest = BlockOperation { [payload] in
                XCTFail("Superseded request executed \(payload)")
            }
            lane.submit(latest!)
            XCTAssertEqual(lane.count, 2)
        }
        latest?.cancel()
        let finished = expectation(description: "Latest request executed")
        let final = BlockOperation { finished.fulfill() }
        lane.submit(final)
        gate.signal()
        await fulfillment(of: [finished], timeout: 2)
        withExtendedLifetime(final) {}
    }

    @MainActor func testAdmissionSeesPrecedingPublicationAndSkipsCancelledWork() async {
        let lane = WorkLane(limit: 1)
        let gate = DispatchSemaphore(value: 0)
        @MainActor final class Log { var events = [String]() }
        let log = Log()
        let done = expectation(description: "Final worker completed")
        let first = BlockOperation {
            _ = gate.wait(timeout: .now() + 3)
            DispatchQueue.main.async { log.events.append("published") }
        }
        let cancelled = BlockOperation { XCTFail("Cancelled operation ran") }
        let final = BlockOperation { done.fulfill() }
        lane.submit(first) { log.events.append("first") }
        lane.submit(cancelled) { XCTFail("Cancelled operation admitted") }
        lane.submit(final) {
            XCTAssertTrue(Thread.isMainThread)
            log.events.append("last")
        }
        cancelled.cancel()
        XCTAssertEqual(log.events, ["first"])
        gate.signal()
        await fulfillment(of: [done], timeout: 2)
        XCTAssertEqual(log.events, ["first", "published", "last"])
        withExtendedLifetime([first, cancelled, final]) {}
    }
    @MainActor func testIndependentWindowsSurviveCancellationInOneWindow() async {
        let lane = WorkLane(limit: 1)
        let finished = expectation(description: "Both active owners completed")
        finished.expectedFulfillmentCount = 2
        let a = BlockOperation { finished.fulfill() }
        let b = BlockOperation { XCTFail("Cancelled window task ran") }
        let c = BlockOperation { finished.fulfill() }
        lane.submit(a)
        lane.submit(b)
        lane.submit(c)
        b.cancel()
        await fulfillment(of: [finished], timeout: 2)
        withExtendedLifetime([a, b, c]) {}
    }
}
