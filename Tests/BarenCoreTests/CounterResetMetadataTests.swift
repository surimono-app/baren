import XCTest
@testable import BarenCore

final class CounterResetMetadataTests: XCTestCase {
    private func compile(_ body: String, preamble: String = "") throws -> PageDocument {
        let source = #"\documentclass{baren}\makeatletter"# + preamble
            + #"\begin{document}"# + body + #"\end{document}"#
        return try Baren.compile(entry: "main.tex", files: ["main.tex":source])
    }

    func testResetAndAnchorPreserveExpandedCounterNameCategories() throws {
        // With article (no hyperref), latex and pdflatex both report four
        // yeses on the 2024-11-01 kernel. A consumer such as
        // cleveref compares the names in the reset list by TeX meaning.
        let doc = try compile("X", preamble: #"""
        \newcounter{rootz}
        \def\childname{leaf}\newcounter{\childname}[rootz]
        \def\expected{\@elt{leaf}}
        \ifx\cl@rootz\expected\typeout{RESET=yes}\else\typeout{RESET=no}\fi
        \def\expected{\theHrootz.\the\value{leaf}}
        \ifx\theHleaf\expected\typeout{ANCHOR=yes}\else\typeout{ANCHOR=no}\fi
        \newcounter{twig}
        \@addtoreset{twig}{rootz}
        \edef\other{\detokenize{bud}}\@addtoreset{\other}{rootz}
        \def\expected{\@elt{leaf}\@elt{twig}\@elt{bud}}
        \ifx\cl@rootz\expected\typeout{OTHER=no}\else\typeout{OTHER=yes}\fi
        \def\@elt#1{#1,}
        \edef\listnames{\cl@rootz}\edef\expected{leaf,twig,\other,}
        \ifx\listnames\expected\typeout{NAMES=yes}\else\typeout{NAMES=no}\fi
        """#)
        XCTAssertEqual(doc.messages, ["RESET=yes", "ANCHOR=yes", "OTHER=yes", "NAMES=yes"])
    }

    func testExpandedResetAndCheckpointListsKeepLetterTokens() throws {
        // A control sequence in either list forces the full @cons path.
        let doc = try compile("X", preamble: #"""
        \newcounter{rootz}\def\emptylist{}\def\cl@rootz{\emptylist}
        \def\cl@@ckpt{\emptylist}
        \def\childname{leaf}\newcounter{\childname}[rootz]
        \def\expected{\@elt{leaf}}
        \ifx\cl@rootz\expected\typeout{PARENT=yes}\else\typeout{PARENT=no}\fi
        \ifx\cl@@ckpt\expected\typeout{CHECKPOINT=yes}\else\typeout{CHECKPOINT=no}\fi
        """#)
        XCTAssertEqual(doc.messages, ["PARENT=yes", "CHECKPOINT=yes"])
    }

    func testInternalResetMayNameAnUnallocatedParentAndIsGlobal() throws {
        let doc = try compile(#"\setcounter{x}{3}\stepcounter{x}X"#, preamble: #"""
        \newcounter{x}{\@addtoreset{x}{z}}
        \typeout{LIST=\meaning\cl@z}
        \ifcsname c@z\endcsname\typeout{PARENT=yes}\else\typeout{PARENT=no}\fi
        """#)
        XCTAssertEqual(doc.messages,[#"LIST=macro:->\cl@z \@elt {x}"#, "PARENT=no"])
    }

    func testLateParentAllocationClearsItsPendingResetList() throws {
        let doc = try compile("X", preamble: #"""
        \newcounter{x}\@addtoreset{x}{z}\newcounter{z}
        \setcounter{x}{4}\stepcounter{z}
        \typeout{CLEARED=\arabic{z}/\arabic{x}/\theHx}
        \@addtoreset{x}{z}\@addtoreset{x}{z}\stepcounter{z}
        \typeout{RESET=\arabic{z}/\arabic{x}/\theHx}
        """#)
        XCTAssertEqual(doc.messages,["CLEARED=1/4/1.4","RESET=2/0/2.0"])
    }

    func testMissingParentAnchorGetsItsOriginalLocalRelaxMeaning() throws {
        let doc = try compile("X", preamble: #"""
        \newcounter{x}{\@addtoreset{x}{z}
          \ifcsname theHz\endcsname\typeout{LOCAL=yes}\fi
          \typeout{MEANING=\meaning\theHz}}
        \ifcsname theHz\endcsname\typeout{OUTER=yes}\else\typeout{OUTER=no}\fi
        \@addtoreset{x}{q}\ifcsname theHq\endcsname\typeout{GLOBAL=yes}\fi
        """#)
        XCTAssertEqual(doc.messages,["LOCAL=yes",#"MEANING=\relax"#,"OUTER=no","GLOBAL=yes"])
    }

    func testLateChildAllocationRetainsParentListAndResetsItsRepresentation() throws {
        let doc = try compile("X", preamble: #"""
        \newcounter{p}\@addtoreset{x}{p}\newcounter{x}
        \setcounter{x}{7}\stepcounter{p}\typeout{LATE=\arabic{x}/\theHx}
        """#)
        XCTAssertEqual(doc.messages,["LATE=0/0"])
    }

    func testLatePageDescendantsResetAcrossShipout() throws {
        let doc = try compile(#"""
        \setcounter{s}{5}\setcounter{t}{6}A\newpage
        \typeout{PAGE=\thepage/\arabic{s}/\arabic{t}}B
        """#, preamble: #"\@addtoreset{s}{page}\newcounter{s}\newcounter{t}[s]"#)
        XCTAssertEqual(doc.messages,["PAGE=2/0/0"])
        XCTAssertEqual(doc.pages.count,2)
    }

    func testAllocatingLatePageChildClearsItsFormerDescendants() throws {
        let doc = try compile(#"""
        \setcounter{s}{5}\setcounter{t}{7}A\newpage
        \typeout{PAGE=\thepage/\arabic{s}/\arabic{t}}B
        """#, preamble: #"\newcounter{t}\@addtoreset{t}{s}\@addtoreset{s}{page}\newcounter{s}"#)
        XCTAssertEqual(doc.messages,["PAGE=2/0/7"])
    }

    func testResetAppendExpandsExistingListAndRestoresElementMeaning() throws {
        let doc = try compile("X", preamble: #"""
        \newcounter{p}\newcounter{x}\newcounter{y}
        \def\piece{\@elt{x}}\def\cl@p{\piece}\def\@elt#1{saved-#1}
        {\@addtoreset{y}{p}}\def\piece{invalid}
        \typeout{LIST=\meaning\cl@p}\typeout{ELT=\@elt{ok}}
        \setcounter{x}{3}\setcounter{y}{4}\stepcounter{p}
        \typeout{RESET=\arabic{p}/\arabic{x}/\arabic{y}}
        """#)
        XCTAssertEqual(doc.messages,[#"LIST=macro:->\@elt {x}\@elt {y}"#,"ELT=saved-ok","RESET=1/0/0"])
    }

    func testResetExpansionScopeAndAssignmentCallbacksMatchTheOriginalKernel() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/counter-reset")
        let source = try ArticleFixture.compactSource(at: folder.appendingPathComponent("list-expansion-scope.tex"))
        let document = try Baren.compile(entry: "main.tex", files: ["main.tex": source])
        let frozen = try JSONSerialization.jsonObject(with: Data(contentsOf: folder.appendingPathComponent("expected.json")))
            as! [String: [String: Any]]
        XCTAssertEqual(document.messages.filter { $0.hasPrefix("BAREN-") },
                       frozen["list-expansion-scope"]!["trace"] as! [String])
    }

    func testOneThousandCounterDeclarationsStayWithinTheNormalExecutionBudget() throws {
        let declarations = (0..<1000).map { "\\newcounter{item\($0)}" }.joined(separator: "\n")
        let document = try compile(#"\typeout{LAST=\arabic{item999}}Done"#, preamble: declarations)
        XCTAssertEqual(document.messages, ["LAST=0"])
        XCTAssertEqual(document.pages.count, 1)
    }

    func testLiteralResetListStillUsesARedefinedLet() throws {
        let document = try compile("Done", preamble: #"""
        \newcounter{p}\newcounter{x}\newcount\letcalls
        \let\originallet\let
        {\def\let{\global\advance\letcalls by1\originallet}\@addtoreset{x}{p}}
        \typeout{LETCALLS=\the\letcalls}
        """#)
        XCTAssertEqual(document.messages, ["LETCALLS=1"])
    }

    func testMetadataInactiveConditionalIsALongExpandableSnapshot() throws {
        let doc = try compile(#"\savedMetadata{\UndefinedMetadata}{First\par Second}"#, preamble: #"""
        \ifx\IfDocumentMetadataTF\@secondoftwo\typeout{ALIAS=yes}\fi
        \let\savedMetadata\IfDocumentMetadataTF
        \edef\initial{\IfDocumentMetadataTF{\UndefinedMetadata}{off}}
        {\long\def\@secondoftwo#1#2{changed}
         \typeout{SNAPSHOT=\IfDocumentMetadataTF{on}{off}}
         \let\IfDocumentMetadataTF\@firstoftwo
         \typeout{LOCAL=\IfDocumentMetadataTF{on}{off}}}
        \typeout{RESTORED=\IfDocumentMetadataTF{on}{off}/\initial}
        """#)
        XCTAssertEqual(doc.messages,["ALIAS=yes","SNAPSHOT=off","LOCAL=on","RESTORED=off/off"])
    }

    func testDocumentMetadataActivationRemainsExplicitlyUnsupported() {
        XCTAssertThrowsError(try compile("X", preamble: #"\DocumentMetadata{lang=en}"#)) { error in
            XCTAssertTrue(String(describing:error).contains("DocumentMetadata"))
        }
    }

    func testSlashRetainsItsRobustAliasAndReadsTheCurrentBreakPenalty() throws {
        let doc = try compile(#"""
        \noindent A\exhyphenpenalty=137\originalSlash
        \edef\savedPenalty{\the\lastpenalty}\typeout{FIRST=\savedPenalty}B%
        \exhyphenpenalty=23\originalSlash
        \edef\savedPenalty{\the\lastpenalty}\typeout{SECOND=\savedPenalty}C
        """#, preamble: #"\let\originalSlash\slash\renewcommand\slash[1]{[#1]}"#)
        XCTAssertEqual(doc.messages,["FIRST=137","SECOND=23"])
        XCTAssertEqual(doc.pages[0].runs.filter { $0.role == "body" }.map(\.text).joined(), "A/B/C")
    }

    func testSlashMayBeRedefinedLikeAnOriginalClassCommand() throws {
        let doc = try compile(#"\slash{P}{\renewcommand\slash[1]{(#1)}\slash{Q}}\slash{R}"#,
                              preamble:#"\renewcommand\slash[1]{[#1]}"#)
        XCTAssertEqual(doc.pages[0].runs.filter { $0.role == "body" }.map(\.text).joined(), "[P](Q)[R]")
    }
}
