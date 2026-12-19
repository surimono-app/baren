import XCTest
@testable import BarenCore

final class DirectShipoutTests: XCTestCase {
    private func compile(_ body: String) throws -> PageDocument {
        try Baren.compile(entry: "main.tex", files: ["main.tex":
            "\\documentclass{baren}\\begin{document}\n" + body + "\n\\end{document}"],
            fontProfile: .computerModern)
    }

    func testDirectShipoutKeepsPageCounterAndResetsDeadcyclesAfterWrites() throws {
        let document = try compile(#"""
        \vsize=40pt
        \output{\shipout\box255\immediate\write16{AFTER:\number\deadcycles/\number\count0}}
        \hbox{A\write16{WRITE:\number\deadcycles/\number\count0}}\penalty-10000
        \hbox{B}\penalty-10000
        """#)
        XCTAssertEqual(Array(document.pages.prefix(2)).map { $0.runs.map(\.text).joined() }, ["A", "B"])
        XCTAssertEqual(Array(document.messages.prefix(3)), ["WRITE:1/1", "AFTER:0/1", "AFTER:0/1"])
    }

    func testPhysicalCountersIncludeCopiesAndExcludeVoidShipouts() throws {
        let document = try compile(#"""
        \vsize=40pt\output{\shipout\copy255\shipout\box255\shipout\box255
          \immediate\write16{AFTER:\the\ReadonlyShipoutCounter/\thetotalpages/\thepage}}
        \hbox{A\write16{PHYSICAL:\the\ReadonlyShipoutCounter/\thetotalpages/\thepage}}\penalty-10000
        """#)
        XCTAssertEqual(Array(document.messages.prefix(3)), ["PHYSICAL:1/1/1", "PHYSICAL:2/2/1", "AFTER:2/2/1"])
    }

    func testCopiedOutputShipsTwiceWithoutConsumingTheFirstOccurrence() throws {
        let document = try compile(#"""
        \vsize=40pt\output{\shipout\copy255\shipout\box255}
        \hbox{A}\penalty-10000
        """#)
        XCTAssertEqual(Array(document.pages.prefix(2)).map { $0.runs.map(\.text).joined() }, ["A", "A"])
    }

    func testDirectConstructorsPackTheirMaterialBeforeShipping() throws {
        for operand in [#"\hbox to80.125pt{A\hfil B}"#,
                        #"\vbox{\hbox{A}\kern3.25pt\hbox{B}}"#] {
            let document = try compile(#"\output{\setbox0=\box255\shipout"# + operand
                + #"}\hbox{Discarded}\penalty-10000"#)
            let page = try XCTUnwrap(document.pages.first)
            XCTAssertEqual(page.runs.map(\.text).joined(), "AB")
        }
    }

    func testConstructorAftergroupRunsAfterThePhysicalWrite() throws {
        let document = try compile(#"""
        \def\After{\immediate\write16{AFTERGROUP}}
        \output{\setbox0=\box255
          \shipout\hbox{A\write16{SHIPPED}\aftergroup\After}
          \immediate\write16{AFTER-OUTPUT}}
        \hbox{Discarded}\penalty-10000
        """#)
        XCTAssertEqual(Array(document.messages.prefix(3)), ["SHIPPED", "AFTERGROUP", "AFTER-OUTPUT"])
    }

    func testConstructorCannotHideANewGlobalBoxCallback() throws {
        XCTAssertThrowsError(try compile(#"""
        \output{\setbox0=\box255
          \shipout\hbox{\global\everyhbox{\typeout{MUST-RUN}}A}}
        \hbox{Discarded}\penalty-10000
        """#)) {
            XCTAssertTrue(String(describing: $0).contains("Direct shipout with nonempty box callbacks is unsupported"))
        }
    }

    func testNestedShipoutDuringConstructorHasAnExplicitBoundary() throws {
        XCTAssertThrowsError(try compile(#"""
        \output{\shipout\hbox{A\shipout\box255}}
        \hbox{Discarded}\penalty-10000
        """#)) {
            XCTAssertTrue(String(describing: $0).contains("Nested direct shipout while constructing its operand is unsupported"))
        }
    }

    func testNonemptyShipoutHookCannotBeSilentlyOmitted() throws {
        XCTAssertThrowsError(try compile(#"""
        \AddToHook{shipout/before}{\typeout{MUST-RUN}}
        \output{\shipout\box255}\hbox{A}\penalty-10000
        """#)) {
            XCTAssertTrue(String(describing: $0).contains("Direct shipout with nonempty shipout/before hook is unsupported"), String(describing: $0))
        }
    }

    func testRawShipoutOutsideTheFiniteOutputContextHasAnExplicitBoundary() throws {
        XCTAssertThrowsError(try compile(#"\setbox0=\hbox{A}\shipout\box0"#)) {
            XCTAssertTrue(String(describing: $0).contains("Direct shipout requires a single-column explicit output routine"), String(describing: $0))
        }
    }

    func testHBoxCallbackAtDirectShipoutCannotBeSilentlyOmitted() throws {
        XCTAssertThrowsError(try compile(#"""
        \output{\everyhbox{\typeout{MUST-RUN}}\shipout\box255}
        \hbox{A}\penalty-10000
        """#)) {
            XCTAssertTrue(String(describing: $0).contains("Direct shipout with nonempty box callbacks is unsupported"), String(describing: $0))
        }
    }

    func testVBoxCallbackAtDirectShipoutCannotBeSilentlyOmitted() throws {
        XCTAssertThrowsError(try compile(#"""
        \output{\everyvbox{\typeout{MUST-RUN}}\shipout\box255}
        \hbox{A}\penalty-10000
        """#)) {
            XCTAssertTrue(String(describing: $0).contains("Direct shipout with nonempty box callbacks is unsupported"), String(describing: $0))
        }
    }
}
