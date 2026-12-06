import XCTest
@testable import BarenCore

final class PDFAbsoluteConditionTests: XCTestCase {
    func testSignedQuantitiesAliasesAndBranchTypes() throws {
        let input = #"""
        \let\magnitude\ifpdfabsnum
        \magnitude -2147483647=2147483647 \typeout{integer=\the\currentiftype}\fi
        \unless\ifpdfabsdim -1pt<65536sp \typeout{dimension=\the\currentiftype}\fi
        \iffalse\ifpdfabsnum\unknown\else\unknown\fi\else\typeout{skipped}\fi
        \ifpdfprimitive\ifpdfabsnum\typeout{original}\fi
        """#
        let output = try Baren.compile(entry: "main.tex", files: ["main.tex":input])
        XCTAssertEqual(output.messages, ["integer=23","dimension=-24","skipped","original"])
    }

    func testAbsoluteComparisonsAreAbsentInUpTeX() throws {
        let input = #"""
        \ifdefined\ifpdfabsnum\typeout{yes}\else\typeout{no-num}\fi
        \ifdefined\ifpdfabsdim\typeout{yes}\else\typeout{no-dim}\fi
        """#
        let output = try Baren.compile(entry: "main.tex", files: ["main.tex":input], engineProfile: .upTeX)
        XCTAssertEqual(output.messages, ["no-num","no-dim"])
    }
}
