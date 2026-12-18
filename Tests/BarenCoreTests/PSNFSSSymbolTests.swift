import Foundation
import XCTest
@testable import BarenCore

final class PSNFSSSymbolTests: XCTestCase {
    private func compile(_ body: String, preamble: String = "", omit: String = "") throws -> PageDocument {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/psnfss-symbols")
        var files = ["main.tex": #"\documentclass{baren}\pagestyle{empty}"# + preamble +
                     #"\begin{document}"# + body + #"\end{document}"#]
        for family in ["pcr", "ptm"] {
            for encoding in ["ot1", "oml", "oms"] {
                let file = encoding + family + ".fd"
                let folder = file == "ot1pcr.fd" ? root.deletingLastPathComponent().appendingPathComponent("psnfss-courier") : root
                if file != omit { files[file] = try String(contentsOf: folder.appendingPathComponent(file), encoding: .utf8) }
            }
        }
        return try Baren.compile(entry: "main.tex", files: files, fontProfile: .computerModern, engineProfile: .dvi)
    }

    func testTextPunctuationUsesLiveSubstitutionsAndRestoresTheSurroundingFont() throws {
        let document = try compile(#"""
        \def\probe#1#2#3#4{\fontsize{#1}{18}\usefont{OT1}{#2}{#3}{#4}%
          \setbox0=\hbox{A\textless X\textgreater Y\textbar Z\textbackslash\textbraceleft V\textbraceright B}%
          \typeout{\number\wd0/\number\ht0/\number\dp0/\number\hyphenchar\font}%
          \noindent\box0\par}
        \probe{9}{ptm}{m}{n}\probe{10}{ptm}{b}{it}\probe{13.7}{ptm}{m}{n}\probe{13.7}{pcr}{m}{n}
        """#)
        // Original latex and pdflatex, including the nearest 14.4 pt CM designs.
        XCTAssertEqual(document.messages, [
            "4477873/442368/147456/45", "5061528/491520/163840/45",
            "6855525/707788/235929/45", "6347366/707788/235929/-1"
        ])
        let runs = document.pages.flatMap(\.runs)
        XCTAssertEqual(runs.filter { $0.texSlot == 60 }.map(\.texFont), ["cmmi9", "cmmib10", "cmmi12", "cmmi12"])
        XCTAssertEqual(runs.filter { $0.texSlot == 106 }.map(\.texFont), ["cmsy9", "cmbsy10", "cmsy10", "cmsy10"])
        XCTAssertEqual(runs.filter { $0.texSlot == 60 }.map(\.sizeSP), [589824, 655360, 943718, 943718])
        XCTAssertEqual(runs.filter { $0.texSlot == 66 }.map(\.texFont), ["ptmr7t", "ptmbi7t", "ptmr7t", "pcrr7t"])
        XCTAssertEqual(runs.last?.sizeSP, 897843)
        XCTAssertNoThrow(try document.classicDVI())
    }

    func testTextAndFormulaOrderKeepsBothPhysicalSizes() throws {
        for body in [#"\textless$x$"#, #"$x$\textless"#] {
            let document = try compile(#"\fontsize{13.7}{18}\usefont{OT1}{ptm}{m}{n}\setbox0=\hbox{"# + body +
                #"}\typeout{\number\wd0/\number\ht0/\number\dp0}\noindent\box0"#)
            XCTAssertEqual(document.messages, ["1243805/497025/25166"])
            let runs = document.pages.flatMap(\.runs)
            XCTAssertEqual(runs.map(\.texFont), ["cmmi12", "cmmi12"])
            XCTAssertEqual(runs.map(\.sizeSP), [943718, 943718])
        }
    }

    func testExplicitSymbolDeclarationsTakePrecedenceAndWrongRolesStop() throws {
        let setup = #"\DeclareFontFamily{OML}{ptm}{}\DeclareFontShape{OML}{ptm}{m}{n}{<->"#
        let body = #"\usefont{OT1}{ptm}{m}{n}\noindent A\textless B"#
        let result = try compile(body, preamble: setup + "cmmi7}{}")
        XCTAssertEqual(result.pages.flatMap(\.runs).map(\.texFont), ["ptmr7t", "cmmi7", "ptmr7t"])
        XCTAssertThrowsError(try compile(body, preamble: setup + "cmsy10}{}")) {
            XCTAssertTrue(String(describing: $0).contains("Unavailable PSNFSS math symbol"))
        }
        XCTAssertThrowsError(try compile(body, omit: "omlptm.fd")) {
            XCTAssertTrue(String(describing: $0).contains("omlptm.fd"))
        }
    }
}
