import XCTest
@testable import BarenCore

final class PDFMarginParameterTests: XCTestCase {
    // pdfTeX 1.40.26 with the pinned pdflatex format in PDF and DVI mode.
    // The LaTeX3 aliases have the same meaning, but are not primitive names.
    private let names = ["pdflinkmargin", "pdfdestmargin", "pdfthreadmargin"]

    func testOriginalsAndSavedAliasesInBothModes() throws {
        for profile in [BarenEngineProfile.standard, .dvi, .pdfTeX] {
            for name in names {
                let source = #"""
                \ExplSyntaxOn
                \ifpdfprimitive\\#(name)\else\bad\fi
                \ifpdfprimitive\tex_\#(name):D\bad\fi
                \ifx\tex_\#(name):D\\#(name)\else\bad\fi
                \typeout{INIT=\the\\#(name)}
                \let\m\\#(name)
                \begingroup
                  \def\done{\typeout{SCAN=\number\m}}
                  \afterassignment\done\m=-23sp\relax
                  \advance\tex_\#(name):D by9sp\relax
                  \typeout{VALUE=\the\\#(name)}
                  \let\\#(name)\relax
                  \ifpdfprimitive\\#(name)\bad\fi
                  \typeout{SAVED=\the\m}
                \endgroup
                \typeout{RESTORED=\the\m}
                \begingroup\global\\#(name)=2pt\endgroup
                \typeout{GLOBAL=\the\tex_\#(name):D}
                """#
                let output = try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex": source], engineProfile: profile)
                XCTAssertEqual(output.messages, [
                    "INIT=0.0pt", "SCAN=-23", "VALUE=-0.00021pt", "SAVED=-0.00021pt",
                    "RESTORED=0.0pt", "GLOBAL=2.0pt",
                ], name)
            }
        }
    }

    func testDistinctDimensionsAndLocalScope() throws {
        let text = #"""
        \pdflinkmargin=2pt \pdfdestmargin=.5pt \pdfthreadmargin=-1pt
        \def\showall{\typeout{M=\the\pdflinkmargin,\the\pdfdestmargin,\the\pdfthreadmargin}}
        {\advance\pdfdestmargin by 2\pdflinkmargin \multiply\pdfthreadmargin by 3\showall}
        \showall
        """#
        let result = try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex": text], engineProfile: .pdfTeX)
        XCTAssertEqual(result.messages, ["M=2.0pt,4.5pt,-3.0pt", "M=2.0pt,0.5pt,-1.0pt"])
    }

    func testNoPDFMarginsInJapaneseFormats() throws {
        let checks = names.map { name in
            #"\ifdefined\\#(name)\bad\fi\ifdefined\tex_\#(name):D\bad\fi"#
        }.joined(separator: "\n")
        let source = "\\ExplSyntaxOn\n" + checks + "\n\\typeout{DONE}"
        for profile in [BarenEngineProfile.pTeX, .upTeX] {
            let result = try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex": source], engineProfile: profile)
            XCTAssertEqual(result.messages, ["DONE"])
        }
    }

    func testSettingMarginDoesNotEnableUnsupportedAnnotations() {
        for name in ["pdfstartlink", "pdfthread"] {
            let source = "\\pdflinkmargin=1pt\\pdfthreadmargin=2pt\\" + name + "{}"
            XCTAssertThrowsError(try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex": source], engineProfile: .pdfTeX))
        }
    }
}
