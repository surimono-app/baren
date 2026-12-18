import XCTest
@testable import BarenCore

final class InterlineGapTests: XCTestCase {
    private let baseline = TeXGlue(widthSP: 13, stretch: .init(amountSP: 17, order: 2),
                                   shrink: .init(amountSP: 7, order: 1))
    private let lineSkip = TeXGlue(widthSP: 4, stretch: .init(amountSP: 1),
                                   shrink: .init(amountSP: 3, order: 3))

    func testEqualGapUsesBaselineAndKeepsItsElasticityEvenAtNegativeLimits() throws {
        let job = EngineJob(project: .memory([:]))
        job.state.glues[.parameter("baselineskip")] = baseline
        job.state.glues[.parameter("lineskip")] = lineSkip
        for depth: Int64 in [-2, 3, 5, 8] {
            let width = 13 - depth - 8
            for delta: Int64 in [-1, 0, 1] {
                job.state.dimensions["lineskiplimit"] = width + delta
                let adjusted = TeXGlue(widthSP: width, stretch: baseline.stretch, shrink: baseline.shrink)
                XCTAssertEqual(job.interlineGlue(after: depth, before: 8), delta > 0 ? lineSkip : adjusted)
            }
        }
    }

    func testAlignmentKeepsEarlierGlueWhenNoalignChangesTheNextBaseline() throws {
        let source = #"""
        \documentclass{baren}\begin{document}
        \baselineskip=13pt plus3pt minus1pt\lineskip=4pt\lineskiplimit=2pt
        \def\cell{\vrule width1pt height5pt depth2pt}
        \setbox0=\vbox{\halign{#\hfil\cr
          \cell\cr\cell\cr
          \noalign{\global\baselineskip=30pt\relax}
          \cell\cr}}
        \typeout{BOX=\number\wd0/\number\ht0/\number\dp0}
        \box0\hbox{Z}
        \end{document}
        """#
        let result = try Baren.compile(entry: "main.tex", files: ["main.tex": source],
                                       fontProfile: .computerModern)
        // First height 5pt, then the original 13pt and the new 30pt.
        XCTAssertEqual(result.messages, ["BOX=65536/3145728/131072"])
    }

    func testIgnoreDepthIsInclusiveAndReadsLiveParameters() throws {
        let job = EngineJob(project: .memory([:]))
        job.state.glues[.parameter("baselineskip")] = baseline
        job.state.glues[.parameter("lineskip")] = lineSkip
        XCTAssertNil(job.interlineGlue(after: -65_536_001, before: 7))
        XCTAssertNil(job.interlineGlue(after: -65_536_000, before: 7))
        let adjacent = try XCTUnwrap(job.interlineGlue(after: -65_535_999, before: 7))
        XCTAssertEqual(adjacent.widthSP, 65_536_005)
        XCTAssertEqual(job.interlineGlue(after: 6, before: 8), lineSkip)
        job.state.glues[.parameter("baselineskip")] = TeXGlue(widthSP: 22)
        XCTAssertEqual(job.interlineGlue(after: 6, before: 8), TeXGlue(widthSP: 8))
    }
}
