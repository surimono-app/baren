import Foundation
import XCTest
@testable import BarenCore

final class PlainFootnoteSeriesTests: XCTestCase {
    override func setUpWithError() throws {
        let root = try ReferenceTeX.current.distribution()
        guard FileManager.default.fileExists(atPath: root.appendingPathComponent("tex/latex/ncctools/manyfoot.sty").path)
        else { throw XCTSkip("Tests use an external manyfoot installation") }
    }

    private func compile(_ body: String, columns: String = "", observer: Bool = false,
                         extra: String = "") throws -> PageDocument {
        let texmf = try ReferenceTeX.current.distribution()
        var files: [String: String] = [:], origins: [String: String] = [:]
        let packages = ["base/article.cls", "base/size10.clo", "ncctools/nccfoots.sty", "ncctools/manyfoot.sty"]
            + (observer ? ["fancyhdr/fancyhdr.sty"] : [])
        for path in packages {
            let url = texmf.appendingPathComponent("tex/latex/" + path)
            guard FileManager.default.fileExists(atPath: url.path) else { throw XCTSkip("Missing " + path) }
            files[url.lastPathComponent] = try String(contentsOf: url, encoding: .utf8)
            origins[url.lastPathComponent] = "texmf-dist/tex/latex/" + path
        }
        files["main.tex"] = #"""
        \documentclass\#(columns){article}
        \usepackage{manyfoot}
        \#(observer ? #"\usepackage{fancyhdr}"# : "")
        \makeatletter
        \def\stripefootnoterule{\kern-3\p@\hrule\@width\columnwidth\kern 2.6\p@}
        \SelectFootnoteRule[2]{stripe}\DeclareNewFootnote{credit}
        \SelectFootnoteRule[2]{stripe}\DeclareNewFootnote{notice}
        \pagestyle{empty}
        \#(extra)
        \begin{document}
        \#(body)
        \end{document}
        """#
        return try Baren.compileProject(entry: "main.tex", files: files, byteFiles: [:],
            origins: origins, distributionFiles: origins.keys.sorted(), maxPasses: 1,
            fontProfile: .computerModern, engineProfile: .dvi).document
    }

    func testEmptySeriesClearWithoutAnExtraPage() throws {
        for observer in [false, true] {
            let doc = try compile(#"\clearpage\noindent A\par\clearpage\clearpage\noindent B"#, observer: observer)
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["A", "B"])
            XCTAssertTrue(doc.pages.allSatisfy { $0.rules.isEmpty })
        }
    }

    func testModifiedOrNonemptySeriesCannotBeBypassedByClearPage() throws {
        for change in [
            #"\def\MFL@doclearpage{\typeout{LOST}}"#,
            #"\def\MFL@joinnotes#1{\typeout{LOST}#1}"#,
            #"\def\MFL@list{\@elt{plain}\footinscredit\@elt{plain}\footinscredit}"#,
            #"\def\MFL@joinrule#1#2#3#4#5{\typeout{LOST}}"#,
            #"\def\MFL@joinedtrue{\typeout{LOST}}"#,
            #"\let\MFL@ifmcol\iftrue"#,
            // LaTeX stops with "Extra \or" in \@floatplacement at end of document.
            #"\let\MFL@ifmcol\or"#,
            #"\def\MFL@ifmcol#1#2{#1\typeout{LOST}}"#,
            #"\def\MFL@floathook{\typeout{LOST}}"#,
            #"\def\MFL@columnwidth{\typeout{LOST}\@tempdima}"#,
            #"\g@addto@macro\@floatplacement{\typeout{LOST}}"#,
            #"\let\stripefootnoterule\iftrue"#,
            #"\let\MFL@skip\fi"#,
            #"\expandafter\def\csname MFL@join\number\footinsnotice\endcsname{\typeout{LOST}}"#,
            #"\setbox\footinscredit=\vbox{\hbox{LOST}}"#
        ] {
            XCTAssertThrowsError(try compile(change + #"\clearpage\noindent A"#)) {
                XCTAssertTrue(String(describing: $0).contains("redefined @doclearpage"), "\(change) \($0)")
            }
        }
    }
}
