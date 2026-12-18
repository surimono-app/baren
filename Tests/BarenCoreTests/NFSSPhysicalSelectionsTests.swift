import XCTest
@testable import BarenCore

final class NFSSPhysicalSelectionsTests: XCTestCase {
    private let original = NFSSPhysicalFont(name: "cmr10", sizeSP: 655_360, hyphen: 45, skew: nil)
    private let replacement = NFSSPhysicalFont(name: "cmr12", sizeSP: 786_432, hyphen: 45, skew: nil)

    private func request(_ offset: Int) -> NFSSSelectionKey {
        .init(descriptor: "OT1/cmr/m/n", size: 655_360 + Int64(offset))
    }

    func testFullSelectionsPermitReplacementButNeverEvictAnotherRequest() throws {
        let job = EngineJob(project: .memory([:]))
        for i in 0..<4096 { try job.cacheLatinFont(original, for: request(i)) }
        XCTAssertThrowsError(try job.cacheLatinFont(replacement, for: request(4096))) { error in
            XCTAssertEqual((error as? EngineDiagnostic)?.reason, "NFSS font instance limit exceeded")
        }
        XCTAssertNil(job.selectedLatinFonts[request(4096)])
        try job.cacheLatinFont(replacement, for: request(0))
        XCTAssertEqual(job.selectedLatinFonts[request(0)], replacement)
        for i in 1..<4096 { XCTAssertEqual(job.selectedLatinFonts[request(i)], original) }
        XCTAssertTrue(job.nfssFonts.body.isEmpty)
    }

    func testFullTimesPickupRequiresAnExactHitWithoutReplacingIt() throws {
        let job = EngineJob(project: .memory([:]))
        func times(at size: Int64) -> NFSSBodyFontRequest {
            .init(key: "T1/ptm/m/n/\(size)", fields: ["T1", "ptm", "m", "n"],
                  sizeText: String(size), sizeSP: size * 65_536)
        }
        let acquired = FontInstance(name: "ptmr8t", size: 9 * 65_536)
        try job.retainDeclaredTimesSelection(acquired, for: times(at: 9))
        try job.cacheLatinFont(original, for: times(at: 10).timesPhysicalKey)
        for i in 0..<4094 { try job.cacheLatinFont(original, for: request(i)) }

        try job.retainDeclaredTimesSelection(acquired, for: times(at: 9))
        XCTAssertEqual(job.selectedLatinFonts[times(at: 9).timesPhysicalKey]?.name, "ptmr8t")
        for (size, reason) in [(Int64(10), "Unsupported declared T1 Times pickup font cache"),
                               (Int64(11), "NFSS font instance limit exceeded")] {
            let requested = FontInstance(name: "ptmr8t", size: size * 65_536)
            XCTAssertThrowsError(try job.retainDeclaredTimesSelection(requested, for: times(at: size))) { error in
                XCTAssertEqual((error as? EngineDiagnostic)?.reason, reason)
            }
        }
        XCTAssertEqual(job.selectedLatinFonts[times(at: 10).timesPhysicalKey], original)
        XCTAssertNil(job.selectedLatinFonts[times(at: 11).timesPhysicalKey])
    }

    func testOnlyExplicitCopiesShareTheInitialSelectionAndThenDiverge() throws {
        let parent = EngineJob(project: .memory([:]))
        let child = EngineJob(project: .memory([:]))
        try parent.cacheLatinFont(original, for: request(0))
        child.inheritTeXState(from: parent)
        XCTAssertNil(child.selectedLatinFonts[request(0)])

        child.selectedLatinFonts = parent.selectedLatinFonts
        try child.cacheLatinFont(replacement, for: request(0))
        XCTAssertEqual(child.selectedLatinFonts[request(0)], replacement)
        XCTAssertEqual(parent.selectedLatinFonts[request(0)], original)
    }
}
