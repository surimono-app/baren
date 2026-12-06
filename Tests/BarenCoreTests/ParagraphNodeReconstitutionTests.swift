import XCTest
@testable import BarenCore

final class ParagraphNodeReconstitutionTests: XCTestCase {
    private func compile(_ body: String, t1: Bool = false, hyphenation: String = #"\hyphenation{ef-fi-cient}"#) throws -> PageDocument {
        let font = t1 ? #"\DeclareFontFamily{T1}{cmr}{}\DeclareFontShape{T1}{cmr}{m}{n}{<->ecrm1000}{}\usefont{T1}{cmr}{m}{n}"# : ""
        let source = #"\documentclass{baren}\pagestyle{empty}"# + font + hyphenation
            + #"\begin{document}"# + body + #"\end{document}"#
        return try Baren.compile(entry: "main.tex", files: ["main.tex": source], fontProfile: .computerModern)
    }

    // The slots and relative positions are from original pdfTeX DVI, frozen
    // before the fix in paragraph-node-reconstitution/*-rejoin-minimal.tex.
    func testHyphenatingPassReconstructsCMLigatureAcrossGroups() throws {
        let runs = try compile(#"\pretolerance=-1\noindent An ef{fi}cient'' result.\par"#).pages.flatMap(\.runs)
        XCTAssertEqual(runs.map(\.texSlot), [65, 110, 101, 14, 99, 105, 101, 110, 116, 34, 114, 101, 115, 117, 108, 116, 46])
        let left = try XCTUnwrap(runs.first?.xSP)
        XCTAssertEqual(runs.map { $0.xSP - left }, [0, 491521, 1074064, 1365335, 1911470, 2202741, 2384786, 2676057, 3021942, 3276805, 3822939, 4079622, 4370893, 4629396, 4993486, 5175531, 5430394])
    }

    func testHyphenatingPassReconstructsECLigatureAndKeepsBoundaryKern() throws {
        let runs = try compile(#"\pretolerance=-1\noindent An ef{fi}cient'' result.\par"#, t1: true).pages.flatMap(\.runs)
        XCTAssertEqual(runs.map(\.texSlot), [65, 110, 101, 30, 99, 105, 101, 110, 116, 17, 114, 101, 115, 117, 108, 116, 46])
        let left = try XCTUnwrap(runs.first?.xSP)
        XCTAssertEqual(runs.map { $0.xSP - left }, [0, 491400, 1073800, 1365000, 1911000, 2202200, 2384200, 2675400, 3021200, 3276000, 3767400, 4024020, 4315220, 4573660, 4937660, 5119660, 5374460])
    }

    func testFirstPassAndExplicitNoHyphenationKeepOriginalGroupBoundary() throws {
        for doc in [try compile(#"\pretolerance=10000\noindent An ef{fi}cient result.\par"#),
                    try compile(#"\pretolerance=-1\noindent An ef{fi}cient result.\par"#, hyphenation: #"\hyphenation{efficient}"#)] {
            let slots = doc.pages.flatMap(\.runs).compactMap(\.texSlot)
            XCTAssertTrue(slots.contains(102))
            XCTAssertTrue(slots.contains(12))
            XCTAssertFalse(slots.contains(14))
        }
    }

    func testPunctuationBoundariesAfterReconstitutedWordAreRetained() throws {
        let runs = try compile(#"\pretolerance=-1\noindent An ef{fi}cient'{}' result.\par"#, t1: true).pages.flatMap(\.runs)
        XCTAssertEqual(runs.map(\.texSlot), [65, 110, 101, 30, 99, 105, 101, 110, 116, 39, 39, 114, 101, 115, 117, 108, 116, 46])
        let left = try XCTUnwrap(runs.first?.xSP)
        XCTAssertEqual(runs[11].xSP - left, 3858400)
    }

    func testReconstitutedWordUsesFollowingQuoteForItsRightKern() throws {
        let runs = try compile(#"\pretolerance=-1\noindent An sta{ff}{'} result.\par"#,
                               t1: true, hyphenation: #"\hyphenation{st-aff}"#).pages.flatMap(\.runs)
        XCTAssertEqual(runs.map(\.texSlot), [65, 110, 115, 116, 97, 27, 39, 114, 101, 115, 117, 108, 116, 46])
        let left = try XCTUnwrap(runs.first?.xSP)
        // The original word-tail-kerning.tex retains the 50,960 sp kern
        // between the reconstructed ff ligature and the following quote.
        XCTAssertEqual(runs[6].xSP - left, 2347800)
        XCTAssertEqual(runs[7].xSP - left, 2748200)
    }

    func testPackedBoxIsNotReconstitutedAsCharacters() throws {
        let runs = try compile(#"\pretolerance=-1\noindent An ef\hbox{fi}cient result.\par"#).pages.flatMap(\.runs)
        let slots = runs.compactMap(\.texSlot)
        XCTAssertTrue(slots.contains(102))
        XCTAssertTrue(slots.contains(12))
        XCTAssertFalse(slots.contains(14))
    }

    func testEmptyDiscretionaryBlocksLastKernAndPrecedingNodeRemoval() throws {
        let doc = try compile(#"""
        \def\probe#1{\setbox0=\hbox{#1\edef\tail{\number\lastkern/\number\lastpenalty/\the\lastskip}%
        \typeout{\tail}B}\typeout{\number\wd0}}
        \probe{A\kern1pt\discretionary{}{}{}}
        \probe{A\kern1pt\-}
        \probe{A\penalty37\discretionary{}{}{}\unpenalty}
        \probe{A\hskip2pt\discretionary{}{}{}\unskip}
        \probe{A\kern1pt\discretionary{}{}{}\penalty37\unpenalty}
        \probe{A\kern1pt\discretionary{}{}{}\hskip2pt\unskip}
        """#)
        XCTAssertEqual(doc.messages, ["0/0/0.0pt", "1021272", "0/0/0.0pt", "1021272",
                                     "0/0/0.0pt", "955736", "0/0/0.0pt", "1086808",
                                     "0/0/0.0pt", "1021272", "0/0/0.0pt", "1021272"])
    }

    func testDiscretionaryReplacementStillExposesItsOwnTail() throws {
        let doc = try compile(#"""
        \setbox0=\hbox{A\kern1pt\discretionary{}{}{\kern2pt}\edef\tail{\number\lastkern}\typeout{\tail}}
        \setbox0=\hbox{A\kern1pt\discretionary{}{}{X}\edef\tail{\number\lastkern}\typeout{\tail}}
        \setbox0=\hbox{A\kern1pt\discretionary{}{}{}}
        \setbox1=\hbox{\unhcopy0\edef\tail{\number\lastkern}\typeout{\tail}}
        \setbox1=\hbox{\unhbox0\edef\tail{\number\lastkern}\typeout{\tail}}
        """#)
        XCTAssertEqual(doc.messages, ["131072", "0", "0", "0"])
    }

    func testReplacementBoxKeepsItsBoundaryButCannotBeDetachedByLastbox() throws {
        let doc = try compile(#"""
        \setbox0=\hbox{A\discretionary{}{}{\hbox{B\kern2pt}}%
        \edef\tail{\number\lastkern}\typeout{\tail}%
        \setbox1=\lastbox\typeout{\number\wd1}C}
        \setbox0=\hbox{A\discretionary{}{}{\hbox{B\kern2pt}}}
        \setbox2=\hbox{\unhcopy0\edef\tail{\number\lastkern}\typeout{\tail}%
        \setbox1=\lastbox\typeout{\number\wd1}C}
        \setbox0=\hbox{A\hbox{B}\discretionary{}{}{}\setbox1=\lastbox%
        \ifvoid1\typeout{VOID}\else\typeout{NONVOID}\fi}
        """#)
        XCTAssertEqual(doc.messages, ["0", "0", "0", "0", "VOID"])
    }
}
