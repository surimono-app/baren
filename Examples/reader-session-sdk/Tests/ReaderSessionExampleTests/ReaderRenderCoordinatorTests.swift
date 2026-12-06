import Foundation
import ReaderSessionExample
import XCTest

private actor SuspendedRenderer {
    private var requests: [Int: CheckedContinuation<String, any Error>] = [:]
    private var started: [Int: CheckedContinuation<Void, Never>] = [:]
    private var returned: Set<Int> = []
    private var finished: [Int: CheckedContinuation<Void, Never>] = [:]

    func render(_ value: Int) async throws -> String {
        defer {
            returned.insert(value)
            finished.removeValue(forKey: value)?.resume()
        }
        return try await withCheckedThrowingContinuation { continuation in
            requests[value] = continuation
            started.removeValue(forKey: value)?.resume()
        }
    }

    func waitUntilStarted(_ value: Int) async {
        if requests[value] != nil { return }
        await withCheckedContinuation { started[value] = $0 }
    }

    func waitUntilReturned(_ value: Int) async {
        if returned.contains(value) { return }
        await withCheckedContinuation { finished[value] = $0 }
    }

    func finish(_ value: Int, result: Result<String, any Error>) { requests.removeValue(forKey: value)?.resume(with: result) }
}

final class ReaderRenderCoordinatorTests: XCTestCase, @unchecked Sendable {
    private struct FailedRender: Error {}

    @MainActor
    func testCloseIsIdempotentDuringItsOwnNotification() {
        let coordinator = ReaderRenderCoordinator<Int, String> { String($0) }
        var notifications = 0
        coordinator.onChange = { [weak coordinator] state in
            XCTAssertEqual(state.phase, .closed)
            notifications += 1
            coordinator?.close()
        }
        coordinator.close()
        coordinator.close()
        XCTAssertEqual(notifications, 1)
        XCTAssertEqual(coordinator.state.phase, .closed)
    }

    @MainActor
    func testCancelIsIdempotentDuringItsOwnNotification() async throws {
        let coordinator = ReaderRenderCoordinator<Int, String> { String($0) }
        try coordinator.submit(1)
        await coordinator.waitForCurrentRequest()
        var notifications = 0
        coordinator.onChange = { [weak coordinator] state in
            XCTAssertEqual(state.phase, .ready)
            XCTAssertNil(state.requestID)
            notifications += 1
            coordinator?.cancel()
        }
        coordinator.cancel()
        coordinator.cancel()
        XCTAssertEqual(notifications, 1)
        XCTAssertEqual(coordinator.state.displayed, "1")
    }

    @MainActor
    func testLatestRequestWinsEvenWhenCancelledBackendFinishesLate() async throws {
        let backend = SuspendedRenderer()
        let coordinator = ReaderRenderCoordinator<Int, String> { try await backend.render($0) }
        try coordinator.submit(1)
        await backend.waitUntilStarted(1)
        try coordinator.submit(2)
        await backend.waitUntilStarted(2)
        await backend.finish(2, result: .success("Latest"))
        await coordinator.waitForCurrentRequest()
        XCTAssertEqual(coordinator.state.displayed, "Latest")
        await backend.finish(1, result: .success("Obsolete"))
        await backend.waitUntilReturned(1)
        for _ in 0..<10 { await Task.yield() }
        XCTAssertEqual(coordinator.state.phase, .ready)
        XCTAssertEqual(coordinator.state.displayed, "Latest")
    }

    @MainActor
    func testFailureAfterCancellationCannotReplaceCurrentProgress() async throws {
        let backend = SuspendedRenderer()
        let coordinator = ReaderRenderCoordinator<Int, String> { try await backend.render($0) }
        try coordinator.submit(1)
        await backend.waitUntilStarted(1)
        let latest = try coordinator.submit(2)
        await backend.waitUntilStarted(2)
        await backend.finish(1, result: .failure(FailedRender()))
        await backend.waitUntilReturned(1)
        for _ in 0..<10 { await Task.yield() }
        XCTAssertEqual(coordinator.state.phase, .running)
        XCTAssertEqual(coordinator.state.requestID, latest)
        XCTAssertNil(coordinator.state.errorDescription)
        await backend.finish(2, result: .success("Latest"))
        await coordinator.waitForCurrentRequest()
    }

