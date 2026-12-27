@testable import BarenLua
import XCTest

final class LifetimeTests: XCTestCase {
    func testSeparateChunksWithinOneDocument() throws {
        XCTAssertEqual(try StateExamples.check(), 43)
    }

    func testIntegerLoopsWrapAndLeaveTheirResultForTheNextChunk() throws {
        let job = LuaDocument(generation: 1, work: 200_000, bytes: 1_048_576,
                              lifetime: .document, checkpoint: {})
        let source = """
            local n = 0
            for i = 0x7ffffffffffffffe, 0x7fffffffffffffff do
                n = n + 1
                if n == 4 then positive = i; break end
            end
            n = 0
            for i = 0x8000000000000001, 0x8000000000000000, -1 do
                n = n + 1
                if n == 4 then negative = i; break end
            end
            """
        try job.execute(Array(source.utf8), generation: 1)
        let values = try job.evaluate(Array("return positive, negative, n, i".utf8), generation: 1)
        XCTAssertEqual(values, [.integer(Int64.min + 1), .integer(Int64.max - 1), .none, .none])
    }

    func testGenerationIsolationAndFailedSharedCalls() throws {
        XCTAssertGreaterThan(try LifetimeExamples.check(), 0)
    }

    func testRevocationAtEveryCrossChunkCheckpoint() throws {
        let counts = try LifetimeStress.checkpoints()
        XCTAssertEqual(counts.count, 2)
    }

    func testEachClosureUsesTheCodeAndEnvironmentOfItsOwnChunk() throws {
        try LifetimeStress.closures()
    }

    func testErrorsInEarlierChunksAndFailuresAtTheBoundary() throws {
        try LifetimeExamples.boundaries()
    }

    private final class ArenaProbe {
        weak var value: LuaVM?
    }

    func testInvalidationReleasesArenaWhileTheDocumentIsAlive() throws {
        let job = LuaDocument(generation: 1, work: 200_000, bytes: 1_048_576,
                              lifetime: .document, checkpoint: {})
        try job.execute(Array("t={}; t.f=function() return t end; t[t]=t.f".utf8), generation: 1)
        let arena = ArenaProbe()
        arena.value = job.shared
        XCTAssertNotNil(arena.value)
        job.invalidate()
        withExtendedLifetime(job) { XCTAssertNil(arena.value) }
    }

    func testCheckpointErrorIsNotAttributedToTheLuaFunction() throws {
        let supplied = LuaError(.runtime, 90, "owner")
        var armed = false
        var polls = 0
        let job = LuaDocument(generation: 1, work: 200_000, bytes: 1_048_576, lifetime: .document) {
            if armed {
                polls += 1
                if polls == 8 { throw supplied }
            }
        }
        try job.execute(Array("function spin() while true do end end".utf8), generation: 1)
        let arena = ArenaProbe()
        arena.value = job.shared
        armed = true
        XCTAssertThrowsError(try job.execute(Array("spin()".utf8), generation: 1)) {
            XCTAssertEqual($0 as? LuaError, supplied)
        }
        XCTAssertEqual(polls, 8)
        withExtendedLifetime(job) { XCTAssertNil(arena.value) }
    }
}
