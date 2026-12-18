import XCTest
@testable import BarenCore

final class ReturnedOutputContributionsTests: XCTestCase {
    func testNestedOutputRunsBeforeTheUnconsumedSuffix() throws {
        var output = ReturnedOutputContributions()
        try output.prepend([.kern(1), .kern(2)], followedBy: [.penalty(-3), .kern(4)])
        guard case .kern(1)? = try output.next() else { return XCTFail("Missing first return") }
        var snapshot = output
        try output.prepend([.kern(5), .kern(6)], followedBy: [.kern(7), .kern(8)])
        XCTAssertEqual(output.generation, 2)
        var observed: [Int64] = []
        while let node = try output.next() {
            switch node {
            case .kern(let value), .penalty(let value): observed.append(value)
            default: XCTFail("Unexpected node")
            }
        }
        XCTAssertEqual(observed, [5, 6, 7, 8, 2, -3, 4])
        XCTAssertFalse(output.hasPending)
        XCTAssertEqual(output.generation, 2)
        guard case .kern(2)? = try snapshot.next() else { return XCTFail("Changed suspended output") }
        XCTAssertEqual(snapshot.generation, 1)
    }

    func testCancellationLeavesTheNextContributionUnread() async throws {
        var resumed = try await Task.detached {
            var output = ReturnedOutputContributions()
            try output.prepend([], followedBy: [.kern(8)])
            withUnsafeCurrentTask { $0?.cancel() }
            XCTAssertThrowsError(try output.next()) { XCTAssertTrue($0 is CancellationError) }
            return output
        }.value
        XCTAssertEqual(resumed.generation, 1)
        guard case .kern(8)? = try resumed.next() else { return XCTFail("Consumed a cancelled return") }
        XCTAssertFalse(resumed.hasPending)
    }

    func testCapacityIncludesBothListsAndOnlyTheUnreadTail() throws {
        var output = ReturnedOutputContributions()
        try output.prepend([], followedBy: [])
        XCTAssertEqual(output.generation, 0)
        try output.prepend([.kern(1)], followedBy: [.kern(2)])
        guard case .kern(1)? = try output.next() else { return XCTFail("Missing consumed node") }
        let rest = Array(repeating: NativeOutputContribution.kern(3), count: 65_534)
        XCTAssertThrowsError(try output.prepend([.kern(4), .kern(5)], followedBy: rest)) {
            XCTAssertEqual(String(describing: $0), "Returned native output material limit exceeded")
        }
        XCTAssertEqual(output.generation, 1)
        try output.prepend([.kern(6)], followedBy: rest)
        XCTAssertThrowsError(try output.prepend([.kern(7)], followedBy: []))
        XCTAssertEqual(output.generation, 2)
        guard case .kern(6)? = try output.next() else { return XCTFail("Partial return after rejection") }
        for _ in rest.indices {
            guard case .kern(3)? = try output.next() else { return XCTFail("Lost a retained node") }
        }
        guard case .kern(2)? = try output.next() else { return XCTFail("Lost the interrupted return") }
        XCTAssertNil(try output.next())
    }
}
