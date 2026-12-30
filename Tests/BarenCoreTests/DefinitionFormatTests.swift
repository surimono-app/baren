import Foundation
import XCTest
@testable import BarenCore

final class DefinitionFormatTests: XCTestCase {
    private func project(_ source: String, main: String = "", extra: [String: Data] = [:]) throws -> FormatProject {
        try FormatProject(sources: ["defs.tex"], files: ["defs.tex": source, "main.tex": main],
                          byteFiles: extra, fontProfile: .computerModern, engineProfile: .dvi)
    }

    func testDelimitersControlWordsAndFontIdentifiers() throws {
        let declarations = #"""
        \long\def\fmtPair#1/#2;{#2:#1}
        \protected\gdef\fmtWord{Word}
        \font\fmtFace=cmr10\relax
        """#
        let main = #"""
        \documentclass{baren}
        \edef\viaEdef{\fmtWord}\def\expected{\fmtWord}
        \ifx\viaEdef\expected\typeout{protected}\fi
        \typeout{font-\fontname\fmtFace-\number\fontcharwd\fmtFace65}
        \begin{document}\fmtFace\fmtPair first/last;\end{document}
        """#
        let saved = try project(declarations + #"\dump"#, main: main).compile(entry: "main.tex")
        XCTAssertEqual(saved.document.messages, ["protected", "font-cmr10-491521"])
        XCTAssertEqual(saved.document.pages.flatMap(\.runs).map(\.text).joined(), "last:first")
    }

    func testDeclaringSourcesAreOrderedAndDocumentsAreIsolated() throws {
        let prefix = #"\documentclass{baren}\begin{document}"#
        let suffix = #"\end{document}"#
        let p = try FormatProject(sources: ["base.tex", "overlay.tex"], files: [
            "base.tex": #"\def\fmtFirst{X}"#,
            "overlay.tex": #"\def\fmtSecond{\fmtFirst Y}\dump"#,
            "a.tex": prefix + #"\gdef\fmtFirst{A}\fmtSecond"# + suffix,
            "b.tex": prefix + #"\fmtSecond"# + suffix
        ], fontProfile: .bundled, engineProfile: .standard)
        for (path, expected) in [("a.tex", "AY"), ("b.tex", "XY"), ("a.tex", "AY")] {
            let page = try p.compile(entry: path).document
            XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), expected)
        }
    }

    func testReferencesConvergeAsWithDeclarationsInTheDocument() throws {
        let declaration = #"\def\fmtRef#1{\ref{#1}}"#
        let main = #"""
        \documentclass{baren}\newcounter{probe}
        \begin{document}\fmtRef{target}\newpage
        \refstepcounter{probe}\label{target}End.\end{document}
        """#
        let p = try project(declaration + #"\dump"#, main: main)
        let result = try p.compile(entry: "main.tex")
        let ordinary = try Baren.compileProject(entry: "main.tex", files: ["main.tex": declaration + "\n" + main],
                                                fontProfile: .computerModern, engineProfile: .dvi)
        XCTAssertEqual(result.auxiliary.status, .stable)
        XCTAssertGreaterThan(result.auxiliary.passes, 1)
        XCTAssertEqual(result.auxiliary.files, ordinary.auxiliary.files)
        XCTAssertEqual(result.auxiliary.passes, ordinary.auxiliary.passes)
        XCTAssertEqual(result.document.pages.flatMap(\.runs).map(\.text), ordinary.document.pages.flatMap(\.runs).map(\.text))
        XCTAssertEqual(try Baren.json(p.compile(entry: "main.tex").document), try Baren.json(result.document))
    }

    func testPhysicalMetricsAreResolvedWithinTheProject() throws {
        let format = #"\font\fmtExt=ptmb\relax\dump"#
        let main = #"\documentclass{baren}\typeout{w=\number\fontcharwd\fmtExt65}\begin{document}X\end{document}"#
        let p = try project(format, main: main, extra: ["ptmb.tfm": Data(PackageResources.cmr10_tfm)])
        XCTAssertEqual(try p.compile(entry: "main.tex").document.messages, ["w=491521"])
        XCTAssertThrowsError(try project(format))
        XCTAssertThrowsError(try project(format, extra: ["ptmb.tfm": Data([0])]))
    }

    func testNoImplicitExecutionOrPartialDump() {
        for source in [#"\def\fmtOne{A}"#, #"\def\fmtOne{A}\dump B"#, #"\def\fmtOne{A}\def\fmtOne{B}\dump"#,
                       #"\def\relax{B}\dump"#, #"\def\fmtOne#2{B}\dump"#, #"\fmtOne\dump"#, #"\input main\dump"#,
                       #"\message{ignored}\dump"#, #"\edef\fmtOne{X}\dump"#, #"\def\fmtOne{A\dump"#,
                       #"\font\fmtFace=cmr10 at 9pt\relax\dump"#, #"\font\fmtFace=cmr10\dump"#,
                       #"\long\font\fmtFace=cmr10\relax\dump"#, #"\outer\def\fmtOuter{A}\fmtOuter\dump"#] {
            XCTAssertThrowsError(try project(source), source)
        }
    }

    func testDumpIsReservedAndAllowsTrailingBlankLines() throws {
        XCTAssertThrowsError(try project(#"\def\dump{X}\dump"#))
        _ = try project("\\def\\fmtOne{A}\n\\dump\n\n")
    }

    func testCancelledPreparationStopsBeforeProjectValidation() async throws {
        let task = Task.detached {
            withUnsafeCurrentTask { $0?.cancel() }
            do {
                // The invalid path must never reach project validation.
                _ = try FormatProject(sources: ["init.tex"], files: ["../init.tex": #"\dump"#],
                                      fontProfile: .bundled, engineProfile: .standard)
                return false
            } catch is CancellationError { return true }
        }
        let cancelled = try await task.value
        XCTAssertTrue(cancelled)
    }

    func testExternalFontSurvivesReferencePasses() throws {
        let main = #"""
        \documentclass{baren}\newcounter{probe}
        \begin{document}\ref{target}\newpage
        \refstepcounter{probe}\label{target}End.
        \typeout{metric-\number\fontcharwd\fmtExt65}\end{document}
        """#
        let p = try project(#"\font\fmtExt=ptmb\relax\dump"#, main: main,
                            extra: ["ptmb.tfm": Data(PackageResources.cmr10_tfm)])
        let output = try p.compile(entry: "main.tex")
        XCTAssertEqual(output.auxiliary.status, .stable)
        XCTAssertGreaterThan(output.auxiliary.passes, 1)
        XCTAssertTrue(output.document.messages.contains("metric-491521"))
    }

    func testSourceNamesLimitsAndEngineBoundary() throws {
        for paths in [[], ["missing.tex"], ["./empty.tex"], ["../empty.tex"], ["empty.tex", "empty.tex"],
                      ["dump.tex", "empty.tex"]] {
            XCTAssertThrowsError(try FormatProject(sources: paths, files: ["empty.tex": "", "dump.tex": #"\dump"#],
                                                   fontProfile: .bundled, engineProfile: .standard))
        }
        XCTAssertThrowsError(try FormatProject(sources: ["base.tex"], files: ["base.tex": #"\dump"#],
                                               fontProfile: .bundled, engineProfile: .pTeX))
        let full = String(repeating: " ", count: DefinitionFormat.maxBytes - 5) + #"\dump"#
        _ = try project(full)
        XCTAssertThrowsError(try project(" " + full))
    }

    func testBindingLimitAndIndependentReaderPasses() throws {
        let names = (0..<DefinitionFormat.maxBindings).map { n in
            String(UnicodeScalar(65 + n / 26)!) + String(UnicodeScalar(65 + n % 26)!)
        }
        let definitions = names.map { "\\def\\fmtRow" + $0 + "{Hello}" }.joined()
        XCTAssertThrowsError(try project(definitions + #"\def\fmtOver{X}\dump"#))
        let main = #"\documentclass{baren}\begin{document}\fmtRowAA\end{document}"#
        let p = try project(definitions + #"\dump"#, main: main)
        let baseline = try p.compile(entry: "main.tex")
        let reader = ReaderPageLayout(paperWidthMM: 148, paperHeightMM: 210,
                                      marginsMM: .init(top: 13.2, right: 14.4, bottom: 15.1, left: 11.6),
                                      textScalePercent: 120)
        let reflowed = try p.compile(entry: "main.tex", readerLayout: reader)
        XCTAssertEqual(reflowed.document.pages.flatMap(\.runs).map(\.text).joined(), "Hello")
        XCTAssertNotEqual(try Baren.json(baseline.document), try Baren.json(reflowed.document))
        XCTAssertEqual(try Baren.json(baseline.document), try Baren.json(p.compile(entry: "main.tex").document))
    }
}
