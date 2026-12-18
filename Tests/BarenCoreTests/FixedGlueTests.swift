import XCTest
@testable import BarenCore

final class FixedGlueTests: XCTestCase {
    func testAxesShareOrdersAndSignsButCannotSubstituteForEachOther() {
        let fil = TeXGluePart(amountSP: 65_536, order: 1)
        let pairs: [(String, TeXGlue)] = [
            ("fil", TeXGlue(stretch: fil)),
            ("fill", TeXGlue(stretch: .init(amountSP: 65_536, order: 2))),
            ("filneg", TeXGlue(stretch: .init(amountSP: -65_536, order: 1))),
            ("ss", TeXGlue(stretch: fil, shrink: fil))
        ]
        let job = EngineJob(project: .memory([:]))
        XCTAssertEqual(FixedGlue.names.count, 8)
        for (suffix, value) in pairs {
            for (prefix, axis) in [("h", FixedGlue.Axis.horizontal), ("v", .vertical)] {
                let name = prefix + suffix
                XCTAssertTrue(job.isOriginalPrimitive(job.controlToken(name)), name)
                XCTAssertEqual(FixedGlue(name, along: axis)?.value, value, name)
                XCTAssertNil(FixedGlue(name, along: axis == .horizontal ? .vertical : .horizontal), name)
            }
        }
        XCTAssertNil(FixedGlue("vskip", along: .vertical))
        XCTAssertNil(FixedGlue("hskip", along: .horizontal))
    }

    func testLeaderRequiresGlueOnTheSameAxisEvenThroughAliases() throws {
        for (axis, name, other) in [(FixedGlue.Axis.horizontal, "hfilneg", "vss"),
                                   (.vertical, "vss", "hfill")] {
            let job = EngineJob(project: .memory([:]))
            let alias = job.controlToken("savedskip")
            job.assign(alias.symbol, .alias(.control(name)), global: false)
            try job.push([job.controlToken("relax"), alias])
            XCTAssertEqual(try job.scanLeaderGlue(axis), FixedGlue(rawValue: name)?.value)
            job.assign(alias.symbol, .alias(.control(other)), global: false)
            try job.push([alias])
            XCTAssertThrowsError(try job.scanLeaderGlue(axis)) {
                let reason = axis == .horizontal ? "Expected horizontal glue after a leader box"
                                                 : "Vertical leaders require vertical glue"
                XCTAssertTrue(String(describing: $0).contains(reason), String(describing: $0))
            }
        }
    }

    func testSavedVerticalFillEndsPackedParagraphAndRetainsItsOrder() throws {
        let source = #"""
        \documentclass{baren}
        \begin{document}
        \let\savedfill\vfill \def\vfill{X}
        \setbox4=\vbox{\noindent A\savedfill
          \edef\trace{FILL=\number\gluestretch\lastskip/\number\gluestretchorder\lastskip}
          \typeout{\trace}\hbox{B}}
        \noindent\box4
        \end{document}
        """#
        let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source], fontProfile: .computerModern)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("FILL=") }, ["FILL=65536/2"])
        XCTAssertEqual(doc.pages.flatMap(\.runs).filter { $0.role == "body" }.map(\.text).joined(), "AB")
    }

    func testMathAcceptsOnlyHorizontalFillAndKeepsLastSkipInPoints() throws {
        let job = EngineJob(project: .memory([:]))
        var captured: [ScannedMathGlue] = []
        for command in FixedGlue.allCases {
            let count = captured.count
            let previous = job.mathLastSkip
            let text = try job.mathCommandFragment(command.rawValue, scannedGlues: &captured)
            if command.axis == .horizontal {
                XCTAssertEqual(text, ScannedMathGlue.marker)
                XCTAssertEqual(captured.count, count + 1)
                XCTAssertEqual(captured.last?.value, command.value)
                XCTAssertEqual(job.mathLastSkip?.value, command.value)
                XCTAssertEqual(job.mathLastSkip?.mu, false)
            } else {
                XCTAssertNil(text)
                XCTAssertEqual(captured.count, count)
                XCTAssertEqual(job.mathLastSkip, previous)
            }
        }
    }
}
