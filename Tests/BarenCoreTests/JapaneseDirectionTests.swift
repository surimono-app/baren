import XCTest
@testable import BarenCore

final class JapaneseDirectionTests: XCTestCase {
    private func compile(_ body: String, _ profile: BarenEngineProfile) throws -> String {
        let source = #"\documentclass{baren}\pagestyle{empty}\begin{document}"# + body + #"\end{document}"#
        let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source],
                                    fontProfile: .computerModern, engineProfile: profile)
        return doc.pages.flatMap(\.runs).map(\.text).joined()
    }

    func testHorizontalDirectionAtTheHeadOfEachList() throws {
        for profile in [BarenEngineProfile.pTeX, .upTeX] {
            let source = #"""
            \yoko\noindent\setbox0=\vbox{\yoko\hbox{\yoko A}}\box0
            \hbox{\def\hello{B}\yoko\yoko\ifydir\hello\fi}
            \vbox{\kern1pt\unkern\yoko\hbox{C}}
            \hbox{\kern1pt\unkern\yoko D}
            """#
            XCTAssertEqual(try compile(source, profile), "ABCD")
        }
    }

    func testNonemptyListsAndUnsupportedDirectionsStayExplicit() {
        for profile in [BarenEngineProfile.pTeX, .upTeX] {
            for body in [#"\hbox{A\yoko B}"#, #"\vbox{\hbox{A}\yoko\hbox{B}}"#,
                         #"\vbox{\kern0pt\yoko\hbox{B}}"#, #"\hbox{\kern0pt\yoko B}"#,
                         #"\hbox{\hskip0pt\yoko B}"#, #"\noindent A\yoko B"#,
                         #"\noindent A\par\yoko B"#, #"\noindent\yoko B"#, #"\indent\yoko B"#,
                         #"\hbox{\penalty0\yoko B}"#, #"\hbox{\hbox{}\yoko B}"#,
                         #"$\yoko a$"#, #"\hbox{\tate A}"#] {
                XCTAssertThrowsError(try compile(body, profile), body)
            }
        }
        XCTAssertThrowsError(try compile(#"\hbox{\yoko A}"#, .standard))
    }
}