    @MainActor
    func testCloseRejectsPendingResultAndFurtherRequests() async throws {
        let backend = SuspendedRenderer()
        let coordinator = ReaderRenderCoordinator<Int, String> { try await backend.render($0) }
        try coordinator.submit(1)
        await backend.waitUntilStarted(1)
        coordinator.close()
        await backend.finish(1, result: .success("Closed"))
        await backend.waitUntilReturned(1)
        for _ in 0..<10 { await Task.yield() }
        XCTAssertEqual(coordinator.state.phase, .closed)
        XCTAssertNil(coordinator.state.displayed)
        XCTAssertNil(coordinator.state.requestID)
        XCTAssertThrowsError(try coordinator.submit(2))
    }

    @MainActor
    func testCurrentFailureAndExplicitCancelKeepThePreviousGoodPreview() async throws {
        let backend = SuspendedRenderer()
        let coordinator = ReaderRenderCoordinator<Int, String> { try await backend.render($0) }
        try coordinator.submit(1)
        await backend.waitUntilStarted(1)
        await backend.finish(1, result: .success("Good"))
        await coordinator.waitForCurrentRequest()
        try coordinator.submit(2)
        await backend.waitUntilStarted(2)
        XCTAssertEqual(coordinator.state.displayed, "Good")
        await backend.finish(2, result: .failure(FailedRender()))
        await coordinator.waitForCurrentRequest()
        XCTAssertEqual(coordinator.state.phase, .failed)
        XCTAssertEqual(coordinator.state.displayed, "Good")
        XCTAssertNotNil(coordinator.state.errorDescription)
        try coordinator.submit(3)
        await backend.waitUntilStarted(3)
        coordinator.cancel()
        await backend.finish(3, result: .success("Cancelled"))
        await backend.waitUntilReturned(3)
        for _ in 0..<10 { await Task.yield() }
        XCTAssertEqual(coordinator.state.phase, .ready)
        XCTAssertEqual(coordinator.state.displayed, "Good")
        XCTAssertNil(coordinator.state.requestID)
    }

    @MainActor
    func testCallbackCanCloseSynchronouslyBeforeWorkStarts() async throws {
        let coordinator = ReaderRenderCoordinator<Int, String> { _ in XCTFail("Closed before operation starts"); return "No" }
        coordinator.onChange = { [weak coordinator] state in
            if state.phase == .running { coordinator?.close() }
        }
        try coordinator.submit(1)
        for _ in 0..<10 { await Task.yield() }
        XCTAssertEqual(coordinator.state.phase, .closed)
    }

    @MainActor
    func testCoordinatorDoesNotRetainAClosedWindowWhileOperationIsSuspended() async throws {
        let backend = SuspendedRenderer()
        var coordinator: ReaderRenderCoordinator<Int, String>? = .init { try await backend.render($0) }
        weak var released = coordinator
        try coordinator?.submit(1)
        await backend.waitUntilStarted(1)
        coordinator = nil
        XCTAssertNil(released)
        await backend.finish(1, result: .success("Late"))
        await backend.waitUntilReturned(1)
    }

    @MainActor
    func testDocumentCoordinatorsDoNotCancelEachOther() async throws {
        let backend = SuspendedRenderer()
        let first = ReaderRenderCoordinator<Int, String> { try await backend.render($0) }
        let second = ReaderRenderCoordinator<Int, String> { try await backend.render($0) }
        try first.submit(1)
        try second.submit(2)
        await backend.waitUntilStarted(1)
        await backend.waitUntilStarted(2)
        first.close()
        await backend.finish(1, result: .success("First"))
        await backend.finish(2, result: .success("Second"))
        await second.waitForCurrentRequest()
        XCTAssertEqual(first.state.phase, .closed)
        XCTAssertEqual(second.state.displayed, "Second")
    }
}
