import XCTest
@testable import BarenCore

final class ECAndEulerFontsTests: XCTestCase {
    // The original t1cmr.fd uses these discrete designs and the genb size function.
    private let ecShapes = #"""
    \DeclareFontFamily{T1}{cmr}{}
    \def\ECfamily#1#2#3{\DeclareFontShape{T1}{cmr}{#1}{#2}{<5><6><7><8><9><10><10.95><12><14.4><17.28><20.74><24.88><29.86><35.83>genb*#3}{}}
    \ECfamily{m}{n}{ecrm}\ECfamily{m}{it}{ecti}\ECfamily{m}{sl}{ecsl}
    \ECfamily{m}{sc}{eccc}\ECfamily{bx}{n}{ecbx}
    """#

    private func compile(_ body: String, preamble: String = "", files: [String: String] = [:]) throws -> PageDocument {
        var files = files
        files["main.tex"] = #"\documentclass{baren}\pagestyle{empty}"# + preamble +
            #"\begin{document}"# + body + #"\end{document}"#
        return try Baren.compile(entry: "main.tex", files: files, fontProfile: .computerModern)
    }

    func testECReadsFamilyOnFirstSelectionAndKeepsOriginalBoxMetrics() throws {
        let doc = try compile(#"""
        \def\probe#1#2{\usefont{T1}{cmr}{#1}{#2}%
        \setbox0=\hbox{AV To fi fl ff ffi ffl ``EC text'' -- --- 012345}%
        \typeout{\fontname\font;\number\wd0/\number\ht0/\number\dp0}\box0\par}
        \probe{m}{n}\probe{m}{it}\probe{m}{sl}\probe{m}{sc}\probe{bx}{n}
        """#, files: ["t1cmr.fd": ecShapes + #"\endinput"#])
        // Recorded by pdfTeX from the unchanged shapes.tex fixture and stock TFM files.
        XCTAssertEqual(doc.messages, ["ecrm1000;11766300/451360/0", "ecti1000;12049481/451360/127400",
            "ecsl1000;11766300/451360/0", "eccc1000;14875042/451360/0", "ecbx1000;13549445/452270/0"])
    }

    func testECSelectsAllFourteenOriginalDesigns() throws {
        let doc = try compile(#"""
        \usefont{T1}{cmr}{m}{n}
        \def\probe#1{\begingroup\fontsize{#1}{42}\selectfont
        \setbox0=\hbox{AV fi ffi fj ``EC''}%
        \typeout{\fontname\font;\number\wd0/\number\ht0/\number\dp0}\box0\par\endgroup}
        \probe{5}\probe{6}\probe{7}\probe{8}\probe{9}\probe{10}\probe{10.95}
        \probe{12}\probe{14.4}\probe{17.28}\probe{20.74}\probe{24.88}\probe{29.86}\probe{35.83}
        """#, preamble: ecShapes)
        XCTAssertEqual(doc.messages, ["ecrm0500;3114475/225680/63700", "ecrm0600;3332417/273000/76440",
            "ecrm0700;3611335/315952/89180", "ecrm0800;3827460/361088/101920", "ecrm0900;4166431/406224/114660",
            "ecrm1000;4504500/451360/127400", "ecrm1095;4905952/494239/139502", "ecrm1200;5292105/541632/152880",
            "ecrm1440;6173917/649902/183506", "ecrm1728;7312480/779870/220219", "ecrm2074;8641720/935996/264343",
            "ecrm2488;10232237/1122805/317136", "ecrm2986;12145465/1347516/380640", "ecrm3583;14438929/1616902/456772"])
    }

    func testGenbTruncatesFractionalDigitsAndRestoresTheOuterFont() throws {
        let doc = try compile(#"""
        \usefont{T1}{cmr}{m}{n}A{\fontseries{b}\fontsize{10.959}{14}\selectfont AV fi
        \typeout{\fontname\font}}B
        """#, preamble: ecShapes + #"\DeclareFontShape{T1}{cmr}{b}{n}{<->genb*ecrm}{}"#)
        XCTAssertEqual(doc.messages, ["ecrm1095 at 10.959pt"])
        let runs = doc.pages.flatMap(\.runs)
        XCTAssertEqual(runs.map(\.texFont), ["ecrm1000", "ecrm1095", "ecrm1095", "ecrm1095", "ecrm1000"])
        XCTAssertEqual(runs.map(\.sizeSP), [655360, 718209, 718209, 718209, 655360])
    }

    func testECCorkSlotsKeepLigaturesAndPunctuationMeanings() throws {
        let doc = try compile(#"""
        \usefont{T1}{cmr}{m}{n}ff fi fl ffi ffl ``'' -- --- << >> ,, !` ?`
        \char32\char34\char60\char62\char92\char94\char95\char123\char124\char125\char126
        """#, preamble: ecShapes)
        let runs = doc.pages.flatMap(\.runs)
        XCTAssertEqual(runs.map(\.texSlot), [27,28,29,30,31,16,17,21,22,19,20,18,189,190,32,34,60,62,92,94,95,123,124,125,126])
        XCTAssertEqual(runs.map(\.text), ["ff","fi","fl","ffi","ffl","“","”","–","—","«","»","„","¡","¿","␣","\"","<",">","\\","^","_","{","|","}","~"])
        XCTAssertTrue(runs.allSatisfy { $0.texFont == "ecrm1000" })
    }

    func testECShapeRedeclarationPreservesLoadedInstancesAndChangesOnlyNewSizes() throws {
        let doc = try compile(#"""
        \usefont{T1}{cmr}{m}{n}AV\typeout{\fontname\font}\par
        \DeclareFontShape{T1}{cmr}{m}{n}{<->ecrm0900}{}
        \selectfont AV\typeout{\fontname\font}\par
        \fontsize{11}{14}\selectfont AV\typeout{\fontname\font}\par
        """#, preamble: ecShapes)
        XCTAssertEqual(doc.messages, ["ecrm1000", "ecrm1000", "ecrm0900 at 11.0pt"])
    }

    func testECRightBoundaryKernDistinguishesCharactersGroupsGlueAndBoxEnd() throws {
        let doc = try compile(#"""
        \usefont{T1}{cmr}{m}{n}
        \def\probe#1{\setbox0=\hbox{#1}%
        \typeout{\number\wd0/\number\ht0/\number\dp0}\box0\par}
        \probe{``''}\probe{'' x}\probe{''\char65}\probe{''{A}}\probe{{''}A}
        \probe{''\kern1pt A}\probe{''{\itshape A}B}\probe{\hbox{''}A}
        \probe{''\hskip1pt A}\probe{''\relax A}
        \setbox0=\hbox{''\edef\tail{\number\lastkern}\typeout{TAIL=\tail}}
        """#, preamble: ecShapes)
        XCTAssertEqual(doc.messages, ["491400/451360/0", "837200/451360/0", "709800/451360/0",
            "764400/451360/0", "764400/451360/0", "829936/451360/0", "1224131/451360/0",
            "764400/451360/0", "829936/451360/0", "764400/451360/0", "TAIL=54600"])
    }

    private let inlineShapes = #"""
    \DeclareFontFamily{T1}{cmss}{}
    \DeclareFontFamily{T1}{cmtt}{\hyphenchar\font-1}
    \def\newshape#1#2#3#4{\DeclareFontShape{T1}{#1}{#2}{#3}{<5><6><7><8>#40800<9><10><10.95><12><14.4><17.28><20.74><24.88><29.86><35.83>genb*#4}{}}
    \newshape{cmss}{m}{n}{ecss}\newshape{cmss}{m}{sl}{ecsi}
    \newshape{cmss}{bx}{n}{ecsx}\newshape{cmss}{bx}{it}{ecso}
    \newshape{cmtt}{m}{n}{ectt}\newshape{cmtt}{m}{it}{ecit}
    \newshape{cmtt}{m}{sl}{ecst}\newshape{cmtt}{m}{sc}{ectc}
    \ECfamily{bx}{it}{ecbi}
    """#

    func testT1FamilyWidthsAndShapeSelection() throws {
        let doc = try compile(#"""
        \usefont{T1}{cmr}{m}{n}
        \def\probe#1{\setbox0=\hbox{#1}\typeout{\number\wd0/\number\ht0/\number\dp0}\box0\par}
        \probe{\textsf{Big AV fi 012 -- iii}}
        \probe{\texttt{Big AV fi 012 -- iii}}
        \probe{\textbf{\textit{Big AV fi 012 -- iii}}}
        \probe{\textsf{\slshape Big AV fi 012 -- iii}}
        \probe{\texttt{\itshape Big AV fi 012 -- iii}}
        \probe{\texttt{\scshape Big AV fi 012 -- iii}}
        \probe{\texttt{\slshape Big AV fi 012 -- iii}}
        \probe{\textsf{\bfseries Big AV fi 012 -- iii}}
        \probe{\textsf{\bfseries\itshape Big AV fi 012 -- iii}}
        """#, preamble: ecShapes + inlineShapes)
        // latex, article with fontenc T1. The EC typewriter has no fi ligature.
        XCTAssertEqual(doc.messages, [
            "4944940/473200/127400", "6535620/400400/145600", "6296085/452270/127400",
            "5008613/473200/127400", "6649370/400400/145600", "6535620/400400/0",
            "6611456/400400/145600", "5418140/472485/127400", "5501431/472485/127400",
        ])
    }

    func testT1SansAndMonospacedSmallDesignsAreScaledFromEightPoints() throws {
        let doc = try compile(#"""
        \usefont{T1}{cmr}{m}{n}
        \def\probe#1#2{\setbox0=\hbox{\fontsize{#1}{12}\selectfont#2{AiB}}%
        \typeout{\number\wd0/\number\ht0/\number\dp0}\box0\par}
        \probe{5}{\texttt}\probe{7}{\textsf}\probe{8}{\texttt}
        \probe{9}{\textsf}\probe{14.4}{\texttt}\probe{20.74}{\textsf}
        """#, preamble: ecShapes + inlineShapes)
        XCTAssertEqual(doc.messages, [
            "522111/200200/0", "765992/318500/0", "835380/320320/0",
            "954133/409500/0", "1436883/576575/0", "1972005/923728/0",
        ])
        XCTAssertEqual(ECTextFonts.names.count, 172)
        XCTAssertNil(BarenFontFace(rawValue: "ectt0500"))
        XCTAssertNil(BarenFontFace(rawValue: "ecss0700"))
    }

    func testTypewriterCharactersRemainSeparateAndDisableHyphenation() throws {
        let doc = try compile(#"""
        \usefont{T1}{cmr}{m}{n}
        \noindent\texttt{\typeout{TT=\the\hyphenchar\font}fi}\textsf{fi}\textrm{f{}i}
        """#, preamble: ecShapes + inlineShapes)
        let runs = try XCTUnwrap(doc.pages.first).runs
        XCTAssertEqual(doc.messages, ["TT=-1"])
        XCTAssertEqual(runs.map(\.texFont), ["ectt1000", "ectt1000", "ecss1000", "ecrm1000", "ecrm1000"])
        XCTAssertEqual(runs.map(\.texSlot), [102, 105, 28, 102, 105])
        guard runs.count == 5 else { return }
        XCTAssertEqual(runs[0].advanceSP, 343980)
        XCTAssertEqual(runs[1].xSP - runs[0].xSP, 343980)
    }

    func testT1DaggerCommandsUseMatchingTextCompanionMetrics() throws {
        let doc = try compile(#"""
        \usefont{T1}{cmr}{m}{n}
        \def\probe#1{\setbox0=\hbox{#1}\typeout{\number\wd0/\number\ht0/\number\dp0}\box0\par}
        \probe{A\dag{}x\ddag{}Y}
        \probe{\textit{A\dag{}x\ddag{}Y}}
        \probe{\textsl{A\dag{}x\ddag{}Y}}
        \probe{\textbf{A\dag{}x\ddag{}Y}}
        """#, preamble: ecShapes)
        XCTAssertEqual(doc.messages, [
            "1911000/451360/127400", "2007782/455000/127400",
            "2002001/451360/127400", "2225586/452270/127400",
        ])
        let marks = try XCTUnwrap(doc.pages.first).runs.filter { $0.text == "†" || $0.text == "‡" }
        XCTAssertEqual(marks.map(\.texFont), ["tcrm1000", "tcrm1000", "tcti1000", "tcti1000",
                                             "tcsl1000", "tcsl1000", "tcbx1000", "tcbx1000"])
    }

    func testT1CompanionHonorsLogicalSizeOrRejectsDivergentFixedShapes() throws {
        let doc = try compile(#"""
        \usefont{T1}{cmr}{m}{n}
        \fontsize{10.95}{12}\selectfont\dag
        \fontsize{12}{14}\selectfont\dag
        """#, preamble: ecShapes)
        XCTAssertEqual(try XCTUnwrap(doc.pages.first).runs.map(\.texFont), ["tcrm1095", "tcrm1200"])
        let fixed = ecShapes + #"\DeclareFontShape{T1}{cmr}{m}{n}{<->fixed*ecrm1200}{}"#
        XCTAssertThrowsError(try compile(#"\usefont{T1}{cmr}{m}{n}\dag"#, preamble: fixed)) {
            XCTAssertTrue(String(describing: $0).contains("Unavailable TS1 companion for ecrm1200"))
        }
    }

    func testT1CompanionCannotBeInferredFromAnAliasedMetric() {
        for shape in [#"\DeclareFontShape{T1}{cmss}{m}{n}{<->ecrm1000}{}"#, ""] {
            XCTAssertThrowsError(try compile(#"\usefont{T1}{cmss}{m}{n}\textdagger"#,
                                             preamble: ecShapes + inlineShapes + shape)) {
                XCTAssertTrue(String(describing: $0).contains("Unavailable TS1 companion"))
            }
        }
    }

    func testECUnsupportedSlotsAndFacesStillFailExplicitly() throws {
        for body in [#"\char256"#, #"\char-1"#, #"\c{x}"#, #"\k{x}"#, #"\'{qx}"#] {
            XCTAssertThrowsError(try compile(#"\usefont{T1}{cmr}{m}{n}"# + body, preamble: ecShapes), body)
        }
        XCTAssertNil(BarenFontFace(rawValue: "ecrm1100"))
        XCTAssertThrowsError(try compile(#"\usefont{T1}{cmr}{bx}{it}X"#, preamble: ecShapes +
            #"\DeclareFontShape{T1}{cmr}{bx}{it}{<->ecbi1100}{}"#))
    }

    func testECExpansionObservesOnlyTheAlreadyFinishedLastKern() throws {
        let doc = try compile(#"""
        \usefont{T1}{cmr}{m}{n}
        \def\probe#1{\setbox0=\hbox{#1}%
        \typeout{\number\wd0/\number\ht0/\number\dp0}\box0\par}
        \probe{''\the\lastkern A}\probe{''\number\lastkern A}
        \probe{''\ifdim\lastkern=0pt A\else B\fi}
        \probe{''\kern\lastkern A}\probe{''\penalty0A}
        \probe{''{}A}\probe{''\unskip A}\probe{''\char39 A}
        \probe{''\selectfont A}\probe{''\def\x{A}\x}
        \probe{{''\aftergroup A}}\probe{''\discretionary{a}{b}{c}A}
        """#, preamble: ecShapes)
        // Independent original DVI and TeX observations are fixed in the
        // lastkern-expanded.tex and boundary-operations.tex fixtures.
        XCTAssertEqual(doc.messages, ["2165800/451360/127400", "1037400/451360/0",
            "709800/451360/0", "819000/451360/0", "764400/451360/0",
            "764400/451360/0", "764400/451360/0", "964600/451360/0",
            "764400/451360/0", "764400/451360/0", "764400/451360/0", "1055600/451360/0"])
    }

    func testECRejoiningUnusedHyphensRetainsTheClosingQuoteBoundaryKern() throws {
        let doc = try compile(#"""
        \pretolerance=-1\hyphenation{ef-fi-cient}
        \usefont{T1}{cmr}{m}{n}\noindent An efficient'' result.
        """#, preamble: ecShapes)
        let runs = doc.pages.flatMap(\.runs)
        let quote = try XCTUnwrap(runs.firstIndex(where: { $0.texSlot == 17 }))
        XCTAssertEqual(runs[quote+1].text, "r")
        // Original coalesced-boundaries.tex: quote width 218400 + right
        // boundary kern 54600 + the following interword space 218400 sp.
        XCTAssertEqual(runs[quote+1].xSP - runs[quote].xSP, 491400)
    }

    func testEulerPhysicalFontsRetainOriginalMetricsAtDesignAndScaledSizes() throws {
        let doc = try compile(#"""
        \def\probe#1{\begingroup#1\setbox0=\hbox{AV xyz 0129}%
        \typeout{\fontname\font;\number\wd0/\number\ht0/\number\dp0}\box0\par\endgroup}
        \probe\eufive\probe\euseven\probe\euten\probe\bfive\probe\bseven\probe\bten\probe\euscaled
        """#, preamble: #"""
        \font\eufive=eurm5\font\euseven=eurm7\font\euten=eurm10
        \font\bfive=eurb5\font\bseven=eurb7\font\bten=eurb10\font\euscaled=eurm10 at13.7pt
        """#)
        XCTAssertEqual(doc.messages, ["eurm5;2755634/227840/62300", "eurm7;3152827/317439/86800",
            "eurm10;3717718/453120/123900", "eurb5;2933438/231400/62300", "eurb7;3349368/322399/86800",
            "eurb10;4069062/460200/123900", "eurm10 at 13.7pt;5093269/620774/169742"])
    }

    func testEulerCharacterConstantsPreserveGreekAndControlNumberSlots() throws {
        let doc = try compile(#"""
        A{\eu\chardef\Psi=9\let\saved\Psi
        \char0\saved\char10\char13\char15\char22\char32\char33\char34\char35\char36\char39
        \char58\char59\char60\char61\char62\char64\char96\char123\char124\char125}Z
        """#, preamble: #"\font\eu=eurm10"#)
        let runs = doc.pages.flatMap(\.runs)
        XCTAssertEqual(runs.first?.texFont, "cmr10")
        XCTAssertEqual(runs.last?.texFont, "cmr10")
        XCTAssertEqual(runs.filter { $0.texFont == "eurm10" }.map(\.text),
            ["Γ", "Ψ", "Ω", "γ", "ϵ", "μ", "ψ", "ω", "ε", "ϑ", "ϖ", "ϕ", ".", ",", "<", "/", ">", "∂", "ℓ", "ı", "ȷ", "℘"])
        XCTAssertEqual(runs.filter { $0.texFont == "eurm10" }.map(\.texSlot),
            [0,9,10,13,15,22,32,33,34,35,36,39,58,59,60,61,62,64,96,123,124,125])
    }

    func testEulerMissingSlotsAndOT1AccentFallbackStayUnavailable() throws {
        for body in [#"\char37"#, #"\char127"#, "(", #"\ae"#, #"\'{e}"#] {
            XCTAssertThrowsError(try compile(#"{\eu"# + body + "}", preamble: #"\font\eu=eurm10"#))
        }
    }

    func testEulerNumericAndLiteralNeighborsRetainOriginalKerns() throws {
        let doc = try compile(#"""
        \def\probe#1{\setbox0=\hbox{\eu#1}%
        \typeout{\number\wd0/\number\ht0/\number\dp0}\box0\par}
        \probe{F\char58}\probe{\char70\char58}\probe{\char70:}
        \probe{\char0\char59}\probe{\char61 A}\probe{\char61\char65}
        \probe{\char61\char11}\probe{\char61{A}}\probe{\char61\kern1pt A}
        """#, preamble: #"\font\eu=eurm10"#)
        XCTAssertEqual(doc.messages, ["454652/453120/0", "454652/453120/0", "454652/453120/0",
            "408257/453120/0", "797463/491175/163725", "797463/491175/163725", "724008/491175/163725",
            "833847/491175/163725", "899383/491175/163725"])
    }
}
