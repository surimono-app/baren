import Foundation
import XCTest
@testable import BarenCore

final class NFSSPickupTests: XCTestCase {
    private func projectFiles(_ source: String, adding files: [String: String] = [:]) -> [String: String] {
        let initial = #"""
        \def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize\MakeRobust\normalsize
        \paperwidth=8.5in\paperheight=11in
        \textwidth=345pt\textheight=550pt\oddsidemargin=62pt\evensidemargin=62pt
        \topmargin=16pt\headheight=12pt\headsep=25pt\footskip=30pt\columnsep=10pt
        \parskip=0pt plus1pt\parindent=15pt\maxdepth=5pt
        \onecolumn\pagestyle{plain}
        """#
        var project = files
        project["main.tex"] = source.replacingOccurrences(of: #"\documentclass{article}"#,
                                                         with: #"\documentclass{probe}"#)
        project["probe.cls"] = initial
        return project
    }

    private func compile(_ source: String, files: [String: String] = [:],
                         fontProfile: BarenFontProfile = .computerModern,
                         engineProfile: BarenEngineProfile = .standard, readerLayout: ReaderPageLayout? = nil) throws -> PageDocument {
        try Baren.compile(entry: "main.tex", files: projectFiles(source, adding: files), fontProfile: fontProfile,
                          engineProfile: engineProfile, readerLayout: readerLayout)
    }

    private func compare(_ filename: String, in directory: String = "nfss-pickup",
                         expected: [String], font: String) throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/" + directory + "/" + filename + ".tex")
        let document = try compile(String(contentsOf: file, encoding: .utf8))
        XCTAssertEqual(document.messages.filter { $0.hasPrefix("PU:") }, expected)
        XCTAssertEqual(document.pages.count, 1)
        let body = document.pages.flatMap(\.runs).filter { $0.role == "body" }
        XCTAssertEqual(body.map(\.text).joined(), "X")
        XCTAssertEqual(body.first?.texFont, font)
    }

    private let declaredTimes = #"""
    \DeclareFontFamily{T1}{ptm}{}
    \DeclareFontShape{T1}{ptm}{m}{n}{<->ptmr8t}{}
    \DeclareFontShape{T1}{ptm}{m}{it}{<->ptmri8t}{}
    \renewcommand{\encodingdefault}{T1}
    \renewcommand{\rmdefault}{ptm}
    """#

    private let timesPickupObserver = #"""
    \newcount\loads
    \let\oldpick\pickup@font \let\olddefine\define@newfont
    \def\define@newfont{\global\advance\loads by1\relax\olddefine}
    \def\pickup@font{\oldpick
      \typeout{TP:pickup=\the\loads/\fontname\font/\expandafter\fontname\font@name}}
    """#

    private let courierFile = #"""
    \DeclareFontFamily{T1}{pcr}{\hyphenchar\font\m@ne}
    \DeclareFontShape{T1}{pcr}{m}{n}{<->pcrr8t}{}
    """#

    func testDeclaredTypewriterRunsFamilyHookBeforePickupAndKeepsPhysicalPolicy() throws {
        for (base, roman, family, name, width, first) in [
            (declaredTimes, "ptmr8t", "cmtt", "ectt1000", "1719900", "yes"),
            (declaredPalatino, "pplr8t", "pcr", "pcrr8t", "1966080", "no")
        ] {
            let source = #"""
            \documentclass{article}\pagestyle{empty}\makeatletter
            \#(base)
            \renewcommand\ttdefault{\#(family)}
            \typeout{TP:helper=\meaning\EC@ttfamily}
            \def\trace#1{\typeout{TP:#1=\f@family/\f@series/\fontname\font/\ifcsname T1+\#(family)\endcsname yes\else no\fi}}
            \AddToHook{ttfamily}{\trace{hook}}
            \begin{document}
            \#(timesPickupObserver)
            \def\pickup@font{\trace{enter}\oldpick}
            \def\once{\setbox8=\vbox{\hbox{\ttfamily
              \typeout{TP:font=\fontname\font/\the\hyphenchar\font}Aa B.}}
              \typeout{TP:w=\number\wd8}\box8}
            \once\once\let\pickup@font\oldpick\let\define@newfont\olddefine
            \typeout{TP:end=\the\loads/\fontname\font}
            \end{document}
            """#
            for engine in [BarenEngineProfile.dvi, .pdfTeX] {
                let doc = try compile(source, files: ["t1pcr.fd": courierFile, "t1cmtt.fd": #"\MustNotReopen"#],
                                      engineProfile: engine)
                let hook = "\(family)/m/\(roman)/"
                XCTAssertEqual(doc.messages.filter { $0.hasPrefix("TP:") }, [
                    "TP:helper=undefined", "TP:hook=" + hook + first, "TP:enter=" + hook + first, "TP:font=\(name)/-1", "TP:w=" + width,
                    "TP:hook=" + hook + "yes", "TP:enter=" + hook + "yes", "TP:font=\(name)/-1", "TP:w=" + width,
                    "TP:end=1/" + roman
                ])
                XCTAssertEqual(Set(doc.pages.flatMap(\.runs).compactMap(\.texFont)), [name])
            }
        }
    }

    func testBoldCourierPickupFromPalatinoVerifiesSelectorAndFamilySetup() throws {
        let file = courierFile + "\n" + #"\DeclareFontShape{T1}{pcr}{b}{n}{<->pcrb8t}{}"#
        let source = #"""
        \documentclass{article}\pagestyle{empty}\makeatletter
        \#(declaredPalatino)
        \DeclareFontShape{T1}{ppl}{b}{n}{<->pplb8t}{}
        \renewcommand\ttdefault{pcr}
        \renewcommand\bfdefault{b}
        \begin{document}
        \#(timesPickupObserver)
        \def\trace{\typeout{TP:selected=\f@family/\f@series/\fontname\font/\the\hyphenchar\font}}
        {\bfseries\texttt{\trace A}\trace\texttt{\trace B}}
        \trace
        \let\pickup@font\oldpick\let\define@newfont\olddefine
        \end{document}
        """#
        for engine in [BarenEngineProfile.dvi, .pdfTeX] {
            let doc = try compile(source, files: ["t1pcr.fd": file], engineProfile: engine)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("TP:selected") }, [
                "TP:selected=pcr/b/pcrb8t/-1", "TP:selected=ppl/b/pplb8t/45",
                "TP:selected=pcr/b/pcrb8t/-1", "TP:selected=ppl/m/pplr8t/45"
            ])
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("TP:pickup") }.last, "TP:pickup=2/pplb8t/pcrb8t")
            XCTAssertEqual(Set(doc.pages.flatMap(\.runs).compactMap(\.texFont)), ["pcrb8t"])
            for changed in [courierFile, file.replacingOccurrences(of: "pcrb8t", with: "pcrr8t"),
                            file.replacingOccurrences(of: #"\hyphenchar\font\m@ne"#, with: "")] {
                XCTAssertThrowsError(try compile(source, files: ["t1pcr.fd": changed], engineProfile: engine))
            }
        }
    }

    func testLoadedCourierResolvesNamedAndLiteralSeriesAtEachSize() throws {
        let file = courierFile + "\n" + #"\DeclareFontShape{T1}{pcr}{b}{n}{<->pcrb8t}{}"#
        let source = #"""
        \documentclass{article}\pagestyle{empty}\makeatletter
        \#(declaredPalatino)
        \renewcommand\ttdefault{pcr}
        \renewcommand\bfdefault{b}
        \begin{document}
        \#(timesPickupObserver)
        {\ttfamily M\bfseries B\mdseries N\fontseries{b}\selectfont D}
        {\fontsize{14.4}{18}\selectfont\ttfamily T\bfseries H}
        {\ttfamily R}
        \let\pickup@font\oldpick\let\define@newfont\olddefine
        \end{document}
        """#
        for engine in [BarenEngineProfile.dvi, .pdfTeX] {
            let doc = try compile(source, files: ["t1pcr.fd": file], engineProfile: engine)
            let runs = doc.pages.flatMap(\.runs)
            XCTAssertEqual(runs.map(\.text).joined(), "MBNDTHR")
            XCTAssertEqual(runs.map(\.texFont), ["pcrr8t", "pcrb8t", "pcrr8t", "pcrb8t",
                                                 "pcrr8t", "pcrb8t", "pcrr8t"])
            XCTAssertEqual(runs.map(\.sizeSP), [655360, 655360, 655360, 655360, 943718, 943718, 655360])

            let familyFile = file + "\n" + #"\DeclareFontShape{T1}{pcr}{bx}{n}{<->ssub*pcr/b/n}{}"#
            let stock = source.replacingOccurrences(of: #"\renewcommand\bfdefault{b}"#, with: "")
            let normal = try compile(stock, files: ["t1pcr.fd": familyFile], engineProfile: engine)
            XCTAssertEqual(normal.pages.flatMap(\.runs).map(\.texFont), runs.map(\.texFont))
            let extended = source.replacingOccurrences(of: #"\bfdefault{b}"#, with: #"\bfdefault{bx}"#)
            XCTAssertThrowsError(try compile(extended, files: ["t1pcr.fd": familyFile], engineProfile: engine)) {
                XCTAssertTrue(String(describing: $0).contains("deferred series merge"), "\($0)")
            }
        }
    }

    func testCourierPickupChecksLoadedFileAndExistingPhysicalInstance() throws {
        let source = #"""
        \documentclass{article}\pagestyle{empty}\makeatletter
        \#(declaredTimes)
        \renewcommand\ttdefault{pcr}
        \begin{document}
        \#(timesPickupObserver)
        \hbox{\ttfamily X}
        \end{document}
        """#
        for file in [courierFile.replacingOccurrences(of: "pcrr8t", with: "pcrb8t"),
                     courierFile.replacingOccurrences(of: #"\hyphenchar\font\m@ne"#, with: "")] {
            XCTAssertThrowsError(try compile(source, files: ["t1pcr.fd": file], engineProfile: .dvi)) {
                XCTAssertTrue(String(describing: $0).lowercased().contains("unsupported"), "\($0)")
            }
        }
        for size in [10, 12] {
            let shared = source.replacingOccurrences(of: #"\begin{document}"#,
                with: #"\begin{document}\font\existing=pcrr8t at \#(size)pt\relax"#)
            XCTAssertThrowsError(try compile(shared, files: ["t1pcr.fd": courierFile], engineProfile: .dvi)) {
                XCTAssertTrue(String(describing: $0).contains("hyphen"), "\($0)")
            }
        }
    }

    func testDocumentEntryChoosesTheSeriesAfterBeforeHooksAndPreservesCustomDefaults() throws {
        let doc = try compile(#"""
        \documentclass{article}\pagestyle{empty}\makeatletter
        \#(declaredTimes)
        \def\bfseries@sf{sb}
        \def\report#1{\typeout{TP:#1=\bfseries@rm/\bfseries@sf/\bfseries@tt}}
        \AddToHook{begindocument/before}{\def\ttdefault{pcr}\report{before}}
        \AtBeginDocument{\report{after}\def\ttdefault{cmtt}}
        \begin{document}\report{body}X\end{document}
        """#, engineProfile: .dvi)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("TP:") }, [
            "TP:before=bx/sb/bx", "TP:after=b/sb/b", "TP:body=b/sb/b"
        ])
    }

    func testBoldSmallCapsKeepTheSeriesAndWarmOnlyTheVerifiedShape() throws {
        for (base, family, dimensions) in [(declaredTimes, "ptm", "2177096/453176/7531"),
                                            (declaredPalatino, "ppl", "2282598/440396/7204")] {
            let source = #"""
            \documentclass{article}\pagestyle{empty}\makeatletter
            \#(base)
            \DeclareFontShape{T1}{\#(family)}{b}{n}{<->\#(family)b8t}{}
            \DeclareFontShape{T1}{\#(family)}{m}{sc}{<->\#(family)rc8t}{}
            \DeclareFontShape{T1}{\#(family)}{b}{sc}{<->\#(family)bc8t}{}
            \begin{document}\#(timesPickupObserver)
            \def\once{\setbox8=\vbox{\bfseries\scshape\hbox{Aa To.}}
              \typeout{TP:title=\f@series/\number\wd8/\number\ht8/\number\dp8}\box8}
            \once\once
            \let\pickup@font\oldpick\let\define@newfont\olddefine
            \typeout{TP:end=\the\loads/\fontname\font}
            \end{document}
            """#
            for mode in [BarenEngineProfile.dvi, .pdfTeX] {
                let doc = try compile(source, engineProfile: mode)
                let roman = family + "r8t", bold = family + "b8t", small = family + "bc8t"
                XCTAssertEqual(doc.messages.filter { $0.hasPrefix("TP:") }, [
                    "TP:pickup=1/\(roman)/\(bold)", "TP:pickup=2/\(bold)/\(small)", "TP:title=m/" + dimensions,
                    "TP:pickup=2/\(roman)/\(bold)", "TP:pickup=2/\(bold)/\(small)", "TP:title=m/" + dimensions,
                    "TP:end=2/" + roman
                ])
                XCTAssertEqual(Set(doc.pages.flatMap(\.runs).compactMap(\.texFont)), [small])
            }
            let redirected = source.replacingOccurrences(of: family + "bc8t", with: family + "rc8t")
            XCTAssertThrowsError(try compile(redirected, engineProfile: .dvi)) {
                XCTAssertTrue(String(describing: $0).contains("deferred font request after pickup"), "\($0)")
            }
            // The verified medium shape cannot authorize a series change
            // that bypassed the declaration, even at the original size.
            for (step, reason) in [
                (#"\scshape\def\f@series{b}\selectfont"#, "small-caps shape adjustment"),
                (#"\bfseries\scshape\def\f@series{m}\selectfont"#, "small-caps shape adjustment"),
                (#"\scshape\bfseries"#, "deferred font request after pickup")
            ] {
                let bypassed = source.replacingOccurrences(of: #"\bfseries\scshape"#, with: step)
                XCTAssertThrowsError(try compile(bypassed, engineProfile: .dvi)) {
                    XCTAssertTrue(String(describing: $0).contains(reason), "\($0)")
                }
            }
            let resized = source.replacingOccurrences(of: #"\bfseries\scshape"#,
                                                      with: #"\bfseries\scshape\fontsize{12}{14}\selectfont"#)
            for mode in [BarenEngineProfile.dvi, .pdfTeX] {
                let doc = try compile(resized, engineProfile: mode)
                XCTAssertEqual(Set(doc.pages.flatMap(\.runs).compactMap(\.texFont)), [family + "bc8t"])
                XCTAssertEqual(Set(doc.pages.flatMap(\.runs).map(\.sizeSP)), [786432])
            }
        }
    }

    func testTimesAndPalatinoSelectBoldItalicInEitherOrder() throws {
        // Original latex title dimensions and the font cache on a
        // second selection after the local vbox group has closed.
        for (family, dimensions) in [("ptm", "1758327/450228/8844"), ("ppl", "1857279/440068/7860")] {
            for (request, first) in [(#"\bfseries\itshape"#, "b8t"), (#"\itshape\bfseries"#, "ri8t")] {
                let source = #"""
                \documentclass{article}\pagestyle{empty}\makeatletter
                \DeclareFontFamily{T1}{\#(family)}{}
                \DeclareFontShape{T1}{\#(family)}{m}{n}{<->\#(family)r8t}{}
                \DeclareFontShape{T1}{\#(family)}{b}{n}{<->\#(family)b8t}{}
                \DeclareFontShape{T1}{\#(family)}{m}{it}{<->\#(family)ri8t}{}
                \DeclareFontShape{T1}{\#(family)}{b}{it}{<->\#(family)bi8t}{}
                \DeclareFontShape{T1}{\#(family)}{bx}{n}{<->ssub*\#(family)/b/n}{}
                \DeclareFontShape{T1}{\#(family)}{bx}{it}{<->ssub*\#(family)/b/it}{}
                \renewcommand{\encodingdefault}{T1}\renewcommand{\rmdefault}{\#(family)}
                \begin{document}\#(timesPickupObserver)
                \def\once{\setbox8=\vbox{\fontsize{10}{22}\selectfont\#(request)\hbox{Aa To.}}
                  \typeout{TP:title=\number\wd8/\number\ht8/\number\dp8}\box8}
                \once\once
                \let\pickup@font\oldpick\let\define@newfont\olddefine
                \typeout{TP:end=\the\loads/\fontname\font}
                \end{document}
                """#
                let normal = family + "r8t", middle = family + first, italic = family + "bi8t"
                for mode in [BarenEngineProfile.dvi, .pdfTeX] {
                    let doc = try compile(source, engineProfile: mode)
                    XCTAssertEqual(doc.messages.filter { $0.hasPrefix("TP:") }, [
                        "TP:pickup=0/\(normal)/\(normal)", "TP:pickup=1/\(normal)/\(middle)",
                        "TP:pickup=2/\(middle)/\(italic)", "TP:title=\(dimensions)",
                        "TP:pickup=2/\(normal)/\(normal)", "TP:pickup=2/\(normal)/\(middle)",
                        "TP:pickup=2/\(middle)/\(italic)", "TP:title=\(dimensions)", "TP:end=2/\(normal)"
                    ])
                    XCTAssertEqual(Set(doc.pages.flatMap(\.runs).compactMap(\.texFont)), [italic])
                }
                for mode in [BarenEngineProfile.dvi, .pdfTeX] {
                    for face in [italic, middle] {
                        let changed = source.replacingOccurrences(of: "<->" + face, with: "<->" + normal)
                        XCTAssertThrowsError(try compile(changed, engineProfile: mode)) {
                            let reason = String(describing: $0)
                            XCTAssertTrue(reason.contains("pickup") || reason.contains("fontshapeloader"), reason)
                        }
                    }
                    let reverse = first == "b8t" ? #"\itshape\bfseries"# : #"\bfseries\itshape"#
                    let mixed = source.replacingOccurrences(of: #"\once\once"#,
                        with: #"\once\setbox8=\vbox{\fontsize{10}{22}\selectfont"# + reverse + #"\hbox{Aa To.}}\box8"#)
                        .replacingOccurrences(of: #"\fontsize{10}"#, with: #"\fontsize{9}"#)
                    let doc = try compile(mixed, engineProfile: mode)
                    let runs = doc.pages.flatMap(\.runs)
                    XCTAssertEqual(Set(runs.compactMap(\.texFont)), [italic])
                    XCTAssertEqual(Set(runs.map(\.sizeSP)), [9 * 65536])
                    XCTAssertTrue(doc.messages.contains("TP:end=4/" + normal), "\(doc.messages)")
                }
            }
        }
    }

    func testTimesAndPalatinoBoldSeriesUseTheirOwnLoadedShapes() throws {
        for (base, family, dimensions) in [(declaredTimes, "ptm", "1833039/451540/7860"),
                                            (declaredPalatino, "ppl", "1893974/458748/7531")] {
            for step in [#"\bfseries"#, #"\fontseries{b}\selectfont"#] {
                let source = #"""
                \documentclass{article}\pagestyle{empty}\makeatletter
                \#(base)
                \DeclareFontShape{T1}{\#(family)}{b}{n}{<->\#(family)b8t}{}
                \DeclareFontShape{T1}{\#(family)}{bx}{n}{<->ssub*\#(family)/b/n}{}
                \begin{document}\#(timesPickupObserver)
                \def\once{\setbox8=\vbox{\fontsize{10}{22}\selectfont\#(step)\hbox{Aa To.}}
                  \typeout{TP:title=\number\wd8/\number\ht8/\number\dp8}\box8}
                \once\once
                \let\pickup@font\oldpick\let\define@newfont\olddefine
                \typeout{TP:end=\the\loads/\fontname\font}
                \end{document}
                """#
                for mode in [BarenEngineProfile.dvi, .pdfTeX] {
                    let doc = try compile(source, engineProfile: mode)
                    let normal = family + "r8t", bold = family + "b8t"
                    XCTAssertEqual(doc.messages.filter { $0.hasPrefix("TP:") }, [
                        "TP:pickup=0/\(normal)/\(normal)", "TP:pickup=1/\(normal)/\(bold)",
                        "TP:title=\(dimensions)", "TP:pickup=1/\(normal)/\(normal)",
                        "TP:pickup=1/\(normal)/\(bold)", "TP:title=\(dimensions)", "TP:end=1/\(normal)"
                    ])
                    XCTAssertEqual(Set(doc.pages.flatMap(\.runs).compactMap(\.texFont)), [bold])
                }
                let changed = source.replacingOccurrences(of: "<->" + family + "b8t", with: "<->" + family + "r8t")
                XCTAssertThrowsError(try compile(changed, engineProfile: .dvi)) {
                    XCTAssertTrue(String(describing: $0).contains("unsupported") ||
                                  String(describing: $0).contains("Unsupported"), "\($0)")
                }
            }
        }
    }

    func testStockBoldAndExplicitSubstitutionRetainTheirRequestedSeries() throws {
        for (base, family) in [(declaredTimes, "ptm"), (declaredPalatino, "ppl")] {
            let source = #"""
            \documentclass{article}\pagestyle{empty}\makeatletter
            \#(base)
            \DeclareFontShape{T1}{\#(family)}{b}{n}{<->\#(family)b8t}{}
            \DeclareFontShape{T1}{\#(family)}{bx}{n}{<->ssub*\#(family)/b/n}{}
            \def\bfseries@rm{bx}
            \begin{document}
            {\fontseries{bx}\selectfont\typeout{TP:\expandafter\string\font@name/\fontname\font}Y}
            \ifcsname T1/\#(family)/b/n/10\endcsname\typeout{TP:target}\fi
            {\bfseries\typeout{TP:\f@series/\fontname\font}X}
            \end{document}
            """#
            let doc = try compile(source, engineProfile: .dvi)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("TP:") }, [
                "TP:\\T1/\(family)/bx/n/10/\(family)b8t", "TP:target", "TP:b/\(family)b8t"
            ])
            for order in [#"\fontshape{it}\fontseries{b}"#, #"\fontseries{b}\fontshape{it}"#] {
                let changed = source.replacingOccurrences(of: #"\bfseries\typeout"#,
                    with: timesPickupObserver + order + #"\selectfont\typeout"#)
                XCTAssertThrowsError(try compile(changed, engineProfile: .dvi)) {
                    XCTAssertTrue(String(describing: $0).contains("unsupported"), "\($0)")
                }
            }
        }
    }

    func testPlainBoldIsNotAnAliasForExtendedComputerModern() throws {
        XCTAssertThrowsError(try compile(#"""
        \documentclass{article}\makeatletter\def\bfseries@rm{b}
        \begin{document}\bfseries X\end{document}
        """#, engineProfile: .dvi)) {
            XCTAssertTrue(String(describing: $0).contains("OT1/cmr/b/n"), "\($0)")
        }
    }

    func testStockTimesBoldCacheConsumerRetainsTheSubsequentItalicFace() throws {
        let source = #"""
        \documentclass{article}\pagestyle{empty}\makeatletter
        \#(declaredTimes)
        \DeclareFontShape{T1}{ptm}{b}{n}{<->ptmb8t}{}
        \DeclareFontShape{T1}{ptm}{bx}{n}{<->ssub*ptm/b/n}{}
        \begin{document}
        {\fontseries{b}\selectfont\hbox{A}}
        {\fontshape{it}\selectfont
          \hbox{\ifcsname T1/ptm/b/n/10\endcsname\font@name\fi B}}
        \end{document}
        """#
        // Genuine pdfTeX draws B in italic through its resolved selector.
        // An implementation that makes the bold cache visible without
        // retaining the next selector instead uses the stale roman font.
        for profile in [BarenEngineProfile.dvi, .standard, .pdfTeX] {
            let document = try compile(source, engineProfile: profile)
            let body = document.pages.flatMap(\.runs).filter { $0.role == "body" }
            XCTAssertEqual(body.map(\.text), ["A", "B"])
            XCTAssertEqual(body.map(\.texFont), ["ptmb8t", "ptmri8t"])
            XCTAssertEqual(body.map(\.advanceSP), [473168, 400424])
        }
    }

    private let declaredPalatino = #"""
    \DeclareFontFamily{T1}{ppl}{}
    \DeclareFontShape{T1}{ppl}{m}{n}{<->pplr8t}{}
    \renewcommand{\encodingdefault}{T1}
    \renewcommand{\rmdefault}{ppl}
    """#

    private let ecRoman = #"""
    \DeclareFontFamily{T1}{cmr}{}
    \DeclareFontShape{T1}{cmr}{m}{n}{<5><6><7><8><9><10><10.95><12><14.4><17.28><20.74><24.88><29.86><35.83>genb*ecrm}{}
    \renewcommand{\encodingdefault}{T1}
    """#

    func testAlignmentRunsLivePickupInCellsAndTemplates() throws {
        let cases = [
            (ecRoman, "ecrm1000", "ecrm0900", "ecrm0900"),
            (declaredTimes, "ptmr8t", "ptmr8t", "ptmr8t at 9.0pt"),
            (declaredPalatino, "pplr8t", "pplr8t", "pplr8t at 9.0pt")
        ]
        for (declaration, initial, face, selected) in cases {
            let source = #"""
            \documentclass{article}\pagestyle{empty}\makeatletter
            \#(declaration)
            \begin{document}\#(timesPickupObserver)
            \setbox2=\vbox{\halign{\fontsize{9}{14}\selectfont#\hfil&\hfil#\cr
                X&\fontsize{9}{14}\selectfont Y\cr}}
            \box2
            \setbox3=\vbox{\halign{#&\fontsize{9}{14}\selectfont#\cr
                S\span T\cr \omit\fontsize{9}{14}\selectfont U&V\cr}}
            \box3
            \let\pickup@font\oldpick \let\define@newfont\olddefine
            \noindent Z\par\end{document}
            """#
            for profile in [BarenEngineProfile.dvi, .pdfTeX] {
                let doc = try compile(source, engineProfile: profile)
                let runs = doc.pages.flatMap(\.runs)
                XCTAssertEqual(runs.map(\.text).joined(), "XYSTUVZ")
                XCTAssertEqual(runs.map(\.texFont), [face, face, initial, face, face, face, initial])
                XCTAssertEqual(runs.map(\.sizeSP), [589824, 589824, 655360, 589824, 589824, 589824, 655360])
                XCTAssertEqual(doc.messages.filter { $0.hasPrefix("TP:") },
                               Array(repeating: "TP:pickup=1/\(initial)/\(selected)", count: 5))
            }
        }
    }

    func testAlignmentDoesNotExposePickupContinuationsToLookahead() throws {
        for step in [#"\futurelet\peek\relax"#, #"\@gobble"#] {
            let source = #"""
            \documentclass{article}\makeatletter
            \#(ecRoman)
            \begin{document}
            \let\origpick\pickup@font
            \def\pickup@font{\origpick\#(step)}
            \setbox2=\vbox{\halign{#\hfil\cr \fontsize{9}{14}\selectfont X\cr}}
            \box2\end{document}
            """#
            let template = source.replacingOccurrences(of: #"#\hfil\cr \fontsize{9}{14}\selectfont X"#,
                                                       with: #"\fontsize{9}{14}\selectfont#\hfil\cr X"#)
            for (input, profile) in [(source, BarenEngineProfile.dvi), (template, .pdfTeX)] {
                XCTAssertThrowsError(try compile(input, engineProfile: profile), step) {
                    XCTAssertTrue(String(describing: $0).contains("Inspecting an NFSS body acquisition continuation"),
                                  "\(step): \($0)")
                }
            }
        }
    }

    func testECRomanPickupUsesTheOpticalSizeOnMissAndHit() throws {
        let source = #"""
        \documentclass{article}\pagestyle{empty}\makeatletter
        \#(ecRoman)
        \AtBeginDocument{\#(timesPickupObserver)
          \selectfont
          {\fontsize{10.95}{13.6}\selectfont\noindent A\par}
          \let\pickup@font\oldpick \let\define@newfont\olddefine}
        \begin{document}
        \noindent B\par
        \end{document}
        """#
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            let doc = try compile(source, engineProfile: profile)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("TP:") }, [
                "TP:pickup=0/ecrm1000/ecrm1000", "TP:pickup=1/ecrm1000/ecrm1095"
            ])
            let runs = doc.pages.flatMap(\.runs).filter { $0.role == "body" }
            XCTAssertEqual(runs.map(\.texFont), ["ecrm1095", "ecrm1000"])
            XCTAssertEqual(runs.map(\.sizeSP), [717619, 655360])
        }
    }

    func testECRomanPickupKeepsTheFourteenDeclaredDesignSizes() throws {
        let sizes = ["5", "6", "7", "8", "9", "10", "10.95", "12", "14.4", "17.28", "20.74", "24.88", "29.86", "35.83"]
        let body = sizes.map { #"{\fontsize{\#($0)}{27}\selectfont\noindent X\par}"# }.joined(separator: "\n")
        let source = #"""
        \documentclass{article}\pagestyle{empty}\makeatletter
        \#(ecRoman)
        \begin{document}
        \#(timesPickupObserver)
        \#(body)
        \let\pickup@font\oldpick \let\define@newfont\olddefine
        \end{document}
        """#
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            let runs = try compile(source, engineProfile: profile).pages.flatMap(\.runs).filter { $0.role == "body" }
            XCTAssertEqual(runs.map(\.texFont), ["ecrm0500", "ecrm0600", "ecrm0700", "ecrm0800", "ecrm0900",
                "ecrm1000", "ecrm1095", "ecrm1200", "ecrm1440", "ecrm1728", "ecrm2074", "ecrm2488", "ecrm2986", "ecrm3583"])
            XCTAssertEqual(runs.map(\.sizeSP), [327680, 393216, 458752, 524288, 589824, 655360, 717619,
                786432, 943718, 1132462, 1359217, 1630536, 1956905, 2348155])
        }
    }

    func testECRomanQueueRunsBeforeEachPickupInBodyAndPackedMaterial() throws {
        for body in [#"{\fontsize{9}{12}\selectfont\mdseries\upshape\noindent X\par}"#,
                     #"\setbox2=\vbox{\fontsize{9}{12}\selectfont\mdseries\upshape\noindent X\par}\box2"#] {
            let source = #"""
            \documentclass{article}\pagestyle{empty}\makeatletter
            \#(ecRoman)
            \begin{document}
            \#(timesPickupObserver)
            \#(body)
            \let\pickup@font\oldpick \let\define@newfont\olddefine
            \noindent Y\end{document}
            """#
            for profile in [BarenEngineProfile.dvi, .pdfTeX] {
                let doc = try compile(source, engineProfile: profile)
                XCTAssertEqual(doc.messages.filter { $0.hasPrefix("TP:") }, [
                    "TP:pickup=1/ecrm1000/ecrm0900", "TP:pickup=1/ecrm0900/ecrm0900", "TP:pickup=1/ecrm0900/ecrm0900"
                ])
                XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.texFont), ["ecrm0900", "ecrm1000"])
            }
        }
    }

    func testECUprightExposesPendingRequestsUntilSelectfont() throws {
        let source = #"""
        \documentclass{article}\pagestyle{empty}\makeatletter
        \#(ecRoman)
        \def\showstate{\typeout{Q:\ifx\delayed@f@adjustment\@empty no\else yes\fi/\f@series/\f@shape}}
        \begin{document}
        \#(timesPickupObserver)
        \fontseries{m}\fontshape{n}\showstate\selectfont\showstate
        \let\pickup@font\oldpick \let\define@newfont\olddefine
        \noindent X\end{document}
        """#
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            let doc = try compile(source, engineProfile: profile)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("Q:") || $0.hasPrefix("TP:") },
                           ["Q:yes/m/n", "TP:pickup=0/ecrm1000/ecrm1000", "Q:no/m/n"])
        }
    }

    func testECRomanQueueDoesNotAcceptAlteredSeriesRulesOrMissingFaces() throws {
        for (change, expected) in [
            (#"\expandafter\def\csname series@m@m\endcsname{{bx}{}}\mdseries"#, "changed deferred series rule"),
            (#"\bfseries"#, "Deferred NFSS series fallback"),
            (#"\itshape"#, "Deferred NFSS series fallback"),
            (#"\expandafter\def\csname T1/cmr/m/n\endcsname{<->ecrm1000}\mdseries"#, "pickup context or declaration")
        ] {
            let source = #"""
            \documentclass{article}\pagestyle{empty}\makeatletter
            \#(ecRoman)
            \begin{document}
            \#(timesPickupObserver)
            \#(change)
            \let\pickup@font\oldpick \let\define@newfont\olddefine
            \noindent X\end{document}
            """#
            for profile in [BarenEngineProfile.dvi, .pdfTeX] {
                XCTAssertThrowsError(try compile(source, engineProfile: profile)) {
                    XCTAssertTrue(String(describing: $0).contains(expected), "\(change): \($0)")
                }
            }
        }
    }

    private let ecBoldAndItalic = #"""
    \DeclareFontShape{T1}{cmr}{bx}{n}{<5><6><7><8><9><10><10.95><12><14.4><17.28><20.74><24.88><29.86><35.83>genb*ecbx}{}
    \DeclareFontShape{T1}{cmr}{m}{it}{<5><6><7><8><9><10><10.95><12><14.4><17.28><20.74><24.88><29.86><35.83>genb*ecti}{}
    \DeclareFontShape{T1}{cmr}{bx}{it}{<5><6><7><8><9><10><10.95><12><14.4><17.28><20.74><24.88><29.86><35.83>genb*ecbi}{}
    """#

    func testECBodySeriesAndShapeUseTheSelectedDesignAndShareCacheHits() throws {
        // Matching \pickup@font and \define@newfont traces from LaTeX.
        let source = #"""
        \documentclass{article}\pagestyle{empty}\makeatletter
        \#(ecRoman)
        \#(ecBoldAndItalic)
        \begin{document}
        \#(timesPickupObserver)
        \setbox2=\vbox{\fontsize{10.95}{20}\selectfont
           \bfseries\itshape\mdseries\bfseries
           \typeout{EC:shape=\f@series/\f@shape/\f@size}\noindent A\par}
        \box2
        {\fontsize{10.95}{20}\fontshape{it}\fontseries{bx}\selectfont
         \noindent B\upshape C\mdseries D\par}
        \typeout{EC:end=\the\loads/\fontname\font}
        \let\pickup@font\oldpick \let\define@newfont\olddefine
        \noindent E\end{document}
        """#
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            let doc = try compile(source, engineProfile: profile)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("TP:") }, [
                "TP:pickup=1/ecrm1000/ecrm1095", "TP:pickup=2/ecrm1095/ecbx1095",
                "TP:pickup=3/ecbx1095/ecbi1095", "TP:pickup=4/ecbi1095/ecti1095",
                "TP:pickup=4/ecti1095/ecbi1095", "TP:pickup=4/ecrm1000/ecbi1095",
                "TP:pickup=4/ecbi1095/ecbx1095", "TP:pickup=4/ecbx1095/ecrm1095"
            ])
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("EC:") }, [
                "EC:shape=bx/it/10.95", "EC:end=4/ecrm1000"
            ])
            XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.texFont),
                           ["ecbi1095", "ecbi1095", "ecbx1095", "ecrm1095", "ecrm1000"])
        }
    }

    func testECBodyRejectsWrongMetricsAndUnverifiedBoldSlantedShape() throws {
        for (name, request, expected) in [
            ("ecbx", #"\bfseries"#, "EC bold pickup"),
            ("ecti", #"\itshape"#, "EC italic pickup"),
            ("ecbi", #"\fontseries{bx}\fontshape{it}\selectfont"#, "EC bold italic pickup"),
            ("ecbl", #"\bfseries\slshape"#, "altered deferred series merge continuation")
        ] {
            let shapes = name == "ecbl" ? ecBoldAndItalic : ecBoldAndItalic.replacingOccurrences(
                of: "genb*" + name, with: "genb*ecrm")
            let source = #"""
            \documentclass{article}\pagestyle{empty}\makeatletter
            \#(ecRoman)
            \#(shapes)
            \DeclareFontShape{T1}{cmr}{bx}{sl}{<5><6><7><8><9><10><10.95><12><14.4><17.28><20.74><24.88><29.86><35.83>genb*ecbl}{}
            \begin{document}
            \#(timesPickupObserver)
            \#(request) X
            \end{document}
            """#
            for profile in [BarenEngineProfile.dvi, .pdfTeX] {
                XCTAssertThrowsError(try compile(source, engineProfile: profile)) {
                    XCTAssertTrue(String(describing: $0).contains(expected), "\(name): \($0)")
                }
            }
        }
    }

    private let ecSlant = #"\DeclareFontShape{T1}{cmr}{m}{sl}{<5><6><7><8><9><10><10.95><12><14.4><17.28><20.74><24.88><29.86><35.83>genb*ecsl}{}"#

    func testRunningTextCommandsAcquireItalicWithoutLeakingTheShape() throws {
        for (family, base) in [("ptm", declaredTimes), ("ppl", declaredPalatino)] {
            let italic = #"\DeclareFontShape{T1}{ppl}{m}{it}{<->pplri8t}{}"#
            let source = #"""
            \documentclass{article}\pagestyle{plain}\makeatletter
            \#(base)
            \#(family == "ppl" ? italic : "")
            \DeclareFontShape{T1}{\#(family)}{b}{n}{<->\#(family)b8t}{}
            \DeclareFontShape{T1}{\#(family)}{b}{it}{<->\#(family)bi8t}{}
            \def\@oddhead{\textit{H}J\hfil}
            \def\@oddfoot{\hfil\itshape\fontsize{9}{11}\selectfont G}
            \begin{document}
            \g@addto@macro\pickup@font{\begingroup
              \typeout{PU:\thepage/\expandafter\fontname\font@name}\endgroup}
            \noindent A\newpage\noindent B\par\clearpage
            \typeout{END:\fontname\font}
            \end{document}
            """#
            for engine in [BarenEngineProfile.dvi, .pdfTeX] {
                let doc = try compile(source, engineProfile: engine)
                let regular = family + "r8t", slanted = family + "ri8t"
                XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PU:") }, [1, 2].flatMap { page in
                    ["PU:\(page)/\(regular)", "PU:\(page)/\(regular)", "PU:\(page)/\(slanted)",
                     "PU:\(page)/\(slanted)", "PU:\(page)/\(slanted) at 9.0pt"]
                })
                XCTAssertTrue(doc.messages.contains("END:\(regular)"))
                let runs = doc.pages.flatMap(\.runs)
                XCTAssertEqual(runs.filter { $0.text == "H" }.map(\.texFont), [slanted, slanted])
                XCTAssertEqual(runs.filter { $0.text == "J" }.map(\.texFont), [regular, regular])
                XCTAssertEqual(runs.filter { $0.text == "G" }.map(\.sizeSP), [589_824, 589_824])
                let changed = source.replacingOccurrences(of: slanted, with: regular)
                XCTAssertThrowsError(try compile(changed, engineProfile: engine)) {
                    XCTAssertTrue(String(describing: $0).contains("Unsupported declared T1"), "\($0)")
                }
                let restored = source.replacingOccurrences(of: #"\textit{H}"#, with: #"\textit{\textup{X}H}"#)
                let nested = try compile(restored, engineProfile: engine).pages.flatMap(\.runs)
                XCTAssertEqual(nested.filter { $0.text == "X" }.map(\.texFont), [regular, regular])
                XCTAssertEqual(nested.filter { $0.text == "H" }.map(\.texFont), [slanted, slanted])
                for command in [#"\textbf{H}"#, #"\bfseries H"#, #"\textit{\textbf{H}}"#] {
                    let bold = source.replacingOccurrences(of: #"\textit{H}"#, with: command)
                    XCTAssertThrowsError(try compile(bold, engineProfile: engine)) {
                        XCTAssertTrue(String(describing: $0).contains("Unsupported declared T1"), "\($0)")
                    }
                }
            }
        }
    }

    func testRunningPickupRetainsTheAcquiredFontsPropertiesAfterShipout() throws {
        let source = #"""
        \documentclass{article}\pagestyle{plain}\makeatletter
        \#(declaredTimes)
        \#(declaredTimesSmallCaps)
        \def\@oddhead{\scshape H\hfil}
        \def\@oddfoot{\hfil G}
        \newcount\serial
        \def\setprops#1{\lpcode#165=39 \rpcode#146=99 \efcode#165=72
          \pdffontexpand#1 20 20 1 autoexpand\relax}
        \def\report{\typeout{PU:\fontname\font/\the\lpcode\font65/\the\rpcode\font46/\the\efcode\font65}}
        \begin{document}
        \g@addto@macro\pickup@font{\begingroup\global\advance\serial by1\relax
          \ifnum\serial=3 \expandafter\setprops\font@name\fi\endgroup}
        \noindent B\par\clearpage
        \report\scshape\report
        \noindent A\par\pdfprotrudechars=2 \noindent A\par
        \end{document}
        """#
        for engine in [BarenEngineProfile.dvi, .pdfTeX] {
            let doc = try compile(source, engineProfile: engine)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PU:") }, ["PU:ptmr8t/0/0/1000", "PU:ptmrc8t/39/99/72"])
            let rows = doc.pages.flatMap(\.runs).filter { $0.text == "A" }
            XCTAssertEqual(rows.count, 2)
            XCTAssertEqual(try XCTUnwrap(rows.first).xSP - XCTUnwrap(rows.last).xSP, 25_559)
            let reset = source.replacingOccurrences(of: #"\lpcode#165=39 "#,
                with: #"\lpcode#165=39 \lpcode#165=0 \efcode#165=72 \efcode#165=1000 "#)
                .replacingOccurrences(of: #"\rpcode#146=99 \efcode#165=72"#, with: #"\rpcode#146=99 "#)
            let restored = try compile(reset, engineProfile: engine)
            XCTAssertTrue(restored.messages.contains("PU:ptmrc8t/0/99/1000"))
            XCTAssertEqual(Set(restored.pages.flatMap(\.runs).filter { $0.text == "A" }.map(\.xSP)).count, 1)
            for command in [#"\lpcode\font65=40 "#, #"\efcode\font65=40 "#,
                            #"\pdffontexpand\font 20 20 1 autoexpand\relax"#] {
                let changed = source.replacingOccurrences(of: #"\expandafter\setprops\font@name"#, with: command)
                XCTAssertThrowsError(try compile(changed, engineProfile: engine)) {
                    XCTAssertTrue(String(describing: $0).contains("running page material"), "\($0)")
                }
            }
        }
    }

    func testRunningPickupOverwritesAndClearsExistingParagraphTables() throws {
        for reset in [false, true] {
            let settings = reset
                ? #"\lpcode#165=0 \rpcode#146=0 \efcode#165=1000 \efcode#166=1000 "#
                : #"\lpcode#165=39 \rpcode#146=99 \efcode#165=500 \efcode#166=0 "#
            let source = #"""
            \documentclass{article}\pagestyle{plain}\makeatletter
            \#(declaredTimes)
            \#(declaredTimesSmallCaps)
            \newcount\serial
            \def\setprops#1{\#(settings)\pdffontexpand#1 20 20 1 autoexpand\relax}
            \def\@oddhead{\scshape H\hfil}\def\@oddfoot{\hfil G}
            \begin{document}
            {\scshape\lpcode\font65=23 \rpcode\font46=80 \efcode\font65=0 \efcode\font66=80 }
            \g@addto@macro\pickup@font{\begingroup\global\advance\serial by1\relax
              \ifnum\serial=3 \expandafter\setprops\font@name\fi\endgroup}
            \noindent B\par\clearpage\scshape
            {\pdfprotrudechars=2 \parfillskip=0pt \spaceskip=3pt plus 500pt
             \setbox8=\vbox{\noindent A B.\par}
             \setbox8=\vbox{\unvbox8\global\setbox9=\lastbox}
             \dimen0=\leftmarginkern9\relax\dimen2=\rightmarginkern9\relax
             \typeout{PU:\number\dimen0/\number\dimen2}}
            {\hsize=22pt \spaceskip=3pt plus 10pt minus 10pt
             \parfillskip=0pt \parindent=0pt \pdfadjustspacing=2 \noindent A B.\par}
            \end{document}
            """#
            for engine in [BarenEngineProfile.dvi, .pdfTeX] {
                let doc = try compile(source, engineProfile: engine)
                XCTAssertTrue(doc.messages.contains(reset ? "PU:0/0" : "PU:-25559/-64881"))
                let row = try XCTUnwrap(doc.pages.last).runs.filter { $0.role == "body" }
                XCTAssertEqual(row.map(\.text), ["A", "B", "."])
                XCTAssertEqual(row.map(\.horizontalPermille), reset ? [1020, 1020, 1020] : [1010, nil, 1020])
                XCTAssertEqual(row.map(\.advanceSP), reset ? [516_055, 479_286, 200_540] : [510_995, 469_888, 200_540])
            }
        }
    }

    func testSmallCapsFirstSelectedInAHeaderUseTheSamePhysicalKeyOnReuse() throws {
        for (family, base) in [("ptm", declaredTimes), ("ppl", declaredPalatino)] {
            let source = #"""
            \documentclass{article}\pagestyle{plain}\makeatletter
            \#(base)
            \DeclareFontShape{T1}{\#(family)}{m}{sc}{<->\#(family)rc8t}{}
            \def\@oddhead{\scshape\fontsize{9}{11}\selectfont H\hfil}
            \def\@oddfoot{\hfil G}
            \begin{document}
            \g@addto@macro\pickup@font{\begingroup
              \typeout{PU:\thepage/\expandafter\fontname\font@name}\endgroup}
            \noindent A\newpage\noindent B\par\clearpage
            \typeout{END:\fontname\font}
            \end{document}
            """#
            for engine in [BarenEngineProfile.dvi, .pdfTeX] {
                let doc = try compile(source, engineProfile: engine)
                let roman = family + "r8t", caps = family + "rc8t"
                XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PU:") }, [1, 2].flatMap { page in
                    ["PU:\(page)/\(roman)", "PU:\(page)/\(roman)", "PU:\(page)/\(caps)", "PU:\(page)/\(caps) at 9.0pt"]
                })
                XCTAssertTrue(doc.messages.contains("END:\(roman)"))
                let runs = doc.pages.flatMap(\.runs)
                XCTAssertEqual(runs.filter { $0.text == "H" }.map(\.sizeSP), [589_824, 589_824])
                XCTAssertEqual(runs.filter { $0.text == "H" }.map(\.texFont), [caps, caps])
                XCTAssertEqual(runs.filter { $0.text == "G" }.map(\.texFont), [roman, roman])
                let reuse = source
                    .replacingOccurrences(of: #"\hfil G"#, with: #"\scshape\fontsize{9}{11}\selectfont\hfil G"#)
                    .replacingOccurrences(of: #"\noindent B"#, with: #"\noindent{\scshape\fontsize{9}{11}\selectfont X}B"#)
                let reused = try compile(reuse, engineProfile: engine)
                let selected = reused.pages.flatMap(\.runs).filter { $0.text == "X" || $0.text == "G" }
                XCTAssertEqual(selected.map(\.texFont), [caps, caps, caps])
                XCTAssertEqual(selected.map(\.sizeSP), [589_824, 589_824, 589_824])
                // Appended code runs in a group of exactly the same depth
                // as the loader. Even reverting the key to relax must not
                // allow a callback to impersonate the kernel's extractor.
                for selector in [#"\global\font\other=cmr10 "#, #"\global\expandafter\font\font@name=cmr10 "#,
                    #"\global\expandafter\let\font@name\relax\global\expandafter\font\font@name=cmr10 "#] {
                    let changed = source.replacingOccurrences(of: #"\typeout{PU:"#,
                        with: #"\def\sctest{sc}\ifx\sctest\f@shape\#(selector)\fi\typeout{PU:"#)
                    XCTAssertThrowsError(try compile(changed, engineProfile: engine)) {
                        XCTAssertTrue(String(describing: $0).contains("persistent font assignment"), "\($0)")
                    }
                }
            }
        }
    }

    func testRunningFieldsReselectWarmTimesAndPalatinoFacesInOrder() throws {
        for (family, declarations, font) in [("ptm", declaredTimes, "ptmr8t"), ("ppl", declaredPalatino, "pplr8t")] {
            let source = #"""
            \documentclass{article}\pagestyle{plain}\makeatletter
            \#(declarations)
            \newcount\serial
            \def\report#1{\typeout{PU:#1/\thepage/\the\serial/\f@size}}
            \def\@oddhead{\fontsize{9}{11}\selectfont\report{H}H\hfil}
            \def\@oddfoot{\report{G}\hfil G}
            \begin{document}
            {\fontsize{9}{11}\selectfont}%
            \g@addto@macro\pickup@font{\begingroup\global\advance\serial by1\relax
              \report{\expandafter\fontname\font@name}\endgroup}
            \noindent A\newpage\noindent B\par\end{document}
            """#
            for engine in [BarenEngineProfile.dvi, .pdfTeX] {
                let doc = try compile(source, engineProfile: engine)
                XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PU:") }, [
                    "PU:\(font)/1/1/10", "PU:\(font)/1/2/10", "PU:\(font) at 9.0pt/1/3/9", "PU:H/1/3/9", "PU:G/1/3/10",
                    "PU:\(font)/2/4/10", "PU:\(font)/2/5/10", "PU:\(font) at 9.0pt/2/6/9", "PU:H/2/6/9", "PU:G/2/6/10"
                ])
                let runs = doc.pages.flatMap(\.runs)
                XCTAssertEqual(runs.filter { $0.text == "H" }.map(\.sizeSP), [589_824, 589_824])
                XCTAssertEqual(runs.filter { $0.text == "G" }.map(\.sizeSP), [655_360, 655_360])
                XCTAssertTrue(runs.allSatisfy { $0.texFont == font })
                let warm = #"{\fontsize{9}{11}\selectfont}"#
                for change in ["", warm + #"\global\expandafter\let\csname T1/\#(family)/m/n/9\endcsname\relax"#] {
                    let changed = source.replacingOccurrences(of: warm, with: change)
                    XCTAssertThrowsError(try compile(changed, engineProfile: engine)) {
                        let familyName = family == "ptm" ? "Times" : "Palatino"
                        XCTAssertTrue(String(describing: $0).contains("Unsupported declared T1 \(familyName) pickup context"), "\($0)")
                    }
                }
            }
        }
    }

    func testLiveRunningFieldsReselectOnlyProvenECRomanFonts() throws {
        func input(_ before: String) -> String {
            #"""
            \documentclass{article}\pagestyle{plain}\makeatletter
            \#(ecRoman)
            \newcount\serial
            \def\report#1{\typeout{PU:#1/\thepage/\the\serial/\f@size}}
            \def\@oddhead{\fontsize{9}{11}\selectfont\report{H}H\hfil}
            \def\@oddfoot{\report{G}\hfil G}
            \begin{document}
            \#(before)
            \g@addto@macro\pickup@font{\begingroup\global\advance\serial by1\relax
              \report{\expandafter\fontname\font@name}\endgroup}
            \noindent A\newpage\noindent B\par\end{document}
            """#
        }
        let warm = #"{\fontsize{9}{11}\selectfont}"#
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            let doc = try compile(input(warm), engineProfile: profile)
            // The original article class resets the font once for both
            // fields. The header's local selection cannot change the footer.
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PU:") }, [
                "PU:ecrm1000/1/1/10", "PU:ecrm1000/1/2/10", "PU:ecrm0900/1/3/9", "PU:H/1/3/9", "PU:G/1/3/10",
                "PU:ecrm1000/2/4/10", "PU:ecrm1000/2/5/10", "PU:ecrm0900/2/6/9", "PU:H/2/6/9", "PU:G/2/6/10"
            ])
            let runs = doc.pages.flatMap(\.runs)
            XCTAssertEqual(runs.filter { $0.text == "H" }.map(\.texFont), ["ecrm0900", "ecrm0900"])
            XCTAssertEqual(runs.filter { $0.text == "G" }.map(\.texFont), ["ecrm1000", "ecrm1000"])
            for (mutation, expected) in [
                (#"\global\expandafter\let\csname T1/cmr/m/n/9\endcsname\relax"#, "altered NFSS body acquisition"),
                (#"\global\let\pickup@font\relax"#, "Unsupported declared T1 EC roman pickup font")
            ] {
                let changed = input(warm).replacingOccurrences(of: #"\endgroup}"#,
                    with: #"\ifnum\serial=3 \#(mutation)\fi \endgroup}"#)
                XCTAssertThrowsError(try compile(changed, engineProfile: profile)) {
                    XCTAssertTrue(String(describing: $0).contains(expected), "\($0)")
                }
            }
            for before in ["", warm + #"\expandafter\let\csname T1/cmr/m/n/9\endcsname\relax"#] {
                XCTAssertThrowsError(try compile(input(before), engineProfile: profile)) {
                    XCTAssertTrue(String(describing: $0).contains("Unsupported declared T1 EC roman pickup"), "\($0)")
                }
            }
        }
    }

    func testHeadingsPreviewDoesNotConsumeTheFirstECSlantedPickup() throws {
        let source = #"""
        \documentclass{article}\makeatletter
        \#(ecRoman)\#(ecSlant)
        \def\ps@headings{\ps@empty\def\@oddhead{{\slshape\rightmark}\hfil\thepage}}
        \pagestyle{headings}\begin{document}
        \#(timesPickupObserver)
        \ifcsname T1/cmr/m/sl/10\endcsname\typeout{TP:early}\fi
        {\slshape\noindent A\par}
        \setbox2=\vbox{\slshape\noindent B\par}\box2
        \let\pickup@font\oldpick \let\define@newfont\olddefine
        \pagestyle{empty}\noindent C\end{document}
        """#
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            let doc = try compile(source, engineProfile: profile)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("TP:") },
                           Array(repeating: "TP:pickup=1/ecrm1000/ecsl1000", count: 2))
            XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.texFont), ["ecsl1000", "ecsl1000", "ecrm1000"])
            if profile == .pdfTeX {
                let reader = ReaderPageLayout(paperWidthMM: 148, paperHeightMM: 210,
                    marginsMM: .init(top: 15.1, right: 14.25, bottom: 18.8, left: 16.5), textScalePercent: 137)
                let scaled = try compile(source, engineProfile: profile, readerLayout: reader)
                XCTAssertEqual(scaled.messages, doc.messages)
                XCTAssertEqual(scaled.pages.flatMap(\.runs).map(\.texFont), ["ecsl1000", "ecsl1000", "ecrm1000"])
            }
        }
    }

    func testHeadingPreviewDoesNotMaskChangedECDeclarations() throws {
        let shared = ecSlant.replacingOccurrences(of: "{sl}", with: "{other}")
            .replacingOccurrences(of: "{}", with: #"{\relax}"#)
        for change in [#"\DeclareFontShape{T1}{cmr}{m}{sl}{<->ecrm1000}{}"#, shared,
                       #"\DeclareFontFamily{T1}{cmr}{\relax}"#] {
            let source = #"""
            \documentclass{article}\makeatletter
            \#(ecRoman)\#(ecSlant)
            \def\ps@headings{\ps@empty\def\@oddhead{{\slshape\rightmark}\hfil\thepage}}
            \pagestyle{headings}\begin{document}
            \#(change)\slshape\noindent B\par\end{document}
            """#
            for profile in [BarenEngineProfile.dvi, .pdfTeX] {
                XCTAssertThrowsError(try compile(source, engineProfile: profile)) {
                    XCTAssertTrue(String(describing: $0).contains("change after EC heading preview"), "\($0)")
                }
            }
        }
    }

    func testShippedHeadingCannotBeAssumedToLeaveAColdSlantedSelector() throws {
        let source = #"""
        \documentclass{article}\makeatletter
        \#(ecRoman)\#(ecSlant)
        \def\ps@headings{\ps@empty\def\@oddhead{{\slshape\rightmark}\hfil\thepage}}
        \pagestyle{headings}\begin{document}
        \markboth{Left}{Right}\noindent A\newpage
        \#(timesPickupObserver)
        \slshape\noindent B\par\end{document}
        """#
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            XCTAssertThrowsError(try compile(source, engineProfile: profile)) {
                XCTAssertTrue(String(describing: $0).contains("Unproven cached selector"), "\($0)")
            }
        }
    }

    func testECSlantedShapeRunsTheDeclaredMergeAndReusesItsPhysicalFont() throws {
        let source = #"""
        \documentclass{article}\pagestyle{empty}\makeatletter
        \#(ecRoman)
        \#(ecSlant)
        \begin{document}
        \#(timesPickupObserver)
        \setbox2=\vbox{\fontsize{9}{12}\selectfont\slshape\upshape\slshape\noindent A\par}
        \typeout{EC:defines=\the\loads}
        \let\pickup@font\oldpick \let\define@newfont\olddefine
        \box2\noindent B\end{document}
        """#
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            let doc = try compile(source, engineProfile: profile)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("TP:") }, [
                "TP:pickup=1/ecrm1000/ecrm0900", "TP:pickup=2/ecrm0900/ecsl0900",
                "TP:pickup=2/ecsl0900/ecrm0900", "TP:pickup=2/ecrm0900/ecsl0900"
            ])
            // One cold load for each face. Both subsequent selections hit.
            XCTAssertTrue(doc.messages.contains("EC:defines=2"))
            XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.texFont), ["ecsl0900", "ecrm1000"])
        }
    }

    func testSlantedPickupRejectsChangesToTheMergeAndPhysicalDeclaration() throws {
        for (change, expected) in [
            (#"\expandafter\def\csname shape@n@sl\endcsname{{n}{}}"#, "shape@n@sl"),
            (#"\expandafter\def\csname T1/cmr/m/sl\endcsname{<->ecrm1000}"#, "EC slanted pickup"),
            (#"\def\sldefault{\relax}"#, "nonliteral NFSS shape default"),
            (#"\fontshape{sl}\fontencoding{OT1}\selectfont"#, "encoding after a deferred NFSS shape"),
            (#"\slshape\bfseries"#, "altered deferred series merge continuation")
        ] {
            let source = #"""
            \documentclass{article}\pagestyle{empty}\makeatletter
            \#(ecRoman)
            \#(ecSlant)
            \begin{document}
            \#(timesPickupObserver)
            \#(change)\slshape
            \let\pickup@font\oldpick \let\define@newfont\olddefine
            \noindent X\end{document}
            """#
            for profile in [BarenEngineProfile.dvi, .pdfTeX] {
                XCTAssertThrowsError(try compile(source, engineProfile: profile)) {
                    XCTAssertTrue(String(describing: $0).contains(expected), "\(change): \($0)")
                }
            }
        }
    }

    func testOT1SlantedStillSelectsTheStockFaceAndCannotIgnoreANewDefault() throws {
        let source = #"\documentclass{article}\pagestyle{empty}\begin{document}\slshape A\end{document}"#
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            let doc = try compile(source, engineProfile: profile)
            XCTAssertEqual(doc.pages.first?.runs.first?.texFont, "cmsl10")
            let changed = source.replacingOccurrences(of: #"\slshape"#, with: #"\renewcommand\sldefault{it}\slshape"#)
            XCTAssertThrowsError(try compile(changed, engineProfile: profile)) {
                XCTAssertTrue(String(describing: $0).contains("sldefault"), "\($0)")
            }
        }
    }

    func testECOpticalSizeRetainsRequestedSpellingAndPublishesTheDesignSelector() throws {
        // LaTeX's size correction selects the physical instance before
        // pickup@font returns, without changing the requested size.
        let source = #"""
        \documentclass{article}\pagestyle{empty}\makeatletter
        \#(ecRoman)
        \begin{document}
        \#(timesPickupObserver)
        \g@addto@macro\do@subst@correction{\xdef\observedsize{\f@size}}
        \setbox2=\vbox{\fontsize{34}{40}\selectfont
          \typeout{EC:want=\expandafter\string\font@name/\f@size/\font@submax}
          \noindent A\par}
        \box2
        \typeout{EC:correct=\observedsize}
        \fontsize{35.83}{40}\selectfont\noindent B\par
        \fontsize{34}{40}\selectfont\noindent C\par
        \let\pickup@font\oldpick \let\define@newfont\olddefine
        \end{document}
        """#
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            let doc = try compile(source, engineProfile: profile)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("TP:") || $0.hasPrefix("EC:") }, [
                "TP:pickup=1/ecrm3583/ecrm3583",
                #"EC:want=\T1/cmr/m/n/34/34/1.83pt"#, "EC:correct=35.83",
                "TP:pickup=1/ecrm1000/ecrm3583", "TP:pickup=1/ecrm3583/ecrm3583"
            ])
            XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.texFont), Array(repeating: "ecrm3583", count: 3))
            XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.sizeSP), Array(repeating: 2348155, count: 3))
        }
    }

    func testECExpansionVerifiesThePhysicalMetricBehindAnOpticalAlias() throws {
        let source = #"""
        \documentclass{article}\pagestyle{empty}\makeatletter
        \#(ecRoman)
        \begin{document}\#(timesPickupObserver)
        \fontsize{11}{13}\selectfont
        \pdffontexpand\font 20 20 1 autoexpand\relax\pdfadjustspacing=2
        \hsize=30pt \spaceskip=3pt plus 10pt minus 10pt \parfillskip=0pt
        \noindent A B.\par\fontsize{10.95}{13}\selectfont\noindent A B.\par
        \let\pickup@font\oldpick \let\define@newfont\olddefine
        \end{document}
        """#
        let files = projectFiles(source)
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            let runs = try compile(source, engineProfile: profile).pages.flatMap(\.runs)
            XCTAssertEqual(runs.map(\.texFont), Array(repeating: "ecrm1095", count: 6))
            XCTAssertEqual(runs.map(\.sizeSP), Array(repeating: 717_619, count: 6))
            XCTAssertEqual(runs.map(\.horizontalPermille), Array(repeating: 1020, count: 6))
            XCTAssertThrowsError(try Baren.compileProject(entry: "main.tex", files: files,
                byteFiles: ["ecrm1095.tfm": Data(PackageResources.ecrm1000_tfm)],
                fontProfile: .computerModern, engineProfile: profile)) {
                XCTAssertTrue(String(describing: $0).contains("Conflicting ecrm1095.tfm"), "\($0)")
            }
        }
    }

    func testECOpticalSizeCorrectsAWarmDesignKeyOnceAndBreaksTiesDownward() throws {
        let source = #"""
        \documentclass{article}\pagestyle{empty}\makeatletter
        \#(ecRoman)
        \#(ecBoldAndItalic)
        \begin{document}
        \#(timesPickupObserver)
        \fontsize{10.95}{13}\bfseries
        \fontsize{11}{13}\selectfont
        \typeout{EC:want=\f@size/\font@submax/\the\loads}
        \fontsize{10.95}{13}\selectfont\fontsize{11}{13}\selectfont
        \noindent A\par
        \fontsize{5.5}{7}\selectfont\noindent B\par
        \fontsize{5}{7}\selectfont\noindent C\par
        \typeout{EC:loads=\the\loads}
        \let\pickup@font\oldpick \let\define@newfont\olddefine
        \end{document}
        """#
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            let doc = try compile(source, engineProfile: profile)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("EC:") }, ["EC:want=11/0.05pt/2", "EC:loads=3"])
            XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.texFont), ["ecbx1095", "ecbx0500", "ecbx0500"])
        }
    }

    func testECOpticalSizeCountsOnlyNewSelectorsAtTheInventoryLimit() throws {
        var fonts = NFSSFontInventory()
        let design = "T1/cmr/m/n/35.83", request = "T1/cmr/m/n/34"
        let font = FontInstance(name: "ecrm3583", size: 2348155)
        for i in 0..<(NFSSFontInventory.bodyLimit - 2) {
            XCTAssertTrue(fonts.register(font, as: "prior/\(i)"))
        }
        XCTAssertTrue(fonts.canRegister([request, design]))
        XCTAssertTrue(fonts.register(font, as: design))
        XCTAssertFalse(fonts.canRegister([request, "T1/cmr/m/n/10.95"]))
        XCTAssertTrue(fonts.canRegister([request, design]))
        XCTAssertTrue(fonts.register(font, as: request))
        XCTAssertTrue(fonts.canRegister([request, design]))
        XCTAssertFalse(fonts.canRegister(["T1/cmr/m/n/40", design]))
    }

    func testECOpticalSizeCannotOmitTheCorrectionOrForgeItsProvenance() throws {
        for (edit, message) in [
            (#"\def\do@subst@correction{}\fontsize{34}{40}\selectfont"#, "Missing EC optical-size correction"),
            (#"\fontsize{34}{40}\selectfont\expandafter\let\csname T1/cmr/m/n/35.83\expandafter\endcsname\csname T1/cmr/m/n/34\endcsname\fontsize{35.83}{40}\selectfont"#,
             "redefined NFSS body font cache")
        ] {
            let source = #"""
            \documentclass{article}\pagestyle{empty}\makeatletter
            \#(ecRoman)
            \begin{document}
            \#(timesPickupObserver)
            \#(edit) X
            \end{document}
            """#
            for profile in [BarenEngineProfile.dvi, .pdfTeX] {
                XCTAssertThrowsError(try compile(source, engineProfile: profile)) {
                    XCTAssertTrue(String(describing: $0).contains(message), "\($0)")
                }
            }
        }
    }

    func testECRomanPickupStopsOnAlteredSizeRules() throws {
        for command in [#"\expandafter\def\csname T1/cmr/m/n\endcsname{<->ecrm1095}\fontsize{11}{13}\selectfont"#,
                        #"\expandafter\def\csname T1/cmr/m/n\endcsname{<->ecrm1000}\selectfont"#] {
            let source = #"""
            \documentclass{article}\pagestyle{empty}\makeatletter
            \#(ecRoman)
            \begin{document}
            \#(timesPickupObserver)
            \#(command) X
            \end{document}
            """#
            for profile in [BarenEngineProfile.dvi, .pdfTeX] {
                XCTAssertThrowsError(try compile(source, engineProfile: profile)) { error in
                    XCTAssertTrue(String(describing: error).contains("Unsupported declared T1 EC roman pickup context or declaration"),
                                  "\(command) \(error)")
                }
            }
        }
    }

    func testPalatinoPickupRetainsTheRequestedSelectorAcrossColdAndWarmLoads() throws {
        let source = #"""
        \documentclass{article}\pagestyle{empty}\makeatletter
        \#(declaredPalatino)
        \AtBeginDocument{\#(timesPickupObserver)
          \selectfont
          {\fontsize{9}{11}\selectfont\noindent\char233\par}
          \fontsize{9}{11}\selectfont
          \let\pickup@font\oldpick \let\define@newfont\olddefine}
        \begin{document}
        \noindent ffi\par
        \end{document}
        """#
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            let doc = try compile(source, engineProfile: profile)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("TP:") }, [
                "TP:pickup=0/pplr8t/pplr8t",
                "TP:pickup=1/pplr8t/pplr8t at 9.0pt",
                "TP:pickup=1/pplr8t/pplr8t at 9.0pt"
            ])
            let runs = doc.pages.flatMap(\.runs).filter { $0.role == "body" }
            XCTAssertEqual(runs.map(\.texFont), ["pplr8t", "pplr8t"])
            XCTAssertEqual(runs.map(\.texSlot), [233, 30])
            XCTAssertEqual(runs.map(\.sizeSP), [589824, 589824])
        }
    }

    func testPalatinoPickupRefusesChangedShapeAndFamilyPrograms() throws {
        for change in [#"\expandafter\def\csname T1+ppl\endcsname{bad}"#,
                       #"\expandafter\def\csname T1/ppl/m/n\endcsname{<->pplri8t}"#,
                       #"\expandafter\def\csname <->pplr8t\endcsname{bad}"#] {
            let source = #"""
            \documentclass{article}\pagestyle{empty}\makeatletter
            \#(declaredPalatino)
            \begin{document}
            \#(timesPickupObserver)
            \#(change)
            \selectfont X
            \end{document}
            """#
            for profile in [BarenEngineProfile.dvi, .pdfTeX] {
                XCTAssertThrowsError(try compile(source, engineProfile: profile)) { error in
                    XCTAssertTrue(String(describing: error).contains("Unsupported declared T1 Palatino pickup"),
                                  "\(change) \(error)")
                }
            }
        }
    }

    func testDeclaredT1TimesBeginPickupUsesOriginalCacheAndSizedMiss() throws {
        let source = #"""
        \documentclass{article}\pagestyle{empty}\makeatletter
        \#(declaredTimes)
        \AtBeginDocument{\#(timesPickupObserver)
          \selectfont
          {\fontsize{9}{11}\selectfont\noindent\char233\par}
          \let\pickup@font\oldpick \let\define@newfont\olddefine}
        \begin{document}
        \typeout{TP:outside=\the\loads/\fontname\font}
        \noindent ffi\par
        \end{document}
        """#
        let doc = try compile(source, engineProfile: .dvi)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("TP:") }, [
            "TP:pickup=0/ptmr8t/ptmr8t",
            "TP:pickup=1/ptmr8t/ptmr8t at 9.0pt",
            "TP:outside=1/ptmr8t"
        ])
        let runs = doc.pages.flatMap(\.runs).filter { $0.role == "body" }
        XCTAssertEqual(runs.map(\.texFont), ["ptmr8t", "ptmr8t"])
        XCTAssertEqual(runs.map(\.texSlot), [233, 30])
        XCTAssertEqual(runs.map(\.sizeSP), [589824, 655360])
        let data = try doc.classicDVI()
        XCTAssertNotNil(data.range(of: Data("ptmr8t".utf8)))
    }

    func testDeclaredT1TimesBodyPickupReusesGlobalCacheAfterGroup() throws {
        let source = #"""
        \documentclass{article}\pagestyle{empty}\makeatletter
        \#(declaredTimes)
        \begin{document}
        \#(timesPickupObserver)
        {\fontsize{9}{11}\selectfont\typeout{TP:9pt-A=\number\fontcharwd\font65}}
        \fontsize{9}{11}\selectfont
        \let\pickup@font\oldpick \let\define@newfont\olddefine
        \noindent A\par
        \end{document}
        """#
        let doc = try compile(source)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("TP:") }, [
            "TP:pickup=1/ptmr8t/ptmr8t at 9.0pt",
            "TP:9pt-A=425851",
            "TP:pickup=1/ptmr8t/ptmr8t at 9.0pt"
        ])
        XCTAssertEqual(doc.pages.flatMap(\.runs).last?.sizeSP, 589824)
    }

    func testDeclaredT1TimesPickupDoesNotEnableOtherRequestsOrCallbacks() throws {
        let cases = [
            (#"\fontshape{it}\selectfont"#, "changed NFSS pickup outside direct roman"),
            (#"\def\pickup@font{\selectfont}\selectfont"#, "Reentrant selectfont"),
            (#"\def\pickup@font{\@gobble}\selectfont"#, "Inspecting an NFSS body acquisition continuation"),
            (#"\def\pickup@font{\global\expandafter\font\font@name=ptmr8t at 10pt\relax}\fontsize{9}{11}\selectfont"#,
             "Unsupported declared T1 Times pickup font"),
            (#"\def\pickup@font{\oldpick\hyphenchar\font@name=-1\relax}\fontsize{9}{11}\selectfont"#,
             "Hyphenchar assignment outside bounded body font extraction"),
            (#"\defaulthyphenchar=-1\relax\fontsize{9}{11}\selectfont"#, "Unsupported control sequence"),
            (#"\defaultskewchar=65\relax\fontsize{9}{11}\selectfont"#, "Unsupported control sequence"),
            (#"$x$"#, "unsupported: pickup@font"),
            (#"\selectfont X\clearpage"#, "redefined pickup@font during standard page output")
        ]
        for (body, failure) in cases {
            let source = #"""
            \documentclass{article}\makeatletter
            \#(declaredTimes)
            \begin{document}
            \#(timesPickupObserver)
            \#(body)
            \let\pickup@font\oldpick \let\define@newfont\olddefine
            \noindent X\end{document}
            """#
            XCTAssertThrowsError(try compile(source), body) {
                XCTAssertTrue(String(describing: $0).contains(failure), "\(body): \($0)")
            }
        }
    }

    func testPDFTeXReaderUsesLogicalFontsForBodyHeadAndFolio() throws {
        // Match projectFiles' stock setup in logical sp, including its
        // one-inch origin. Only the final physical projection should differ.
        let cases = [(declaredTimes, "ptmr8t", "ptmr8t"),
                     (declaredPalatino, "pplr8t", "pplr8t"),
                     (ecRoman, "ecrm1000", "ecrm0900")]
        for (declarations, body, head) in cases {
            let source = #"""
            \documentclass{article}\pagestyle{plain}\makeatletter
            \#(declarations)
            \newcount\serial
            \def\@oddhead{\fontsize{9}{11}\selectfont H\hfil}
            \def\@oddfoot{\hfil\thepage}
            \begin{document}
            {\fontsize{9}{11}\selectfont}%
            \g@addto@macro\pickup@font{\begingroup\global\advance\serial by1\relax
              \typeout{P:\the\serial/\fontname\font/\f@size}\endgroup}
            \noindent A\newpage\noindent B\par\end{document}
            """#
            let reference = try compile(source, engineProfile: .pdfTeX)
            let logical = reference.pages.flatMap(\.runs)
            XCTAssertEqual(reference.pages.count, 2)
            XCTAssertEqual(logical.filter { $0.text == "H" }.map(\.texFont), [head, head])
            XCTAssertEqual(logical.filter { $0.text == "A" || $0.text == "B" }.map(\.texFont), [body, body])
            XCTAssertEqual(logical.filter { $0.text == "1" || $0.text == "2" }.map(\.text), ["1", "2"])
            let first = try XCTUnwrap(reference.pages.first)
            let left: Int64 = 4_736_287 + 62 * 65_536
            let top: Int64 = 4_736_287 + (16 + 12 + 25) * 65_536
            for scale in [80, 137, 200] {
                func mm(_ sp: Int64) -> Double { Double(sp) / 65_536 * 25.4 / 72.27 * Double(scale) / 100 }
                func projected(_ sp: Int64) -> Int64 { Int64((Double(sp) * Double(scale) / 100).rounded()) }
                let margins = ReaderPageLayout.Margins(top: mm(top), right: mm(first.widthSP - left - 345 * 65_536),
                    bottom: mm(first.heightSP - top - 550 * 65_536), left: mm(left))
                let reader = ReaderPageLayout(paperWidthMM: mm(first.widthSP), paperHeightMM: mm(first.heightSP),
                                              marginsMM: margins, textScalePercent: scale)
                let actual = try compile(source, engineProfile: .pdfTeX, readerLayout: reader)
                XCTAssertEqual(actual.messages, reference.messages)
                XCTAssertEqual(actual.pages.map { $0.runs.count }, reference.pages.map { $0.runs.count })
                for (a, b) in zip(actual.pages.flatMap(\.runs), logical) {
                    XCTAssertEqual(a.text, b.text)
                    XCTAssertEqual(a.texFont, b.texFont)
                    XCTAssertEqual(a.texSlot, b.texSlot)
                    XCTAssertEqual(a.role, b.role)
                    XCTAssertEqual(a.source, b.source)
                    XCTAssertEqual(a.xSP, projected(b.xSP))
                    XCTAssertEqual(a.ySP, projected(b.ySP))
                    XCTAssertEqual(a.advanceSP, projected(b.advanceSP))
                    XCTAssertEqual(a.sizeSP, projected(b.sizeSP))
                }
            }
        }
    }

    func testDeclaredT1TimesPickupPreservesReaderAndAlteredDeclarationBoundaries() throws {
        let source = #"""
        \documentclass{article}\makeatletter
        \#(declaredTimes)
        \begin{document}
        \#(timesPickupObserver)
        \selectfont
        \let\pickup@font\oldpick \let\define@newfont\olddefine
        \noindent X\end{document}
        """#
        let reader = ReaderPageLayout(paperWidthMM: 210, paperHeightMM: 297,
                                      marginsMM: .init(top: 12, right: 12.5, bottom: 12, left: 12.5),
                                      textScalePercent: 117)
        XCTAssertThrowsError(try compile(source, readerLayout: reader)) {
            XCTAssertTrue(String(describing: $0).contains("Unsupported declared T1 Times pickup context"), "\($0)")
        }
        for declaration in [
            #"\DeclareFontShape{T1}{ptm}{m}{n}{<->ptmr7t}{}"#,
            #"\expandafter\def\csname T1+ptm\endcsname{\relax}"#
        ] {
            let altered = source.replacingOccurrences(of: #"\begin{document}"#, with: #"\begin{document}"# + declaration)
            for (profile, layout) in [(BarenEngineProfile.standard, nil), (.pdfTeX, Optional(reader))] {
                XCTAssertThrowsError(try compile(altered, engineProfile: profile, readerLayout: layout), declaration) {
                    XCTAssertTrue(String(describing: $0).contains("Unsupported declared T1 Times pickup context or declaration"), "\($0)")
                }
            }
        }
    }

    func testDeclaredT1CannotTreatAFontAcquiredByOutputAsAProvenMiss() throws {
        let source = #"""
        \documentclass{article}\pagestyle{empty}\makeatletter
        \#(declaredTimes)
        \newtoks\SavedRoutine\SavedRoutine=\output
        \output{\setbox8\hbox{\fontsize{9}{11}\selectfont F}\the\SavedRoutine}
        \begin{document}
        \noindent A\par\newpage
        \output\SavedRoutine
        \#(timesPickupObserver)
        \fontsize{9}{11}\selectfont
        \let\pickup@font\oldpick \let\define@newfont\olddefine
        \noindent B\par\end{document}
        """#
        // Original: native custom output loads 9pt and the later body
        // wrapper observes a hit. A measured face is not a proved selector.
        for (family, declarations) in [("Times", declaredTimes), ("Palatino", declaredPalatino)] {
            let input = source.replacingOccurrences(of: declaredTimes, with: declarations)
            for profile in [BarenEngineProfile.dvi, .pdfTeX] {
                XCTAssertThrowsError(try compile(input, engineProfile: profile)) {
                    XCTAssertTrue(String(describing: $0).contains("Unproven cached selector during declared T1 \(family) pickup"), "\($0)")
                }
            }
        }
    }

    func testPalatinoRetainsTheLiteralSelectorSpellingAcrossTheWrapper() throws {
        let source = #"""
        \documentclass{article}\pagestyle{empty}\makeatletter
        \#(declaredPalatino)
        \begin{document}
        {\fontsize{9}{11}\selectfont}
        \#(timesPickupObserver)
        \fontsize{9}{11}\def\f@size{9.0}\selectfont X
        \end{document}
        """#
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            XCTAssertThrowsError(try compile(source, engineProfile: profile)) {
                XCTAssertTrue(String(describing: $0).contains("Unproven cached selector during declared T1 Palatino pickup: T1/ppl/m/n/9.0"), "\($0)")
            }
        }
    }

    func testUprightSansPickupUsesTheDeclaredOpticalSizeAndCache() throws {
        // latex and pdflatex, ot1cmss.fd. The large bold face is a scaled
        // 10pt design. The 12pt medium face has its own design.
        for (series, outside, selected, dimensions, physical) in [
            ("", "cmr10", "cmss12", "508808/546132/0", "cmss12"),
            (#"\bfseries"#, "cmbx10", "cmssbx10 at 12.0pt", "576720/546133/0", "cmssbx10")
        ] {
            for warm in [false, true] {
                let select = #"\fontfamily{cmss}\fontsize{12}{22}\selectfont"#
                let source = #"""
                \documentclass{article}\pagestyle{empty}\makeatletter
                \begin{document}\#(series)
                \#(warm ? "{" + select + "}" : "")
                \#(timesPickupObserver)
                \setbox8=\vbox{\#(select)\hbox{A}}
                \let\pickup@font\oldpick \let\define@newfont\olddefine
                \typeout{TP:box=\number\wd8/\number\ht8/\number\dp8}
                \typeout{TP:outside=\fontname\font}
                \box8\end{document}
                """#
                let doc = try compile(source, engineProfile: .dvi)
                XCTAssertEqual(doc.messages.filter { $0.hasPrefix("TP:") }, [
                    "TP:pickup=\(warm ? 0 : 1)/\(outside)/\(selected)",
                    "TP:box=\(dimensions)", "TP:outside=\(outside)"
                ])
                let run = try XCTUnwrap(doc.pages.flatMap(\.runs).first { $0.texSlot == 65 })
                XCTAssertEqual(run.texFont, physical)
                XCTAssertEqual(run.sizeSP, 12 * 65536)
            }
        }
    }

    func testRomanItalicsUseTheLivePickupAndRestoreTheSavedShape() throws {
        let source = #"""
        \documentclass{article}\pagestyle{empty}\makeatletter
        \begin{document}
        \#(timesPickupObserver)
        \noindent{\fontsize{7}{12}\selectfont\itshape A\upshape B\fontshape{it}\selectfont C}\par
        \let\pickup@font\oldpick \let\define@newfont\olddefine
        \typeout{TP:outside=\fontname\font}
        \end{document}
        """#
        for engine in [BarenEngineProfile.dvi, .pdfTeX] {
            let doc = try compile(source, engineProfile: engine)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("TP:") }, [
                "TP:pickup=1/cmr10/cmr7", "TP:pickup=2/cmr7/cmti7",
                "TP:pickup=2/cmti7/cmr7", "TP:pickup=2/cmr7/cmti7", "TP:outside=cmr10"
            ])
            let runs = doc.pages.flatMap(\.runs)
            XCTAssertEqual(runs.map(\.texFont), ["cmti7", "cmr7", "cmti7"])
            XCTAssertTrue(runs.allSatisfy { $0.sizeSP == 458_752 })
        }
    }

    func testRomanItalicsRetainTheRequestedSizeAcrossMediumSeries() throws {
        let source = #"""
        \documentclass{article}\pagestyle{empty}\makeatletter
        \begin{document}
        \#(timesPickupObserver)
        {\fontsize{10.95}{12}\selectfont\itshape\mdseries A}
        \let\pickup@font\oldpick \let\define@newfont\olddefine
        \end{document}
        """#
        let doc = try compile(source, engineProfile: .dvi)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("TP:") }, [
            "TP:pickup=1/cmr10/cmr10 at 10.95pt", "TP:pickup=2/cmr10 at 10.95pt/cmti10 at 10.95pt",
            "TP:pickup=2/cmti10 at 10.95pt/cmti10 at 10.95pt"
        ])
        XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.texFont), ["cmti10"])
    }

    func testRomanItalicsCannotUseAChangedShapeOrCrossFamilies() throws {
        for (body, reason) in [
            (#"\expandafter\def\csname OT1/cmr/m/it\endcsname{<->cmti10}\itshape"#, "unverified roman italic pickup"),
            (#"\fontshape{it}\fontfamily{cmtt}\selectfont"#, "family after a deferred NFSS shape"),
            (#"\def\try@load@fontshape{}\fontfamily{cmtt}\fontshape{it}\fontfamily{cmr}\selectfont"#,
             "family after a deferred NFSS shape"),
            (#"\def\itdefault{sl}\itshape"#, "nonliteral NFSS shape default"),
            (#"\itshape\bfseries"#, "deferred series merge"),
            (#"\def\pickup@font{\oldpick\hyphenchar\font@name=-1\relax}\itshape"#, "Hyphenchar assignment")
        ] {
            let source = #"""
            \documentclass{article}\pagestyle{empty}\makeatletter
            \begin{document}
            \#(timesPickupObserver)
            \#(body)
            \let\pickup@font\oldpick \let\define@newfont\olddefine
            \noindent A\end{document}
            """#
            XCTAssertThrowsError(try compile(source, engineProfile: .dvi), body) { error in
                XCTAssertTrue(String(describing: error).contains(reason), "\(body) — \(error)")
            }
        }
    }

    func testBoldSansDeclarationRetainsItsSizeControlName() throws {
        // ot1cmss.fd v2.5n, lines 83-86. Both groups of sizes name cmssbx10.
        let doc = try compile(#"""
        \documentclass{article}\makeatletter
        \begin{document}
        \typeout{TP:\expandafter\meaning\csname OT1/cmss/bx/n\endcsname}
        X\end{document}
        """#)
        let expected = #"TP:macro:->\<5><6><7><8><9>cmssbx10<10><10.95><12><14.4><17.28><20.74><24.88>cmssbx10 "#
        XCTAssertTrue(doc.messages.contains(expected), "\(doc.messages)")
    }

    func testUprightSansPickupRejectsReplacedDeclarationAndForeignSelector() {
        for (change, size, reason) in [
            (#"\expandafter\def\csname OT1+cmss\endcsname{}"#, "12", "unverified sans serif pickup"),
            (#"\expandafter\def\csname OT1/cmss/m/n\endcsname{<->cmss10}"#, "12", "unverified sans serif pickup"),
            (#"\expandafter\let\csname OT1/cmss/m/n/12\endcsname\font"#, "12", "altered NFSS body acquisition"),
            (#"\font\q=cmss12 \hyphenchar\q=-1\relax"#, "12", "Hyphenchar assignment"),
            ("", "11", "Hyphenchar assignment")
        ] {
            let source = #"""
            \documentclass{article}\makeatletter
            \begin{document}
            \let\oldpick\pickup@font\def\pickup@font{\oldpick\relax}
            \#(change)
            \fontfamily{cmss}\fontsize{\#(size)}{15}\selectfont X\end{document}
            """#
            XCTAssertThrowsError(try compile(source, engineProfile: .pdfTeX), change) { error in
                XCTAssertTrue(String(describing: error).contains(reason), "\(change): \(error)")
            }
        }
    }

    func testPackedRomanSizesLoadOnceAndRestoreTheOuterFont() throws {
        // Stock latex, OT1/cmr/m/n at 17.28pt, cold and already loaded.
        for (preload, box, size) in [
            ("", #"\vbox{\fontsize{17.28}{22}\selectfont\hbox{A}}"#, "785152/773689/0"),
            ("", #"\vbox{\vtop{\fontsize{17.28}{22}\selectfont\hbox{Ag}}}"#, "1304519/773689/220273"),
            (#"{\fontsize{17.28}{22}\selectfont}"#, #"\vtop{\fontsize{17.28}{22}\selectfont\hbox{A}}"#, "785152/773689/0")
        ] {
            let source = #"""
            \documentclass{article}\pagestyle{empty}\makeatletter
            \begin{document}
            \#(preload)
            \#(timesPickupObserver)
            \setbox8=\#(box)
            \let\pickup@font\oldpick \let\define@newfont\olddefine
            \typeout{TP:box=\number\wd8/\number\ht8/\number\dp8}
            \typeout{TP:outside=\fontname\font}
            \noindent\copy8\box8\end{document}
            """#
            let doc = try compile(source, engineProfile: .dvi)
            let loads = preload.isEmpty ? 1 : 0
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("TP:") }, [
                "TP:pickup=\(loads)/cmr10/cmr17", "TP:box=\(size)", "TP:outside=cmr10"
            ])
            let glyphs = doc.pages.flatMap(\.runs).filter { $0.texSlot == 65 }
            XCTAssertEqual(glyphs.map(\.texFont), ["cmr17", "cmr17"])
            XCTAssertEqual(glyphs.map(\.sizeSP), [1132462, 1132462])
        }
    }

    func testPackedBoldRomanKeepsAnAlreadySelectedSeries() throws {
        let source = #"""
        \documentclass{article}\pagestyle{empty}\makeatletter
        \begin{document}\bfseries
        \#(timesPickupObserver)
        \setbox8=\vbox{\fontsize{17.28}{22}\selectfont\hbox{A}}
        \let\pickup@font\oldpick \let\define@newfont\olddefine
        \typeout{TP:box=\number\wd8/\number\ht8/\number\dp8}
        \typeout{TP:outside=\fontname\font}
        \noindent\box8\par\end{document}
        """#
        let doc = try compile(source, engineProfile: .dvi)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("TP:") }, [
            "TP:pickup=1/cmbx10/cmbx12 at 17.28pt", "TP:box=962069/776995/0", "TP:outside=cmbx10"
        ])
        // Moving the series declaration inside delays its initial selection.
        // The explicit second selection reuses the newly published size.
        let inner = source.replacingOccurrences(of: #"\begin{document}\bfseries"#, with: #"\begin{document}"#)
            .replacingOccurrences(of: #"{22}\selectfont"#, with: #"{22}\bfseries\selectfont"#)
        let changed = try compile(inner, engineProfile: .dvi)
        XCTAssertEqual(changed.messages.filter { $0.hasPrefix("TP:") }, [
            "TP:pickup=1/cmr10/cmbx12 at 17.28pt",
            "TP:pickup=1/cmbx12 at 17.28pt/cmbx12 at 17.28pt",
            "TP:box=962069/776995/0", "TP:outside=cmr10"
        ])
    }

    func testPackedSansSeriesIsMergedBeforePickupAndReusesMedium() throws {
        // Stock latex loads each of the three faces exactly once.
        let source = #"""
        \documentclass{article}\pagestyle{empty}\makeatletter
        \begin{document}
        \#(timesPickupObserver)
        \setbox8=\vbox{\fontsize{12}{22}\selectfont\fontfamily{cmss}\selectfont
          \bfseries\mdseries\hbox{A}}
        \let\pickup@font\oldpick \let\define@newfont\olddefine
        \typeout{TP:box=\number\wd8/\number\ht8/\number\dp8}
        \typeout{TP:outside=\fontname\font}
        \noindent\box8\par\end{document}
        """#
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            let doc = try compile(source, engineProfile: profile)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("TP:") }, [
                "TP:pickup=1/cmr10/cmr12", "TP:pickup=2/cmr12/cmss12",
                "TP:pickup=3/cmss12/cmssbx10 at 12.0pt", "TP:pickup=3/cmssbx10 at 12.0pt/cmss12",
                "TP:box=508808/546132/0", "TP:outside=cmr10"
            ])
        }
    }

    func testWrappedPickupChecksPendingSeriesOnlyWhenUsed() throws {
        func source(_ body: String) -> String {
            #"""
            \documentclass{article}\pagestyle{empty}\makeatletter
            \begin{document}
            \#(timesPickupObserver)
            \#(body)
            \let\pickup@font\oldpick \let\define@newfont\olddefine
            \par\end{document}
            """#
        }
        let discarded: [(String, [String])] = [
            (#"\fontseries{b}\typeout{TP:pending-\f@series}X"#, ["TP:pending-m"]),
            (#"{\fontseries{b}}X"#, []),
            (#"\def\late{b}\fontseries{\late}X"#, []),
            (#"\fontseries{b}\normalfont X"#, ["TP:pickup=0/cmr10/cmr10"])
        ]
        for (body, expected) in discarded {
            let doc = try compile(source(body), engineProfile: .dvi)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("TP:") }, expected, body)
        }
        XCTAssertThrowsError(try compile(source(#"\fontseries{b}\selectfont X"#), engineProfile: .dvi)) { error in
            XCTAssertTrue(String(describing: error).contains("deferred series merge"), "\(error)")
        }
        for changed in [
            #"\expandafter\let\csname OT1/cmss/bx/n\endcsname\relax"#,
            #"\expandafter\def\csname OT1+cmss\endcsname{}"#
        ] {
            let body = #"\vbox{\fontfamily{cmss}\selectfont\#(changed)\bfseries\hbox{X}}"#
            XCTAssertThrowsError(try compile(source(body), engineProfile: .dvi)) { error in
                XCTAssertTrue(String(describing: error).contains("baren@fontshapeloader"), "\(error)")
            }
        }
    }

    func testBodyFamilyHooksObservePendingSeriesBeforePhysicalSelection() throws {
        // latex and pdflatex both run the family hook with the old physical
        // font. The second (roman) switch reuses the previously loaded face.
        func trace(_ command: String, _ profile: BarenEngineProfile) throws -> [String] {
            let source = #"""
            \documentclass{article}\pagestyle{empty}\makeatletter
            \begin{document}
            \#(timesPickupObserver)
            \let\pre\prepare@family@series@update
            \def\prepare@family@series@update#1#2{\typeout{TP:prep-#1-#2-\f@family}\pre{#1}#2}
            \AddToHook{expand@font@defaults}{\typeout{TP:F-\rmdef@ult-\sfdef@ult-\f@series}}
            \AddToHook{sffamily}{\typeout{TP:SF-\f@family-\f@series-\target@series@value-\fontname\font}}
            \AddToHook{rmfamily}{\typeout{TP:RM-\f@family-\f@series-\target@series@value-\fontname\font}}
            \setbox8=\vbox{\fontsize{12}{22}\selectfont\sffamily\#(command)\hbox{A}}
            \let\prepare@family@series@update\pre
            \let\pickup@font\oldpick \let\define@newfont\olddefine
            \typeout{TP:D\number\wd8/\number\ht8/\number\dp8}
            \typeout{TP:out-\fontname\font}
            \box8\par\end{document}
            """#
            return try compile(source, engineProfile: profile).messages.filter { $0.hasPrefix("TP:") }
        }
        let prefix = [
            "TP:pickup=1/cmr10/cmr12", "TP:prep-sf-cmss-cmr", "TP:F-cmr-cmss-m",
            "TP:SF-cmss-m-m-cmr12", "TP:pickup=2/cmr12/cmss12"
        ]
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            XCTAssertEqual(try trace(#"\bfseries"#, profile), prefix + [
                "TP:F-cmr-cmss-m", "TP:pickup=3/cmss12/cmssbx10 at 12.0pt",
                "TP:D576720/546133/0", "TP:out-cmr10"
            ])
            XCTAssertEqual(try trace(#"\rmfamily"#, profile), prefix + [
                "TP:prep-rm-cmr-cmss", "TP:F-cmr-cmss-m", "TP:RM-cmr-m-m-cmss12",
                "TP:pickup=2/cmss12/cmr12", "TP:D577257/537395/0", "TP:out-cmr10"
            ])
        }
    }

    func testBodyFamilyRunsOnceAndCannotReplaceItsAdapter() throws {
        func source(_ prefix: String) -> String {
            #"""
            \documentclass{article}\pagestyle{empty}\makeatletter
            \begin{document}
            \#(timesPickupObserver)
            \AddToHook{sffamily}{\typeout{TP:sf-\f@family-\fontname\font}}
            \#(prefix)\sffamily A\par
            \let\pickup@font\oldpick \let\define@newfont\olddefine
            \end{document}
            """#
        }
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            let doc = try compile(source(""), engineProfile: profile)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("TP:") }, [
                "TP:sf-cmss-cmr10", "TP:pickup=1/cmr10/cmss10"
            ])
            XCTAssertThrowsError(try compile(source(#"\def\baren@body@sffamily{}"#), engineProfile: profile)) { error in
                XCTAssertTrue(String(describing: error).contains("unsupported: baren@body@sffamily"), "\(error)")
            }
        }
    }

    func testPackedRomanLoaderDoesNotReadAnUnprovedDeclaration() throws {
        for change in [
            #"\expandafter\let\csname OT1+cmr\endcsname\relax"#,
            #"\expandafter\def\csname OT1+cmr\endcsname{}"#,
            #"\expandafter\def\csname OT1/cmr/m/n\endcsname{<->cmr10}"#,
            #"\let\oldspl\split@name\def\split@name{\oldspl}"#,
            #"\expandafter\let\csname OT1/cmr/m/n\endcsname\relax"#
        ] {
            let source = #"""
            \documentclass{article}\pagestyle{empty}\makeatletter
            \begin{document}
            \#(timesPickupObserver)
            \#(change)
            \setbox8=\vbox{\fontsize{17.28}{22}\selectfont\hbox{A}}
            \box8\end{document}
            """#
            XCTAssertThrowsError(try compile(source, files: ["ot1cmr.fd": #"\bad"#])) { error in
                XCTAssertTrue(String(describing: error).contains("Unsupported material in a packed vbox"), "\(error)")
            }
        }
    }

    func testDeclaredT1TimesVboxRunsTheOriginalLoadedFamilyDefinition() throws {
        for (preload, box) in [
            ("", #"\vbox{\fontsize{17.28}{22}\selectfont\hbox{A}}"#),
            ("", #"\vbox{\vtop{\fontsize{17.28}{22}\selectfont\hbox{A}}}"#),
            (#"{\fontsize{17.28}{22}\selectfont}"#, #"\vbox{\fontsize{17.28}{22}\selectfont\hbox{A}}"#)
        ] {
            let source = #"""
            \documentclass{article}\pagestyle{empty}\makeatletter
            \#(declaredTimes)
            \begin{document}
            \#(preload)
            \#(timesPickupObserver)
            \setbox8=\#(box)
            \let\pickup@font\oldpick \let\define@newfont\olddefine
            \typeout{TP:box=\number\wd8/\number\ht8/\number\dp8}
            \typeout{TP:outside=\fontname\font}
            \box8\end{document}
            """#
            let doc = try compile(source, engineProfile: .dvi)
            let loads = preload.isEmpty ? 1 : 0
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("TP:") }, [
                "TP:pickup=\(loads)/ptmr8t/ptmr8t at 17.28pt",
                "TP:box=817634/767798/0",
                "TP:outside=ptmr8t"
            ])
            let glyph = try XCTUnwrap(doc.pages.flatMap(\.runs).first { $0.texSlot == 65 })
            XCTAssertEqual(glyph.texFont, "ptmr8t")
            XCTAssertEqual(glyph.sizeSP, 1132462)
            XCTAssertEqual(glyph.advanceSP, 817634)
        }
    }

    func testPackedVboxDoesNotRunUnprovenFaceLoaders() throws {
        for (preload, adjustment, box) in [
            ("", "", #"\vbox{\baren@fontshapeloader\hbox{A}}"#),
            ("", "", #"\vbox{\fontfamily{vbx}\try@load@fontshape\hbox{A}}"#),
            (#"{\fontsize{17.28}{22}\selectfont}"#,
             #"\let\observedpickup\pickup@font\def\pickup@font{\observedpickup\try@load@fontshape}"#,
             #"\vbox{\fontsize{17.28}{22}\selectfont\hbox{A}}"#),
            ("",
             #"\def\define@newfont{\begingroup\try@load@fontshape\endgroup\olddefine}"#,
             #"\vbox{\fontsize{17.28}{22}\selectfont\hbox{A}}"#)
        ] {
            let source = #"""
            \documentclass{article}\pagestyle{empty}\makeatletter
            \#(declaredTimes)
            \begin{document}
            \#(preload)
            \#(timesPickupObserver)
            \#(adjustment)
            \setbox8=\#(box)
            \let\pickup@font\oldpick \let\define@newfont\olddefine
            \box8\end{document}
            """#
            XCTAssertThrowsError(try compile(source, engineProfile: .dvi), box) {
                XCTAssertTrue(String(describing: $0).contains("Unsupported material in a packed vbox"), "\($0)")
            }
        }
    }

    private func packedTimesSource(_ body: String) -> String {
        #"""
        \documentclass{article}\pagestyle{empty}\makeatletter
        \#(declaredTimes)
        \begin{document}
        \#(timesPickupObserver)
        \#(body)
        \let\pickup@font\oldpick \let\define@newfont\olddefine
        \typeout{TP:finished}
        \noindent X\par\end{document}
        """#
    }

    func testPackedTimesMissPublishesTheSameSelectorOutsideTheUnshippedBox() throws {
        let source = packedTimesSource(#"""
        \setbox8=\vbox{\fontsize{17.28}{22}\selectfont\hbox{A}}
        \typeout{TP:box=\number\wd8/\number\ht8/\number\dp8/\fontname\font}
        {\fontsize{17.28}{22}\selectfont\hbox{B}}
        """#)
        let doc = try compile(source, engineProfile: .dvi)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("TP:") }, [
            "TP:pickup=1/ptmr8t/ptmr8t at 17.28pt", "TP:box=817634/767798/0/ptmr8t",
            "TP:pickup=1/ptmr8t/ptmr8t at 17.28pt", "TP:finished"
        ])
        XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.text).joined(), "BX")
    }

    func testPackedTimesRejectsAnUnprovedFamilyStateBeforeLoading() throws {
        for invalidation in [
            #"\expandafter\let\csname T1+ptm\endcsname\relax"#,
            #"\expandafter\def\csname T1+ptm\endcsname{\relax}"#
        ] {
            let source = packedTimesSource(#"""
            \nonstopmode
            \def\define@newfont{\#(invalidation)\typeout{TP:invalidated}\olddefine}
            \setbox8=\vbox{\fontsize{17.28}{22}\selectfont\hbox{A}}
            """#)
            let project = projectFiles(source, adding: ["t1ptm.fd": #"\typeout{TP:read-fd}\endinput"#])
            let job = EngineJob(project: try ProjectInputs(files: project), fontProfile: .computerModern,
                                engineProfile: .dvi)
            job.io.capture = PortableInputCapture()
            XCTAssertThrowsError(try job.run("main.tex")) {
                XCTAssertTrue(String(describing: $0).contains(#"Unsupported material in a packed vbox: \baren@fontshapeloader"#), "\($0)")
            }
            XCTAssertEqual(job.messages.filter { $0.hasPrefix("TP:") }, ["TP:invalidated"])
            XCTAssertNil(try XCTUnwrap(job.io.capture).files["t1ptm.fd"])
            XCTAssertFalse(job.done)
        }
    }

    func testPackedTimesKernelStopsSecondDefinitionAfterFirstCachePublication() throws {
        let source = packedTimesSource(#"""
        \let\observedpickup\pickup@font
        \def\define@newfont{\global\advance\loads by1\relax\typeout{TP:define=\the\loads}\olddefine}
        \def\pickup@font{\observedpickup\define@newfont}
        \setbox8=\vbox{\fontsize{17.28}{22}\selectfont\hbox{A}}
        """#)
        let job = EngineJob(project: try ProjectInputs(files: projectFiles(source)), fontProfile: .computerModern,
                            engineProfile: .dvi)
        XCTAssertThrowsError(try job.run("main.tex")) {
            XCTAssertTrue(String(describing: $0).contains(#"Unsupported material in a packed vbox: \baren@fontshapeloader"#), "\($0)")
        }
        XCTAssertEqual(job.messages.filter { $0.hasPrefix("TP:") }, [
            "TP:define=1", "TP:pickup=1/ptmr8t/ptmr8t at 17.28pt", "TP:define=2"
        ])
        guard case .textFont(let font)? = job.getMeaning(job.controlToken("T1/ptm/m/n/17.28")) else {
            return XCTFail("The first true definition must publish the exact selector before the second is refused")
        }
        XCTAssertEqual(font, FontInstance(name: "ptmr8t", size: 1132462))
    }

    func testPackedTimesRequiresOriginalLoaderAndNoLateAdjustment() throws {
        for adjustment in [
            // The original queues a request even when the resulting shape
            // would still be n. The native eager adapter must not hide it.
            #"\fontshape{n}"#,
            #"\def\try@load@fontshape{\baren@fontshapeloader}"#
        ] {
            let source = packedTimesSource(#"""
            \def\define@newfont{\#(adjustment)\immediate\write16{TP:definition-entered}\olddefine}
            \setbox8=\vbox{\fontsize{17.28}{22}\selectfont\hbox{A}}
            """#)
            let job = EngineJob(project: try ProjectInputs(files: projectFiles(source)),
                                fontProfile: .computerModern, engineProfile: .dvi)
            XCTAssertThrowsError(try job.run("main.tex"), adjustment) {
                XCTAssertTrue(String(describing: $0).contains(#"Unsupported material in a packed vbox: \baren@fontshapeloader"#), "\($0)")
            }
            XCTAssertEqual(job.messages.filter { $0.hasPrefix("TP:") }, ["TP:definition-entered"])
            XCTAssertFalse(job.done)
        }
    }

    private let declaredTimesSmallCaps = #"""
    \DeclareFontShape{T1}{ptm}{m}{sc}{<->ptmrc8t}{}
    \DeclareOldFontCommand{\sc}{\normalfont\scshape}{\@nomath\sc}
    \def\LARGE{\fontsize{17.28}{22}\selectfont}
    """#

    func testDeclaredT1TimesSmallCapsTitleRunsColdDefinitionThenWarmHits() throws {
        let source = #"""
        \documentclass{article}\pagestyle{empty}\makeatletter
        \#(declaredTimes)
        \#(declaredTimesSmallCaps)
        \begin{document}
        \#(timesPickupObserver)
        \setbox8=\vbox{\LARGE\sc\hbox{Aa ffi.}}
        \typeout{TP:title=\number\wd8/\number\ht8/\number\dp8}
        \box8
        \setbox8=\vbox{\LARGE\sc\hbox{Aa ffi.}}
        \typeout{TP:title=\number\wd8/\number\ht8/\number\dp8}
        \box8
        \let\pickup@font\oldpick \let\define@newfont\olddefine
        \typeout{TP:outside=\fontname\font}
        \end{document}
        """#
        let doc = try compile(source, engineProfile: .dvi)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("TP:") }, [
            "TP:pickup=1/ptmr8t/ptmr8t at 17.28pt",
            "TP:pickup=1/ptmr8t at 17.28pt/ptmr8t at 17.28pt",
            "TP:pickup=2/ptmr8t at 17.28pt/ptmrc8t at 17.28pt",
            "TP:title=3570627/762137/10182",
            "TP:pickup=2/ptmr8t/ptmr8t at 17.28pt",
            "TP:pickup=2/ptmr8t at 17.28pt/ptmr8t at 17.28pt",
            "TP:pickup=2/ptmr8t at 17.28pt/ptmrc8t at 17.28pt",
            "TP:title=3570627/762137/10182",
            "TP:outside=ptmr8t"
        ])
        let runs = doc.pages.flatMap(\.runs)
        XCTAssertEqual(runs.map(\.texFont), Array(repeating: "ptmrc8t", count: 8))
        XCTAssertEqual(runs.map(\.texSlot), [65, 97, 30, 46, 65, 97, 30, 46])
        XCTAssertEqual(runs.map(\.advanceSP), [874257, 710042, 1363475, 339738, 874257, 710042, 1363475, 339738])
    }

    func testItalicSmallCapsRetryUsesTheDeclaredUprightShapeAndWarnsEachTime() throws {
        for family in ["ppl", "ptm"] {
            let source = #"""
            \documentclass{article}\pagestyle{empty}\makeatletter
            \DeclareFontFamily{T1}{\#(family)}{}
            \DeclareFontShape{T1}{\#(family)}{m}{n}{<->\#(family)r8t}{}
            \DeclareFontShape{T1}{\#(family)}{m}{it}{<->\#(family)ri8t}{}
            \DeclareFontShape{T1}{\#(family)}{m}{sc}{<->\#(family)rc8t}{}
            \renewcommand{\encodingdefault}{T1}\renewcommand{\rmdefault}{\#(family)}
            \def\inspect{%
              \ifx\delayed@merge@font@shape\merge@font@shape@without@substitution\else\wrongshape\fi
              \ifx\delayed@merge@font@series\merge@font@series@without@substitution\else\wrongseries\fi
              \typeout{TP:\fontname\font/\f@shape/\f@shape@saved/\f@series@saved}}
            \begin{document}\itshape
            \textsc{\inspect A}{\scshape\inspect B}\typeout{TP:back=\fontname\font}
            \end{document}
            """#
            for profile in [BarenEngineProfile.dvi, .pdfTeX] {
                let doc = try compile(source, engineProfile: profile)
                let marker = "TP:\(family)rc8t/sc/it/m"
                XCTAssertEqual(doc.messages.filter { $0.hasPrefix("TP:") },
                               [marker, marker, "TP:back=\(family)ri8t"])
                let warnings = doc.messages.filter { $0.contains("LaTeX Font Warning: Font shape") }
                XCTAssertEqual(warnings.count, 2)
                for warning in warnings {
                    XCTAssertTrue(warning.contains("`T1/\(family)/m/scit' undefined"), warning)
                    XCTAssertTrue(warning.contains("using `T1/\(family)/m/sc' instead"), warning)
                }
                XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.texFont), ["\(family)rc8t", "\(family)rc8t"])
            }
            // amstext's dispatch checks the current math-choice flag.
            // The first choice warns. Subsequent branches consume all
            // four arguments without swallowing following font tokens.
            let wrapper = #"""
            \newif\iffirstchoice@ \let\m@gobble\@empty
            \expandafter\let\csname m@gobble4\endcsname\@gobblefour
            \toks@{\csname m@gobble\iffirstchoice@\else 4\fi\endcsname\protect}
            \edef\GenericWarning{\the\toks@\expandafter\noexpand\csname GenericWarning \endcsname}
            """#
            let wrapped = source.replacingOccurrences(of: #"\begin{document}\itshape"#,
                with: wrapper + #"\begin{document}\itshape\firstchoice@true"#)
                .replacingOccurrences(of: #"{\scshape\inspect B}"#, with: #"{\firstchoice@false\scshape\inspect B}"#)
            let reversed = wrapped.replacingOccurrences(of: #"\itshape\firstchoice@true"#,
                with: #"\itshape\firstchoice@false"#)
                .replacingOccurrences(of: #"\firstchoice@false\scshape"#, with: #"\firstchoice@true\scshape"#)
            for input in [wrapped, reversed] {
                let chosen = try compile(input)
                XCTAssertEqual(chosen.messages.filter { $0.contains("LaTeX Font Warning: Font shape") }.count, 1)
                XCTAssertEqual(chosen.pages.flatMap(\.runs).map(\.texFont), ["\(family)rc8t", "\(family)rc8t"])
            }
            let altered = wrapped.replacingOccurrences(of: #"\firstchoice@true"#,
                with: #"\firstchoice@true\def\m@gobble{bad}"#)
            XCTAssertThrowsError(try compile(altered)) {
                XCTAssertTrue(String(describing: $0).contains("italic small-caps substitution"), "\($0)")
            }
            let spread = source.replacingOccurrences(of: #"\itshape"#,
                with: #"\itshape\renewcommand\baselinestretch{1.2}"#)
            XCTAssertThrowsError(try compile(spread)) {
                XCTAssertTrue(String(describing: $0).contains("small-caps selection timing"), "\($0)")
            }
            for change in [
                #"\DeclareFontShape{T1}{\#(family)}{m}{scit}{<->\#(family)ri8t}{}"#,
                #"\DeclareFontShape{T1}{\#(family)}{m}{scsl}{<->\#(family)ri8t}{}"#,
                #"\expandafter\def\csname shape@it@sc\endcsname{{sc}{}}"#,
                #"\def\merge@font@shape@{\relax}"#,
                #"\def\@font@warning#1{}"#,
                #"\def\GenericWarning#1#2{}"#,
                #"\expandafter\def\csname GenericWarning \endcsname#1#2{}"#,
                #"\def\@font@shape@subst@warning{\relax}"#
            ] {
                let changed = source.replacingOccurrences(of: #"\begin{document}"#, with: change + #"\begin{document}"#)
                XCTAssertThrowsError(try compile(changed)) {
                    let reason = String(describing: $0)
                    XCTAssertTrue(reason.contains("italic small-caps substitution") ||
                                  reason.contains("redefined helper during NFSS body acquisition"), reason)
                }
            }
        }
    }

    func testPalatinoSmallCapsUsesItsOwnColdAndWarmTitleSelectors() throws {
        let source = #"""
        \documentclass{article}\pagestyle{empty}\makeatletter
        \#(declaredPalatino)
        \DeclareFontShape{T1}{ppl}{m}{sc}{<->pplrc8t}{}
        \DeclareOldFontCommand{\sc}{\normalfont\scshape}{\@nomath\sc}
        \begin{document}
        \#(timesPickupObserver)
        \def\once{\setbox8=\vbox{\fontsize{17.28}{22}\selectfont\sc\hbox{Aa ffi.}}
          \typeout{TP:title=\number\wd8/\number\ht8/\number\dp8}\box8}
        \once\once
        \let\pickup@font\oldpick \let\define@newfont\olddefine
        \typeout{TP:outside=\fontname\font}
        \end{document}
        """#
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            let doc = try compile(source, engineProfile: profile)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("TP:") }, [
                "TP:pickup=1/pplr8t/pplr8t at 17.28pt",
                "TP:pickup=1/pplr8t at 17.28pt/pplr8t at 17.28pt",
                "TP:pickup=2/pplr8t at 17.28pt/pplrc8t at 17.28pt",
                "TP:title=3688405/792716/1133",
                "TP:pickup=2/pplr8t/pplr8t at 17.28pt",
                "TP:pickup=2/pplr8t at 17.28pt/pplr8t at 17.28pt",
                "TP:pickup=2/pplr8t at 17.28pt/pplrc8t at 17.28pt",
                "TP:title=3688405/792716/1133", "TP:outside=pplr8t"
            ])
            XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.texFont), Array(repeating: "pplrc8t", count: 8))
        }
        for changed in [source.replacingOccurrences(of: "pplrc8t", with: "ptmrc8t"),
                        source.replacingOccurrences(of: #"\sc\hbox"#, with: #"\fontshape{sc}\selectfont\hbox"#)] {
            XCTAssertThrowsError(try compile(changed)) {
                XCTAssertTrue(String(describing: $0).contains("deferred font request"), "\($0)")
            }
        }
    }

    func testDeclaredT1SmallCapsOnlyWarmsStockSelectorKeys() throws {
        // Probe the global cache outside the local redirection. In pdfTeX a
        // redirected key leaves one load outstanding, never a warm hit.
        for (family, declaration) in [("ptm", declaredTimes), ("ppl", declaredPalatino)] {
            for sizeOnly in [false, true] {
                let initial = sizeOnly ? #"\scshape"# : ""
                let step = sizeOnly ? #"\LARGE"# : #"\scshape"#
                for redirect in [false, true] {
                    let localKey = redirect ? #"\def\curr@fontshape{T1/\#(family)/m/n}"# : ""
                    let source = #"""
                    \documentclass{article}\pagestyle{empty}\makeatletter
                    \#(declaration)
                    \#(declaredTimesSmallCaps.replacingOccurrences(of: "ptm", with: family))
                    \begin{document}
                    \#(initial){\#(localKey)\#(step)}
                    \newcount\loads\let\olddefine\define@newfont
                    \def\define@newfont{\global\advance\loads by1\relax\olddefine}
                    \#(step)\typeout{TP:counter=\the\loads}%
                    \hbox{A\ifnum\loads=1 C\else B\fi}
                    \let\define@newfont\olddefine
                    \end{document}
                    """#
                    if redirect {
                        XCTAssertThrowsError(try compile(source, engineProfile: .dvi)) { error in
                            XCTAssertTrue(String(describing: error).contains("unsupported: curr@fontshape"), "\(error)")
                        }
                    } else {
                        let doc = try compile(source, engineProfile: .dvi)
                        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("TP:") }, ["TP:counter=0"])
                        XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.texSlot), [65, 66])
                    }
                }
            }
        }
    }

    func testSmallCapsProofDoesNotFollowARewrittenFamilyField() {
        for (start, end, label) in [("ptm", "ppl", "Palatino"), ("ppl", "ptm", "Times")] {
            let source = #"""
            \documentclass{article}\pagestyle{empty}\makeatletter
            \#(declaredTimes)
            \#(declaredPalatino)
            \DeclareFontShape{T1}{ptm}{m}{sc}{<->ptmrc8t}{}
            \DeclareFontShape{T1}{ppl}{m}{sc}{<->pplrc8t}{}
            \renewcommand{\rmdefault}{\#(start)}
            \begin{document}\#(timesPickupObserver)
            \scshape\def\f@family{\#(end)}\selectfont X\end{document}
            """#
            XCTAssertThrowsError(try compile(source, engineProfile: .dvi)) {
                XCTAssertTrue(String(describing: $0).contains("Unsupported T1 \(label) small-caps"), "\($0)")
            }
        }
    }

    func testDeclaredT1TimesSmallCapsLegacyLoadProvesWarmSelector() throws {
        let source = #"""
        \documentclass{article}\pagestyle{empty}\makeatletter
        \#(declaredTimes)
        \#(declaredTimesSmallCaps)
        \begin{document}
        {\LARGE\scshape\typeout{TP:key=\expandafter\fontname\csname T1/ptm/m/sc/17.28\endcsname}}
        \#(timesPickupObserver)
        \setbox8=\vbox{\LARGE\scshape\hbox{A}}
        \let\pickup@font\oldpick \let\define@newfont\olddefine
        \box8\end{document}
        """#
        let doc = try compile(source)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("TP:") }, [
            "TP:key=ptmrc8t at 17.28pt", "TP:pickup=0/ptmr8t/ptmr8t at 17.28pt",
            "TP:pickup=0/ptmr8t at 17.28pt/ptmrc8t at 17.28pt"
        ])
    }

    func testTimesSmallCapsPickupKeepsItsOwnProtrusionCodes() throws {
        let source = #"""
        \documentclass{article}\pagestyle{empty}\makeatletter
        \#(declaredTimes)
        \#(declaredTimesSmallCaps)
        \begin{document}
        \#(timesPickupObserver)
        {\scshape\lpcode\font65=39\relax}
        \typeout{TP:text=\the\lpcode\font65}
        \scshape\typeout{TP:caps=\the\lpcode\font65}
        \let\pickup@font\oldpick \let\define@newfont\olddefine
        \noindent A\par
        \pdfprotrudechars=2 \noindent A\par
        \end{document}
        """#
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            let doc = try compile(source, engineProfile: profile)
            XCTAssertTrue(doc.messages.contains("TP:text=0"))
            XCTAssertTrue(doc.messages.contains("TP:caps=39"))
            let marks = doc.pages.flatMap(\.runs).filter { $0.role == "body" }
            XCTAssertEqual(marks.map(\.texFont), ["ptmrc8t", "ptmrc8t"])
            XCTAssertEqual(try XCTUnwrap(marks.first).xSP - XCTUnwrap(marks.last).xSP, 25559)
        }
    }

    func testDeclaredT1TimesSmallCapsDoesNotGeneralizeOtherRoutes() throws {
        for (setup, step, expected) in [
            ("", #"\bfseries"#, "changed NFSS pickup outside direct roman"),
            (#"\def\scdefault{it}"#, #"\scshape"#, "small-caps shape adjustment"),
            (#"\expandafter\def\csname shape@n@sc\endcsname{{it}{}}"#, #"\scshape"#, "small-caps shape adjustment"),
            (#"\DeclareFontShape{T1}{ptm}{m}{sc}{<->ptmb8t}{}"#, #"\scshape"#, "small-caps shape adjustment"),
            ("", #"\fontshape{sc}\selectfont"#, "small-caps shape adjustment")
        ] {
            let source = #"""
            \documentclass{article}\pagestyle{empty}\makeatletter
            \#(declaredTimes)
            \#(declaredTimesSmallCaps)
            \#(setup)
            \begin{document}
            \#(timesPickupObserver)
            \#(step)
            \let\pickup@font\oldpick \let\define@newfont\olddefine
            \noindent X\end{document}
            """#
            XCTAssertThrowsError(try compile(source), step) {
                XCTAssertTrue(String(describing: $0).contains(expected), "\(step): \($0)")
            }
        }
    }

    func testDeclaredT1TimesSmallCapsRetainsTheRealMergeBeforePickup() throws {
        let source = #"""
        \documentclass{article}\pagestyle{empty}\makeatletter
        \#(declaredTimes)
        \#(declaredTimesSmallCaps)
        \begin{document}
        \#(timesPickupObserver)
        \setbox8=\vbox{\let\observed\pickup@font
          \def\pickup@font{\observed
            \ifdefined\f@shape@saved
              \typeout{TP:saved=\f@shape@saved/\f@series@saved;live=\f@shape}%
            \else\typeout{TP:saved=absent}\fi
            \ifx\delayed@f@adjustment\@empty\typeout{TP:queue=empty}\else\typeout{TP:queue=active}\fi}
          \scshape\LARGE\scshape\hbox{Aa ffi.}}
        \let\pickup@font\oldpick \let\define@newfont\olddefine
        \box8\end{document}
        """#
        let doc = try compile(source, engineProfile: .dvi)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("TP:") }, [
            "TP:pickup=1/ptmr8t/ptmrc8t", "TP:saved=n/m;live=sc", "TP:queue=empty",
            "TP:pickup=2/ptmrc8t/ptmrc8t at 17.28pt", "TP:saved=n/m;live=sc", "TP:queue=empty",
            "TP:pickup=2/ptmrc8t at 17.28pt/ptmrc8t at 17.28pt", "TP:saved=sc/m;live=sc", "TP:queue=empty"
        ])
        XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.sizeSP), Array(repeating: 1132462, count: 4))
    }

    func testDeclaredT1TimesSmallCapsKeepsStockSpreadUpdate() throws {
        let source = #"""
        \documentclass{article}\pagestyle{empty}\makeatletter
        \#(declaredTimes)
        \#(declaredTimesSmallCaps)
        \begin{document}
        {\renewcommand\baselinestretch{1.1}\scshape A\typeout{TP:spread=\f@linespread/\the\baselineskip/\fontname\font}}
        \par Z\par\end{document}
        """#
        for profile in [BarenEngineProfile.dvi, .standard] {
            let doc = try compile(source, engineProfile: profile)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("TP:") }, ["TP:spread=1.1/13.20007pt/ptmrc8t"])
            let runs = doc.pages.flatMap(\.runs)
            XCTAssertEqual(runs.map(\.texFont), ["ptmrc8t", "ptmr8t"])
            XCTAssertEqual(runs.map(\.texSlot), [65, 90])
            XCTAssertEqual(runs.map(\.advanceSP), [505936, 400424])
        }
    }

    func testDeclaredT1TimesSmallCapsClearsForcedSeriesLocallyBeforeSelection() throws {
        for observer in ["", #"\let\saved\pickup@font\def\pickup@font{\if@forced@series\typeout{TP:early}\fi\saved}"#] {
            let source = #"""
            \documentclass{article}\pagestyle{empty}\makeatletter
            \#(declaredTimes)
            \#(declaredTimesSmallCaps)
            \begin{document}
            \@forced@seriestrue
            {\#(observer)\scshape
              \if@forced@series\typeout{TP:inside=1}\else\typeout{TP:inside=0}\fi
              \hbox{A\if@forced@series B\else C\fi}}
            \if@forced@series\typeout{TP:outside=1}\else\typeout{TP:outside=0}\fi
            \hbox{\if@forced@series X\else Y\fi}
            \end{document}
            """#
            let doc = try compile(source, engineProfile: .dvi)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("TP:") }, ["TP:inside=0", "TP:outside=1"])
            XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.texSlot), [65, 67, 88])
        }
    }

    func testDeclaredT1TimesSpreadCannotFallBackAcrossCallbacks() throws {
        for handler in [
            #"\let\saved\@defaultunits\def\@defaultunits{\typeout{TP:early=\f@shape}\saved}"#,
            #"\@forced@seriestrue"#,
            #"\let\saved\set@fontsize\def\set@fontsize{\typeout{TP:early=\f@shape}\saved}"#,
            #"\let\saved\pickup@font\def\pickup@font{\typeout{TP:pickup}\saved}"#,
            #"\let\saved\define@newfont\def\define@newfont{\typeout{TP:define}\saved}"#,
            #"\def\baselinestretch{\ifx\f@shape\shapedefault 1.2\else 1.1\fi}"#,
            #"\AddToHook{selectfont}{\typeout{TP:saved=\f@shape@saved}}"#
        ] {
            let source = #"""
            \documentclass{article}\pagestyle{empty}\makeatletter
            \#(declaredTimes)
            \#(declaredTimesSmallCaps)
            \begin{document}
            \def\baselinestretch{1.1}\#(handler)\scshape A\end{document}
            """#
            XCTAssertThrowsError(try compile(source), handler) {
                XCTAssertTrue(String(describing: $0).contains("Unsupported T1 Times small-caps selection timing"), "\(handler): \($0)")
            }
        }
    }

    func testDeclaredT1TimesSmallCapsRejectsAnObservableEarlyMerge() throws {
        for before in [
            #"\let\stockselect\selectfont\def\selectfont{\typeout{TP:early=\f@shape}\stockselect}"#,
            #"\let\selectfont\relax"#,
            #"\def\baselinestretch{1.1}\let\stocksize\set@fontsize\def\set@fontsize{\typeout{TP:early=\f@shape}\stocksize}"#,
            #"\let\stockmaybe\maybe@load@fontshape\def\maybe@load@fontshape{\typeout{TP:loader}\stockmaybe}"#,
            #"\def\delayed@f@adjustment{\typeout{TP:existing-adjustment}}"#
        ] {
            let source = #"""
            \documentclass{article}\pagestyle{empty}\makeatletter
            \#(declaredTimes)
            \#(declaredTimesSmallCaps)
            \begin{document}
            \#(timesPickupObserver)
            \setbox8=\vbox{\LARGE\#(before)\scshape\hbox{A}}
            \let\pickup@font\oldpick \let\define@newfont\olddefine
            \box8\end{document}
            """#
            XCTAssertThrowsError(try compile(source), before) {
                XCTAssertTrue(String(describing: $0).contains("Unsupported T1 Times small-caps selection timing"), "\(before): \($0)")
            }
        }
    }

    func testDeclaredT1TimesSmallCapsChecksTheRobustBackingBeforeMerging() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/nfss-pickup")
        for command in ["fontshape", "selectfont"] {
            let fixture = folder.appendingPathComponent("declared-times-smallcaps-hidden-" + command + ".tex")
            let witness = try String(contentsOf: fixture, encoding: .utf8)
            let unboxed = witness.replacingOccurrences(of: #"\setbox8=\vbox{"#, with: "{")
                .replacingOccurrences(of: #"\hbox{A\chosen}}\box8"#, with: #"\noindent A\chosen\par}"#)
            XCTAssertNotEqual(unboxed, witness)
            for source in [witness, unboxed] {
                for profile in [BarenEngineProfile.dvi, .standard] {
                    let job = EngineJob(project: try ProjectInputs(files: projectFiles(source)),
                                        fontProfile: .computerModern, engineProfile: profile)
                    XCTAssertThrowsError(try job.run("main.tex"), "\(command), \(profile)") {
                        XCTAssertEqual(($0 as? EngineDiagnostic)?.reason,
                                       "A redefined helper during NFSS body acquisition is unsupported: " + command + " ")
                    }
                    XCTAssertFalse(job.done)
                    XCTAssertTrue(job.messages.filter { $0.hasPrefix("TP:") }.isEmpty)
                    XCTAssertTrue(job.sameMeaning(job.controlToken("delayed@f@adjustment"), job.controlToken("@empty")))
                }
            }
        }
    }

    func testInsertionAcquiresAnUnseenSizeOnceAndRestoresTheSurroundingFont() throws {
        for (base, face) in [(declaredTimes, "ptmr8t"), (declaredPalatino, "pplr8t")] {
            for size in ["9", "17.28"] {
                let source = #"""
                \documentclass{article}\pagestyle{empty}\makeatletter
                \#(base)
                \begin{document}
                \#(timesPickupObserver)
                \def\once{\fontsize{\#(size)}{22}\selectfont\hbox{A}}
                \insert\footins{\once}
                \typeout{TP:post=\the\loads/\fontname\font}
                {\fontsize{\#(size)}{22}\selectfont\hbox{B}}
                \let\pickup@font\oldpick\let\define@newfont\olddefine
                \noindent X\par\end{document}
                """#
                for engine in [BarenEngineProfile.dvi, .pdfTeX] {
                    let doc = try compile(source, engineProfile: engine)
                    let pickup = "TP:pickup=1/\(face)/\(face) at " + (size == "9" ? "9.0" : size) + "pt"
                    XCTAssertEqual(doc.messages.filter { $0.hasPrefix("TP:") }, [pickup, "TP:post=1/" + face, pickup])
                    let runs = doc.pages.flatMap(\.runs)
                    XCTAssertEqual(runs.map(\.text), ["B", "X", "A"])
                    XCTAssertEqual(runs.first?.sizeSP, runs.last?.sizeSP)
                    XCTAssertEqual(runs.last?.texFont, face)
                }
            }
        }
    }

    func testInsertionCannotUseAFakeOrChangedDefinitionLoader() throws {
        for (code, diagnostic) in [
            (#"\baren@fontshapeloader"#, #"Unsupported material in a packed vbox: \baren@fontshapeloader"#),
            (#"\let\try@load@fontshape\relax\fontsize{17.28}{22}\selectfont\hbox{A}"#,
             "Unsupported declared T1 Times pickup context or declaration")
        ] {
            XCTAssertThrowsError(try compile(packedTimesSource(#"\insert\footins{"# + code + "}"), engineProfile: .dvi)) {
                XCTAssertTrue(String(describing: $0).contains(diagnostic), "\($0)")
            }
        }
    }

    func testPackedTimesRejectsAdjustmentAndMathBoxes() throws {
        for (body, diagnostic) in [
            (#"\noindent X\vadjust{\fontsize{17.28}{22}\selectfont\hbox{A}}Y\par"#, "Unsupported material in a packed vbox"),
            (#"\let\observedpickup\pickup@font\let\observeddefine\define@newfont\let\pickup@font\oldpick\let\define@newfont\olddefine $x+\vcenter{\let\pickup@font\observedpickup\let\define@newfont\observeddefine\fontsize{17.28}{22}\selectfont\hbox{A}}$"#,
             "Unsupported material in a packed vbox")
        ] {
            XCTAssertThrowsError(try compile(packedTimesSource(body), engineProfile: .dvi), body) {
                XCTAssertTrue(String(describing: $0).contains(diagnostic), "\($0)")
            }
        }
    }

    func testLegacyGlobalPickupObserverRejectsMathBeforeThePackedLoader() throws {
        let source = packedTimesSource(#"$x+\vbox{\fontsize{17.28}{22}\selectfont\hbox{A}}$"#)
        XCTAssertThrowsError(try compile(source, engineProfile: .dvi)) {
            XCTAssertTrue(String(describing: $0).contains("unsupported: pickup@font"), "\($0)")
        }
    }

    func testPackedTimesRejectsEagerFontRequestsFromLiveExtractor() throws {
        for request in [#"\fontshape{n}"#, #"\fontseries{m}"#] {
            for profile in [BarenEngineProfile.dvi, .standard] {
                let source = packedTimesSource(#"""
                \let\oldextract\extract@font
                \def\define@newfont{\global\advance\loads by1\relax
                  \def\extract@font{\immediate\write16{TP:post-loader}
                    \#(request)
                    \ifx\delayed@f@adjustment\@empty
                      \immediate\write16{TP:wrong-empty-queue}\else
                      \immediate\write16{TP:queued-request}\fi
                    \oldextract}
                  \olddefine}
                \setbox8=\vbox{\fontsize{17.28}{22}\selectfont\hbox{A}}
                """#)
                let job = EngineJob(project: try ProjectInputs(files: projectFiles(source)),
                                    fontProfile: .computerModern, engineProfile: profile)
                XCTAssertThrowsError(try job.run("main.tex"), "\(request), \(profile)") {
                    XCTAssertTrue(String(describing: $0).contains("A deferred font request inside a packed NFSS font definition is unsupported"), "\($0)")
                }
                XCTAssertEqual(job.messages.filter { $0.hasPrefix("TP:") }, ["TP:post-loader"])
                XCTAssertFalse(job.done)
            }
        }
    }

    func testPackedTimesRejectsDeferredRequestsAcrossTheDefinitionGroupBoundary() throws {
        for (setup, operation) in [
            ("", #"\endgroup\fontshape{it}\begingroup"#),
            ("", #"\endgroup\fontshape{n}\begingroup"#),
            ("", #"\endgroup\fontseries{m}\begingroup"#),
            (#"\def\latereq{\fontshape{n}\immediate\write16{TP:after-request}}"#, #"\aftergroup\latereq"#)
        ] {
            for profile in [BarenEngineProfile.dvi, .standard] {
                let source = packedTimesSource(#"""
                \#(setup)
                \let\oldextract\extract@font
                \def\define@newfont{%
                  \def\extract@font{\immediate\write16{TP:post-loader}
                    \#(operation)\oldextract}%
                  \olddefine}
                \setbox8=\vbox{\fontsize{17.28}{22}\selectfont\hbox{A}}\box8
                """#)
                let job = EngineJob(project: try ProjectInputs(files: projectFiles(source)),
                                    fontProfile: .computerModern, engineProfile: profile)
                XCTAssertThrowsError(try job.run("main.tex"), "\(operation), \(profile)") {
                    XCTAssertTrue(String(describing: $0).contains("A deferred font request inside a packed NFSS font definition is unsupported"), "\($0)")
                }
                XCTAssertEqual(job.messages.filter { $0.hasPrefix("TP:") }, ["TP:post-loader"])
                XCTAssertFalse(job.done)
            }
        }
    }

    func testPackedTimesLoaderRejectsEarlierEagerRequestsAcrossRestoredGroups() throws {
        let choose = #"\ifx\delayed@f@adjustment\@empty\gdef\chosen{B}\else\gdef\chosen{C}\fi"#
        let cold = #"\fontsize{17.28}{22}\selectfont\hbox{A\chosen}"#
        for (setup, body) in [
            ("", #"{\fontshape{n}\#(choose)}\#(cold)"#),
            ("", #"{\fontseries{m}\#(choose)}\#(cold)"#),
            ("", #"{\fontshape{n}\#(choose)}\vbox{\#(cold)}"#),
            ("", #"\setbox10=\vbox{{\fontseries{m}\#(choose)}}\#(cold)"#),
            (#"\def\later{{\fontshape{n}\#(choose)}}"#, #"{{\aftergroup\later}\vbox{\#(cold)}}"#),
            (#"\def\later{\fontseries{m}\#(choose)}"#, #"{\afterassignment\later\count7=8\relax}\#(cold)"#),
            ("", #"{\def\selectfont{\#(choose)}\itshape}\#(cold)"#),
            ("", #"{\def\selectfont{\#(choose)}\bfseries}\#(cold)"#)
        ] {
            for profile in [BarenEngineProfile.dvi, .standard] {
                let source = packedTimesSource(#"""
                \#(setup)
                \setbox8=\vbox{\#(body)}\box8
                """#)
                let job = EngineJob(project: try ProjectInputs(files: projectFiles(source)),
                                    fontProfile: .computerModern, engineProfile: profile)
                XCTAssertThrowsError(try job.run("main.tex"), "\(body), \(profile)") {
                    XCTAssertTrue(String(describing: $0).contains("An earlier eager font request in a packed NFSS box is unsupported"), "\($0)")
                }
                XCTAssertTrue(job.messages.filter { $0.hasPrefix("TP:") }.isEmpty)
                if case .textFont? = job.getMeaning(job.controlToken("T1/ptm/m/n/17.28")) {
                    XCTFail("The refused cold loader published a selector")
                }
                XCTAssertFalse(job.done)
            }
        }
    }

    func testPackedTimesColdLoaderRequiresAnEarlierNormalfontToBeStock() throws {
        let changed = #"{\def\@defaultfamilyhook{\gdef\chosen{C}}\normalfont}"#
        let cold = #"\fontsize{17.28}{22}\selectfont\hbox{A\chosen}"#
        for body in [
            #"\#(changed)\#(cold)"#,
            #"\#(changed)\vbox{\#(cold)}"#,
            #"\setbox10=\vbox{\#(changed)}\#(cold)"#,
            #"{\let\resetalias\normalfont\def\normalfont{}\resetalias}\#(cold)"#,
            #"{\AddToHookNext{normalfont}{\gdef\chosen{C}}\normalfont}\#(cold)"#
        ] {
            for profile in [BarenEngineProfile.dvi, .standard] {
                let source = packedTimesSource(#"""
                \gdef\chosen{B}
                \setbox8=\vbox{\#(body)}\box8
                """#)
                let job = EngineJob(project: try ProjectInputs(files: projectFiles(source)),
                                    fontProfile: .computerModern, engineProfile: profile)
                XCTAssertThrowsError(try job.run("main.tex"), "\(body), \(profile)") {
                    let diagnostic = $0 as? EngineDiagnostic
                    XCTAssertEqual(diagnostic?.reason, "An earlier eager font request in a packed NFSS box is unsupported")
                    XCTAssertEqual(diagnostic?.point.file, "main.tex")
                    XCTAssertTrue(diagnostic?.point.line == source.split(separator: "\n", omittingEmptySubsequences: false)
                        .firstIndex(where: { $0.hasPrefix(#"\setbox8"#) }).map { $0 + 1 })
                }
                XCTAssertEqual(job.messages.filter { $0.hasPrefix("TP:") }, ["TP:pickup=0/ptmr8t/ptmr8t"])
                if case .textFont? = job.getMeaning(job.controlToken("T1/ptm/m/n/17.28")) {
                    XCTFail("The refused cold loader published a selector")
                }
                XCTAssertFalse(job.done)
            }
        }
    }

    func testPackedTimesColdLoaderHasNoUnmodeledFamilyShorthand() throws {
        let cold = #"\fontsize{17.28}{22}\selectfont"#
        for command in ["rmfamily", "sffamily", "ttfamily"] {
            let stem = String(command.prefix(2))
            let request = #"""
            {\expandafter\def\csname \#(stem)default\endcsname{ptm}%
            \let\oldprepare\prepare@family@series@update
            \def\prepare@family@series@update#1#2{\gdef\chosen{C}\oldprepare{#1}#2}%
            \csname \#(command)\endcsname}
            """#
            for (setup, later, expected) in [
                (request, "", "An earlier eager font request in a packed NFSS box is unsupported"),
                ("", request, "An unmodeled font adapter inside a packed NFSS box is unsupported: " + command)
            ] {
                for profile in [BarenEngineProfile.dvi, .standard] {
                    let source = packedTimesSource(#"""
                    \gdef\chosen{B}
                    \setbox8=\vbox{\#(setup)\#(cold)\#(later)\hbox{A\chosen}}\box8
                    """#)
                    XCTAssertThrowsError(try compile(source, engineProfile: profile), "\(command), \(setup), \(profile)") {
                        XCTAssertEqual(($0 as? EngineDiagnostic)?.reason, expected)
                    }
                }
            }
        }
    }

    func testPackedTimesChecksRobustFontBackingMeanings() throws {
        let cold = #"\fontsize{17.28}{22}\selectfont"#
        for (command, arguments, invoke, lateReason) in [
            ("fontencoding", "#1", #"\normalfont"#, "A redefined helper during NFSS body acquisition is unsupported: fontencoding "),
            ("fontencoding", "#1", #"\fontencoding{T1}"#, nil),
            ("fontfamily", "#1", #"\fontfamily{ptm}"#, nil),
            ("fontsize", "#1#2", #"\fontsize{10}{12}"#, nil),
            ("selectfont", "", #"\selectfont"#, nil)
        ] {
            let unmodeled = #" {\expandafter\def\csname \#(command) \endcsname\#(arguments){\gdef\chosen{C}}\#(invoke)}"#
            for (early, late, expected) in [
                (unmodeled, "", "An earlier eager font request in a packed NFSS box is unsupported"),
                ("", unmodeled, lateReason ?? "An unmodeled font adapter inside a packed NFSS box is unsupported: " + command)
            ] {
                for profile in [BarenEngineProfile.dvi, .standard] {
                    let source = packedTimesSource(#"""
                    \gdef\chosen{B}
                    \setbox8=\vbox{\#(early)\#(cold)\#(late)\hbox{A\chosen}}\box8
                    """#)
                    XCTAssertThrowsError(try compile(source, engineProfile: profile), "\(command), \(invoke), \(early), \(profile)") {
                        XCTAssertEqual(($0 as? EngineDiagnostic)?.reason, expected)
                    }
                }
            }
        }
    }

    func testFamilyHooksStillRunWithoutNewColdAcquisition() throws {
        for command in ["rmfamily", "sffamily", "ttfamily"] {
            let stem = String(command.prefix(2))
            for profile in [BarenEngineProfile.dvi, .standard] {
                let source = #"""
                \documentclass{article}\pagestyle{empty}\makeatletter
                \#(declaredTimes)
                \begin{document}
                \setbox8=\vbox{\expandafter\def\csname \#(stem)default\endcsname{ptm}%
                  \expandafter\def\csname @\#(command)hook\endcsname{\gdef\chosen{D}}%
                  \AddToHookNext{\#(command)}{\gdef\chosen{C}}%
                  \csname \#(command)\endcsname\hbox{A\chosen}}
                \box8\noindent X\par
                \end{document}
                """#
                let doc = try compile(source, engineProfile: profile)
                XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.text).joined(), "ACX")
            }
        }
    }

    func testPackedTimesEarlierStockNormalfontRemainsSupported() throws {
        for profile in [BarenEngineProfile.dvi, .standard] {
            let doc = try compile(packedTimesSource(#"""
            \setbox8=\vbox{{\normalfont}\fontsize{17.28}{22}\selectfont\hbox{AB}}\box8
            """#), engineProfile: profile)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("TP:") }, [
                "TP:pickup=0/ptmr8t/ptmr8t", "TP:pickup=1/ptmr8t/ptmr8t at 17.28pt", "TP:finished"
            ])
            XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.text).joined(), "ABX")
        }
    }

    func testPackedTimesPriorGuardDoesNotMistakeGenuineDeferredRequestsForEagerFallback() throws {
        for profile in [BarenEngineProfile.dvi, .standard] {
            let doc = try compile(packedTimesSource(#"""
            \def\markparent{\immediate\write16{TP:parent-aftergroup}}
            \setbox8=\vbox{\aftergroup\markparent
              {\fontencoding{OT1}\fontfamily{cmtt}
                \let\stockloader\try@load@fontshape\def\try@load@fontshape{\stockloader}
                \fontseries{m}\fontshape{it}
                \ifx\delayed@f@adjustment\@empty\typeout{TP:empty}\else
                  \typeout{TP:deferred=\f@series/\f@shape}\fi}
              \vbox{\fontsize{17.28}{22}\selectfont\hbox{A}}}
            \box8
            """#), engineProfile: profile)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("TP:") }, [
                "TP:deferred=m/n", "TP:pickup=1/ptmr8t/ptmr8t at 17.28pt", "TP:parent-aftergroup", "TP:finished"
            ])
            XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.text).joined(), "AX")
        }
    }

    func testPackedTimesWarmSelectorDoesNotConsultEarlierEagerEvidence() throws {
        for profile in [BarenEngineProfile.dvi, .standard] {
            let source = #"""
            \documentclass{article}\pagestyle{empty}\makeatletter
            \#(declaredTimes)
            \begin{document}
            {\fontsize{17.28}{22}\selectfont}
            \#(timesPickupObserver)
            \setbox8=\vbox{{\fontshape{n}\fontseries{m}}\fontsize{17.28}{22}\selectfont\hbox{A}}\box8
            \let\pickup@font\oldpick \let\define@newfont\olddefine
            \end{document}
            """#
            let doc = try compile(source, engineProfile: profile)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("TP:") }, ["TP:pickup=0/ptmr8t/ptmr8t at 17.28pt"])
            XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.text).joined(), "A")
        }
    }

    func testPackedTimesRejectsEagerRequestsAfterPickupWhileTheUsingBoxIsOpen() throws {
        for profile in [BarenEngineProfile.dvi, .standard] {
            for (request, observedBox) in [
                (#"\fontshape{n}\fontseries{m}"#, #"\hbox{A\chosen}"#),
                (#"\let\pickup@font\oldpick\let\define@newfont\olddefine\fontshape{n}"#, #"\hbox{A\chosen}"#),
                ("", #"\vbox{\fontshape{n}\ifx\delayed@f@adjustment\@empty\def\chosen{B}\else\def\chosen{C}\fi\hbox{A\chosen}}"#)
            ] {
                let source = packedTimesSource(#"""
                \setbox8=\vbox{\fontsize{17.28}{22}\selectfont
                  \immediate\write16{TP:after-pickup}
                  \#(request)
                  \ifx\delayed@f@adjustment\@empty\def\chosen{B}\else\def\chosen{C}\fi
                  \#(observedBox)}
                \box8
                """#)
                let job = EngineJob(project: try ProjectInputs(files: projectFiles(source)),
                                    fontProfile: .computerModern, engineProfile: profile)
                XCTAssertThrowsError(try job.run("main.tex"), "\(request), \(profile)") {
                    XCTAssertTrue(String(describing: $0).contains("A deferred font request after pickup in the same packed NFSS box is unsupported"), "\($0)")
                }
                XCTAssertEqual(job.messages.filter { $0.hasPrefix("TP:") }, [
                    "TP:pickup=1/ptmr8t/ptmr8t at 17.28pt", "TP:after-pickup"
                ])
                XCTAssertFalse(job.done)
            }
        }
    }

    func testPackedTimesBoxGuardDoesNotEscapeToParentSiblingOrWarmBox() throws {
        for profile in [BarenEngineProfile.dvi, .standard] {
            let doc = try compile(packedTimesSource(#"""
            \def\innerdone{\immediate\write16{TP:inner-done}}
            \setbox8=\vbox{\setbox10=\vbox{\fontsize{17.28}{22}\selectfont
                \hbox{A}\normalfont\hbox{B}\begingroup\aftergroup\innerdone\endgroup}
              {\fontshape{n}}\box10
              \vbox{\fontsize{17.28}{22}\selectfont\fontshape{n}\hbox{C}}}
            \box8
            \setbox8=\vbox{\fontsize{17.28}{22}\selectfont\fontseries{m}\hbox{D}}
            \box8
            """#), engineProfile: profile)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("TP:") }, [
                "TP:pickup=1/ptmr8t/ptmr8t at 17.28pt",
                "TP:pickup=1/ptmr8t at 17.28pt/ptmr8t at 17.28pt",
                "TP:inner-done", "TP:pickup=1/ptmr8t/ptmr8t at 17.28pt",
                "TP:pickup=1/ptmr8t/ptmr8t at 17.28pt", "TP:finished"
            ])
            XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.text).joined(), "ABCDX")
        }
    }

    func testPackedTimesRejectsDeferredTokensAtItsOwnBoxBoundary() throws {
        for profile in [BarenEngineProfile.dvi, .standard] {
            for box in ["vbox", "vtop"] {
                let source = packedTimesSource(#"""
                \def\afterbox{\fontshape{n}
                  \ifx\delayed@f@adjustment\@empty\gdef\chosen{B}\else\gdef\chosen{C}\fi}
                \setbox8=\\#(box){\fontsize{17.28}{22}\selectfont\hbox{A}\aftergroup\afterbox}
                \noindent\chosen\par
                """#)
                let job = EngineJob(project: try ProjectInputs(files: projectFiles(source)),
                                    fontProfile: .computerModern, engineProfile: profile)
                XCTAssertThrowsError(try job.run("main.tex"), "\(box), \(profile)") {
                    XCTAssertTrue(String(describing: $0).contains("Aftergroup at the closing boundary of a packed NFSS box is unsupported"), "\($0)")
                }
                XCTAssertEqual(job.messages.filter { $0.hasPrefix("TP:") }, [
                    "TP:pickup=1/ptmr8t/ptmr8t at 17.28pt"
                ])
                XCTAssertNil(job.getMeaning(job.controlToken("chosen")))
                XCTAssertFalse(job.done)
            }
        }
    }

    func testPackedTimesDoesNotExemptAChangedOrHookMediatedNormalfont() throws {
        for setup in [
            #"\let\originalnormal\normalfont\def\normalfont{\originalnormal}"#,
            #"\AddToHookNext{normalfont}{\immediate\write16{TP:normalfont-hook}}"#
        ] {
            let source = packedTimesSource(#"""
            \setbox8=\vbox{\fontsize{17.28}{22}\selectfont\#(setup)\normalfont\hbox{A}}
            \box8
            """#)
            for profile in [BarenEngineProfile.dvi, .standard] {
                XCTAssertThrowsError(try compile(source, engineProfile: profile), setup) {
                    XCTAssertTrue(String(describing: $0).contains("A non-stock normalfont reset in a packed NFSS box is unsupported"), "\($0)")
                }
            }
        }
    }

    func testPackedTimesAllowsHarmlessAftergroupAndNestedGroupCallbacks() throws {
        for profile in [BarenEngineProfile.dvi, .standard] {
            let source = packedTimesSource(#"""
            \def\marker{\immediate\write16{TP:aftergroup}}
            \let\oldextract\extract@font
            \def\define@newfont{\global\advance\loads by1\relax
              \def\extract@font{%
                \begingroup\immediate\write16{TP:nested}\endgroup
                \aftergroup\marker\oldextract}%
              \olddefine}
            \setbox8=\vbox{\fontsize{17.28}{22}\selectfont\hbox{A}}
            \typeout{TP:box=\number\wd8/\number\ht8/\number\dp8}\box8
            {\fontsize{17.28}{22}\selectfont\hbox{B}}
            {\fontshape{n}}
            """#)
            let doc = try compile(source, engineProfile: profile)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("TP:") }, [
                "TP:nested", "TP:aftergroup", "TP:pickup=1/ptmr8t/ptmr8t at 17.28pt",
                "TP:box=817634/767798/0", "TP:pickup=1/ptmr8t/ptmr8t at 17.28pt", "TP:finished"
            ])
            XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.text).joined(), "ABX")
        }
    }

    func testPackedTimesKeepsLiveHooksAfterTheLoadedAlias() throws {
        for profile in [BarenEngineProfile.dvi, .standard] {
            let doc = try compile(packedTimesSource(#"""
            \let\oldextract\extract@font \let\oldexternal\get@external@font
            \def\define@newfont{\global\advance\loads by1\relax
              \def\extract@font{%
                \expandafter\def\csname T1+ptm\endcsname{\immediate\write16{TP:family-fired}}%
                \def\get@external@font{\oldexternal
                  \expandafter\def\csname T1/ptm/m/n\endcsname{\immediate\write16{TP:shape-fired}}}%
                \oldextract}
              \olddefine}
            \setbox8=\vbox{\fontsize{17.28}{22}\selectfont\hbox{A}}
            \box8
            {\fontsize{17.28}{22}\selectfont\hbox{B}}
            {\fontshape{n}}
            """#), engineProfile: profile)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("TP:") }, [
                "TP:family-fired", "TP:shape-fired",
                "TP:pickup=1/ptmr8t/ptmr8t at 17.28pt", "TP:pickup=1/ptmr8t/ptmr8t at 17.28pt", "TP:finished"
            ])
            XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.text).joined(), "ABX")
        }
    }

    func testPackedTimesTextVboxInsideMathUsesItsOwnScope() throws {
        let doc = try compile(packedTimesSource(#"""
        \let\observedpickup\pickup@font\let\observeddefine\define@newfont
        \let\pickup@font\oldpick\let\define@newfont\olddefine
        \noindent $x+\vbox{\let\pickup@font\observedpickup\let\define@newfont\observeddefine
          \fontsize{17.28}{22}\selectfont\hbox{A}}$\par
        """#), engineProfile: .dvi)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("TP:") }, [
            "TP:pickup=1/ptmr8t/ptmr8t at 17.28pt", "TP:finished"
        ])
        let glyph = try XCTUnwrap(doc.pages.flatMap(\.runs).first { $0.texFont == "ptmr8t" && $0.texSlot == 65 })
        XCTAssertEqual(glyph.advanceSP, 817634)
    }

    func testDeclaredTimesSmallCapsCannotSkipAnOuterControl() throws {
        for (name, body, observes) in [
            ("f@shape", "n", true), ("f@shape", "n", false), ("f@series", "m", true),
            ("f@encoding", "T1", true), ("f@family", "ptm", true),
            ("merge@font@shape", #"\relax"#, true), ("merge@font@series", #"\relax"#, true),
            ("delayed@merge@font@series", #"\relax"#, true),
            ("merge@font@series@without@substitution", #"\relax"#, true),
            ("f@baselineskip", "22pt", true), ("set@fontsize", "", true), ("baselinestretch", "1", true),
            ("scdefault", "sc", false), ("scdefault", "sc", true),
            ("delayed@merge@font@shape", "", false), ("delayed@merge@font@shape", "", true),
            ("merge@font@shape@without@substitution", "", false),
            ("merge@font@shape@without@substitution", "", true)
        ] {
            let source = #"""
            \documentclass{article}\pagestyle{empty}\makeatletter
            \#(declaredTimes)
            \#(declaredTimesSmallCaps)
            \begin{document}
            \#(observes ? timesPickupObserver : "")
            \setbox8=\vbox{\LARGE\outer\def\\#(name){\#(body)}\scshape\hbox{A}}
            \end{document}
            """#
            XCTAssertThrowsError(try compile(source), name) {
                XCTAssertTrue(String(describing: $0).contains("Outer control during T1 Times small-caps selection"), "\(name): \($0)")
            }
        }
    }

    func testDeclaredTimesSmallCapsSavedFieldsKeepTheirLongMeaning() throws {
        let source = #"""
        \documentclass{article}\pagestyle{empty}\makeatletter
        \#(declaredTimes)
        \#(declaredTimesSmallCaps)
        \begin{document}
        \#(timesPickupObserver)
        \setbox8=\vbox{\LARGE
          \long\def\f@shape{n}\long\def\beforeShape{n}
          \long\def\f@series{m}\long\def\beforeSeries{m}
          \let\observed\pickup@font
          \def\pickup@font{\observed
            \ifx\f@shape@saved\beforeShape\typeout{TP:shape-equal}\fi
            \ifx\f@series@saved\beforeSeries\typeout{TP:series-equal}\fi}
          \scshape\hbox{A}}
        \let\pickup@font\oldpick \let\define@newfont\olddefine
        \box8\end{document}
        """#
        let doc = try compile(source, engineProfile: .dvi)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("TP:") }, [
            "TP:pickup=1/ptmr8t/ptmr8t at 17.28pt",
            "TP:pickup=2/ptmr8t at 17.28pt/ptmrc8t at 17.28pt",
            "TP:shape-equal", "TP:series-equal"
        ])
    }

    func testTwoPartAppendRunsBeforeSelectionEvenForCacheHits() throws {
        try compare("01-append", expected: [
            "PU:expected=yes", "PU:pre=1/0/cmr10/cmr10/inner",
            "PU:pre=2/1/cmr10/cmr9/inner", "PU:post=cmr9/outer",
            "PU:pre=3/1/cmr9/cmr9/inner", "PU:pre=4/1/cmr10/cmr9/inner",
            "PU:end=4/1/cmr9/outer"
        ], font: "cmr9")
    }

    func testExplicitPickupLoadsWithoutSelectingAndRestoresOuterKey() throws {
        try compare("02-public", expected: [
            "PU:afterload=cmr10/cmr9", "PU:loaded=1/cmr10/cmr9",
            "PU:hit=1/cmr10/cmr9", "PU:outside=1/cmr10/cmr10"
        ], font: "cmr10")
    }

    func testSavedAliasesAndIndependentNewFontWrapper() throws {
        try compare("03-request", expected: [
            "PU:key=9/1/1/cmr10/cmr9", "PU:key=12/2/2/cmr9/cmr12",
            "PU:key=9/3/2/cmr9/cmr9", "PU:end=3/3/cmr8"
        ], font: "cmr12")
    }

    func testSelectionHookSeesNewPhysicalFontBeforeBaselineUpdate() throws {
        try compare("04-order", expected: [
            "PU:pickup=cmr10/cmr9/12.0pt", "PU:hook=cmr9/12.0pt", "PU:after=cmr9/11.0pt"
        ], font: "cmr9")
    }

    func testGlobalKeyChangeMaskedByAnEqualLocalDefinitionSurvivesSelection() throws {
        try compare("05-outer-key", expected: ["PU:outer=changed"], font: "cmr10")
    }

    func testDeferredBoldMergeStillRunsPickupAfterShapeCheck() throws {
        try compare("06-series", expected: [
            "PU:expectednew=yes", "PU:pick=bx/n/10/cmr10/cmbx10", "PU:end=1/2/cmbx10/12.0pt"
        ], font: "cmbx10")
    }

    func testGroupAcquisitionRetainsGlobalSelectorButNotPhysicalSelection() throws {
        try compare("07-group-reselect", expected: [
            "PU:pick=m/n/12/cmr10/cmr12", "PU:pick=m/n/12/cmr10/cmr12", "PU:end=2/1/cmr12/14.0pt"
        ], font: "cmr12")
    }

    func testManualPreloadCannotBePromotedToARecordedBodyCache() throws {
        // The original selects cmr9 without another load. A public call
        // outside selectfont has no tracked acquisition in this adapter.
        for pickup in ["", #"\let\original\pickup@font \def\pickup@font{\original\relax}"#] {
            let source = #"""
            \documentclass{article}\makeatletter\begin{document}
            \begingroup
            \expandafter\def\expandafter\font@name\expandafter{\csname OT1/cmr/m/n/9\endcsname}
            \pickup@font
            \endgroup
            \let\loader\try@load@fontshape
            \def\try@load@fontshape{\relax\loader}
            \#(pickup)
            \fontsize{9}{11}\selectfont
            X\end{document}
            """#
            XCTAssertThrowsError(try compile(source), pickup) {
                XCTAssertTrue(String(describing: $0).contains("redefined NFSS body font cache"), "\($0)")
            }
        }
    }

    func testBeginHookCanAppendAGroupedObserverBeforeAStockHit() throws {
        try compare("01-hook-hit", in: "nfss-begin-pickup", expected: [
            "PU:begin=cmr10/cmr10", "PU:body=cmr10/12.0pt"
        ], font: "cmr10")
    }

    func testBeginHookAcquiresOnceAndReusesTheSelectorOutsideItsGroup() throws {
        try compare("02-hook-miss", in: "nfss-begin-pickup", expected: [
            "PU:pickup=1/cmr10/cmr9/12.0pt", "PU:selected=cmr9/12.0pt", "PU:outside=cmr10/cmr9",
            "PU:pickup=1/cmr10/cmr9/12.0pt", "PU:body=1/cmr9/11.0pt"
        ], font: "cmr9")
    }

    func testBeginHookMayWrapOnlyTheDefinition() throws {
        try compare("03-hook-definition", in: "nfss-begin-pickup", expected: [
            "PU:cached=0/cmr10", "PU:loaded=1/cmr12", "PU:body=1/cmr12/14.0pt"
        ], font: "cmr12")
    }

    // Reference probes use the unmodified article class with pdfTeX in DVI mode.
    private func hookProbe(_ registration: String, afterBegin: String = "") -> String {
        #"""
        \documentclass{article}
        \makeatletter
        \def\wrap{\let\origpick\pickup@font
          \def\pickup@font{\origpick
            \typeout{PU:pickup=\fontname\font/\expandafter\fontname\font@name/\the\baselineskip}}}
        \def\restore{\let\pickup@font\origpick}
        \def\inside{\fontsize{9}{11}\selectfont
          \typeout{PU:inside=\fontname\font/\the\baselineskip}}
        \def\tailpick{\fontsize{9}{11}\selectfont}
        \#(registration)
        \begin{document}\#(afterBegin)
        \typeout{PU:body=\fontname\font/\the\baselineskip}
        \noindent X\end{document}
        """#
    }

    func testExecutingHookKeepsPickupThroughNestedBoxAndInputFrames() throws {
        for (step, body) in [
            (#"\setbox0=\hbox{\inside}"#, "cmr10/12.0pt"),
            (#"\sbox0{\inside}"#, "cmr10/12.0pt"),
            (#"\input{pu-child.cfg}"#, "cmr9/11.0pt"),
            (#"\InputIfFileExists{pu-child.cfg}{}{\typeout{PU:no}}"#, "cmr9/11.0pt")
        ] {
            let source = hookProbe(#"\AtBeginDocument{\wrap \#(step)\restore}"#)
            let doc = try compile(source, files: ["pu-child.cfg": "\\inside%\n"])
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PU:") }, [
                "PU:pickup=cmr10/cmr9/12.0pt", "PU:inside=cmr9/11.0pt", "PU:body=" + body
            ], step)
        }
    }

    func testMacroAtHookTailAndLateNamedHookCanSelectTheBodyFont() throws {
        // Next-use code runs after the regular contributions. The final
        // macro's expansion must still see an executing hook frame.
        for registration in [#"\AddToHook{begindocument}[zz]"#, #"\AddToHookNext{begindocument}"#,
                             #"\AddToHook{begindocument/end}[zz]"#] {
            let source = hookProbe(registration + #"{\wrap\tailpick}"#, afterBegin: #"\restore"#)
            let doc = try compile(source)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PU:") }, [
                "PU:pickup=cmr10/cmr9/12.0pt", "PU:body=cmr9/11.0pt"
            ], registration)
            XCTAssertEqual(doc.pages.flatMap(\.runs).first { $0.role == "body" }?.texFont, "cmr9")
        }
    }

    func testBeforeHookAndUnsupportedProfilesDoNotGainPickupAccess() throws {
        let before = hookProbe(#"\AddToHook{begindocument/before}[zz]{\wrap\selectfont\restore}"#)
        let ordinary = hookProbe(#"\AddToHook{begindocument}[zz]{\wrap\tailpick}"#, afterBegin: #"\restore"#)
        for (source, font, engine) in [
            (before, BarenFontProfile.computerModern, BarenEngineProfile.standard),
            (ordinary, .bundled, .standard), (ordinary, .computerModern, .upTeX),
            (ordinary, .computerModern, .pTeX)
        ] {
            XCTAssertThrowsError(try compile(source, fontProfile: font, engineProfile: engine)) {
                XCTAssertTrue(String(describing: $0).contains("changed NFSS pickup outside direct roman"),
                              "\(font), \(engine): \($0)")
            }
        }
    }

    func testWarmMathKeepsDirectSelectionSeparateFromNestedTextInBothContexts() throws {
        // The first formula initializes the families before installing the
        // wrapper. The math parser rejects direct selection; a nested text
        // hbox can select and must run the live callback exactly once.
        func probe(_ step: String, inHook: Bool) -> String {
            let action = #"\setbox0=\hbox{$ $\wrap$\#(step)$\restore}"#
            return inHook ? hookProbe(#"\AtBeginDocument{\#(action)}"#) : hookProbe("", afterBegin: action)
        }
        for inHook in [true, false] {
            XCTAssertThrowsError(try compile(probe(#"\selectfont"#, inHook: inHook))) {
                XCTAssertTrue(String(describing: $0).contains(#"Unsupported math command: \selectfont"#), "\($0)")
            }
            let doc = try compile(probe(#"\hbox{\selectfont}"#, inHook: inHook))
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PU:") }, [
                "PU:pickup=cmr10/cmr10/12.0pt", "PU:body=cmr10/12.0pt"
            ])
        }
    }

    func testNestedTextAfterMathSetupCannotInspectThePrivatePickupContinuation() throws {
        // The original futurelet sees font@name. The adapter must not expose
        // its private continuation in place of that token.
        for step in [#"\futurelet\peek\inspect"#, #"\@gobble"#] {
            let source = #"""
            \documentclass{article}\makeatletter
            \def\inspect{\ifx\peek\font@name\typeout{PU:key}\else\typeout{PU:other}\fi}
            \AtBeginDocument{\setbox0=\hbox{$ $\let\origpick\pickup@font
              \def\pickup@font{\origpick\#(step)}$\hbox{\selectfont}$}}
            \begin{document}X\end{document}
            """#
            XCTAssertThrowsError(try compile(source), step) {
                XCTAssertTrue(String(describing: $0).contains("Inspecting an NFSS body acquisition continuation"),
                              "\(step): \($0)")
            }
        }
    }

    func testScheduledBeginHookDoesNotAuthorizeEarlyFontInitialization() throws {
        let source = #"""
        \documentclass{article}\makeatletter
        \AtBeginDocument{\typeout{PU:hook}}
        \def\normalsize{\let\original\pickup@font
          \def\pickup@font{\original\relax}%
          \fontsize{10}{12}\selectfont
          \let\pickup@font\original}
        \begin{document}X\end{document}
        """#
        XCTAssertThrowsError(try compile(source)) {
            XCTAssertTrue(String(describing: $0).contains("changed NFSS pickup outside direct roman"), "\($0)")
        }
    }

    func testBeginHookDoesNotAuthorizeReentryOrInspection() throws {
        for (change, reason) in [
            (#"\selectfont"#, "Reentrant selectfont"),
            (#"\@gobble"#, "Inspecting an NFSS body acquisition continuation")
        ] {
            let source = #"""
            \documentclass{article}\makeatletter
            \AtBeginDocument{\let\original\pickup@font
              \def\pickup@font{\original\#(change)}%
              \selectfont
              \let\pickup@font\original}
            \begin{document}X\end{document}
            """#
            XCTAssertThrowsError(try compile(source), change) {
                XCTAssertTrue(String(describing: $0).contains(reason), "\(change): \($0)")
            }
        }
    }

    func testBeginHookDoesNotExtendPickupToUnmodeledContexts() throws {
        for (step, reason) in [
            (#"\ttfamily"#, "changed NFSS pickup outside direct roman"),
            (#"\selectfont $x$"#, "unsupported: pickup@font"),
            (#"\selectfont X\clearpage"#, "redefined pickup@font during standard page output")
        ] {
            let source = #"""
            \documentclass{article}\makeatletter
            \AtBeginDocument{\let\original\pickup@font
              \def\pickup@font{\original\relax}%
              \#(step)
              \let\pickup@font\original}
            \begin{document}X\end{document}
            """#
            XCTAssertThrowsError(try compile(source), step) {
                XCTAssertTrue(String(describing: $0).contains(reason), "\(step): \($0)")
            }
        }
    }

    func testPickupCannotReclaimAnOverwrittenSelector() throws {
        for size in ["9", "10"] {
            let source = #"""
            \documentclass{article}\makeatletter\begin{document}
            \let\original\pickup@font
            \def\pickup@font{\original
              \expandafter\let\expandafter\copied\font@name
              \global\expandafter\let\font@name\copied}
            \fontsize{\#(size)}{11}\selectfont
            \let\pickup@font\original
            X\end{document}
            """#
            XCTAssertThrowsError(try compile(source), size) {
                XCTAssertTrue(String(describing: $0).contains("redefined NFSS body font cache"), "\($0)")
            }
        }
    }

    func testOnlyTheUnchangedRomanHyphenCharacterIsAccepted() throws {
        let source = #"""
        \documentclass{article}\makeatletter\begin{document}
        \hyphenchar\font=-1\relax X\end{document}
        """#
        XCTAssertThrowsError(try compile(source)) {
            XCTAssertTrue(String(describing: $0).contains("Hyphenchar assignment outside bounded"), "\($0)")
        }
    }

    func testMathSetupExecutesGroupedExtensionsInFamilyAndSizeOrder() throws {
        let source = #"""
        \documentclass{article}\makeatletter
        \DeclareFontFamily{U}{msa}{}
        \DeclareFontShape{U}{msa}{m}{n}{<-6>msam5<6-8>msam7<8->msam10}{}
        \DeclareSymbolFont{AMSa}{U}{msa}{m}{n}
        \DeclareSymbolFont{AMSb}{U}{msb}{m}{n}
        \newcount\serial
        \begin{document}\noindent\fontsize{9}{15}\selectfont
        \let\original\pickup@font
        \g@addto@macro\pickup@font{\begingroup
          \global\advance\serial by1\relax
          \typeout{PU:\expandafter\string\font@name/\expandafter\fontname\font@name}%
        \endgroup}
        $x$ $y$
        \let\pickup@font\original
        \typeout{LAST:\the\serial/\expandafter\string\font@name}
        \end{document}
        """#
        let expected = [
            "OT1/cmr/m/n/9/cmr9", "OT1/cmr/m/n/6/cmr6", "OT1/cmr/m/n/5/cmr5",
            "OML/cmm/m/it/9/cmmi9", "OML/cmm/m/it/6/cmmi6", "OML/cmm/m/it/5/cmmi5",
            "OMS/cmsy/m/n/9/cmsy9", "OMS/cmsy/m/n/6/cmsy6", "OMS/cmsy/m/n/5/cmsy5",
            "OMX/cmex/m/n/9/cmex10", "OMX/cmex/m/n/6/cmex10", "OMX/cmex/m/n/5/cmex10",
            "U/msa/m/n/9/msam10 at 9.0pt", "U/msa/m/n/6/msam7 at 6.0pt", "U/msa/m/n/5/msam5",
            "U/msb/m/n/9/msbm10 at 9.0pt", "U/msb/m/n/6/msbm7 at 6.0pt", "U/msb/m/n/5/msbm5"
        ].map { "PU:" + $0 }
        for engine in [BarenEngineProfile.dvi, .pdfTeX] {
            let doc = try compile(source, engineProfile: engine)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PU:") }, expected)
            XCTAssertTrue(doc.messages.contains(#"LAST:18/\U/msb/m/n/5"#))
        }
    }

    func testMathPickupDoesNotMaskRedefinitionsOrLeakMaterial() {
        let changed = "unbalanced NFSS math callback"
        let input = "family input changed"
        for (change, reason) in [(#"X"#, "Material or unbalanced"), (#"\kern1pt"#, "Layout or delayed output"),
                                 (#"\glb@settings"#, "Recursive NFSS math pickup"),
                                 (#"\global\let\pickup@font\relax"#, changed),
                                 (#"\gdef\font@name{\relax}"#, changed), (#"\afterassignment\relax"#, changed),
                                 (#"\expandafter\global\expandafter\let\font@name\relax"#, changed),
                                 (#"\gdef\sf@size{7}"#, input),
                                 (#"\endgroup\def\sf@size{7}\begingroup"#, input),
                                 (#"\gdef\math@fonts{X}"#, input), (#"\gdef\extract@font{}"#, "unsupported: extract@font"),
                                 (#"\gdef\split@name{}"#, "unsupported: split@name"),
                                 (#"\expandafter\gdef\csname OML/cmm/m/it\endcsname{X}"#, input), (#"\gdef\textfont@name{X}"#, input)] {
            let source = #"""
            \documentclass{article}\makeatletter\begin{document}
            \noindent\fontsize{9}{11}\selectfont
            \let\original\pickup@font
            \g@addto@macro\pickup@font{\begingroup \#(change)\endgroup}
            $x$\let\pickup@font\original\end{document}
            """#
            XCTAssertThrowsError(try compile(source), change) {
                XCTAssertTrue(String(describing: $0).contains(reason), "\(change): \($0)")
            }
        }
        let replaced = #"""
        \documentclass{article}\makeatletter\begin{document}
        \expandafter\def\csname OML/cmm/m/it/10\endcsname{shadow}
        \let\original\pickup@font
        \g@addto@macro\pickup@font{\begingroup\typeout{PU:live}\endgroup}
        $x$\let\pickup@font\original\end{document}
        """#
        XCTAssertThrowsError(try compile(replaced)) {
            XCTAssertTrue(String(describing: $0).contains("altered math font selector"), String(describing: $0))
        }
    }

    func testColoredEmptyOverrideRunsBothLivePickupsBeforeTheFieldColorGroups() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        func run(_ package: String, _ engine: BarenEngineProfile, regular: Bool = false,
                 change: String = "") throws -> PageDocument {
            let source = #"""
            \documentclass{article}
            \usepackage{\#(package)}\makeatletter
            \newcount\serial
            \let\savedreset\reset@color
            \def\report#1{\typeout{PU:#1/\thepage/\the\serial/\f@size/\current@color}}
            \AddToHook{shipout/before}{\report{before}}
            \begin{document}\#(regular ? #"\pagestyle{empty}"# : #"\thispagestyle{empty}"#)
            \fontsize{9}{14}\selectfont
            \g@addto@macro\pickup@font{\begingroup\global\advance\serial by1\relax
              \report{\expandafter\fontname\font@name}\#(change)\endgroup}
            \noindent A\clearpage\report{end}
            \end{document}
            """#
            try source.write(to: root.appendingPathComponent("test.tex"), atomically: true, encoding: .utf8)
            return try Baren.compileProject(entry: "test.tex", root: root, maxPasses: 1,
                                            texmf: ReferenceTeX.current.distribution(), fontProfile: .computerModern,
                                            engineProfile: engine).document
        }
        for engine in [BarenEngineProfile.dvi, .pdfTeX] {
            for package in ["color", "xcolor"] {
                let ink = engine == .pdfTeX ? "0 g 0 G" : (package == "color" ? " Black" : "gray 0")
                let doc = try run(package, engine)
                let regular = try run(package, engine, regular: true)
                XCTAssertEqual(regular.messages.filter { $0.hasPrefix("PU:") }, doc.messages.filter { $0.hasPrefix("PU:") })
                let calls = ["PU:cmr9/1/1/9", "PU:cmr10/1/2/10", "PU:before/1/2/9", "PU:end/2/2/9"]
                XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PU:") }, calls.map { $0 + "/" + ink })
                XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.text), ["A"])
                XCTAssertEqual(doc.pages.first?.runs.first?.sizeSP, 589_824)
            }
            for change in [#"\gdef\reset@color{}"#, #"\gdef\color@hbox{}"#,
                           #"\endgroup\def\default@color{junk}\begingroup"#,
                           #"\endgroup\global\let\reset@color\relax\let\reset@color\savedreset\begingroup"#,
                           engine == .pdfTeX ? #"\gdef\default@color{1 g 1 G}"# : #"\gdef\default@color{gray 1}"#] {
                XCTAssertThrowsError(try run("color", engine, change: change)) {
                    XCTAssertTrue(String(describing: $0).contains("running color"), "\($0)")
                }
            }
            XCTAssertThrowsError(try run("xcolor", engine, change: #"\gdef\@oddhead{extra}"#)) {
                XCTAssertTrue(String(describing: $0).contains("running material"), "\($0)")
            }
        }
    }

    func testEmptyPageReusesDeclaredT1BodyAndNormalFacesThroughLivePickup() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        for (package, font) in [("times", "ptmr8t"), ("palatino", "pplr8t")] {
            let source = #"""
            \documentclass{article}
            \usepackage[T1]{fontenc}
            \usepackage{\#(package)}
            \usepackage{xcolor}\makeatletter
            \newcount\serial
            \def\report#1{\typeout{PU:#1/\thepage/\the\serial/\f@size}}
            \AddToHook{shipout/before}{\report{before}}
            \begin{document}
            \thispagestyle{empty}
            \fontsize{9}{14}\selectfont
            \g@addto@macro\pickup@font{\begingroup\global\advance\serial by1\relax
              \report{\expandafter\fontname\font@name}\endgroup}
            \noindent A\clearpage\report{end}
            \end{document}
            """#
            try source.write(to: root.appendingPathComponent("test.tex"), atomically: true, encoding: .utf8)
            for engine in [BarenEngineProfile.dvi, .pdfTeX] {
                let doc = try Baren.compileProject(entry: "test.tex", root: root, maxPasses: 1,
                                                   texmf: ReferenceTeX.current.distribution(), fontProfile: .computerModern,
                                                   engineProfile: engine).document
                XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PU:") }, [
                    "PU:\(font) at 9.0pt/1/1/9", "PU:\(font)/1/2/10", "PU:before/1/2/9", "PU:end/2/2/9"
                ])
                XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.text), ["A"])
                XCTAssertEqual(doc.pages.first?.runs.first?.sizeSP, 589_824)
                XCTAssertEqual(doc.pages.first?.runs.first?.texFont, font)
            }
            let family = package == "times" ? "ptm" : "ppl"
            for (change, reason) in [
                (#"\thispagestyle{plain}"#, "redefined pickup@font"),
                (#"\thispagestyle{empty}\renewcommand\familydefault{phv}"#, "font defaults"),
                (#"\thispagestyle{empty}\expandafter\let\csname T1/\#(family)/m/n/10\endcsname\relax"#, "NFSS font cache")
            ] {
                let changed = source.replacingOccurrences(of: #"\thispagestyle{empty}"#, with: change)
                try changed.write(to: root.appendingPathComponent("test.tex"), atomically: true, encoding: .utf8)
                XCTAssertThrowsError(try Baren.compileProject(entry: "test.tex", root: root, maxPasses: 1,
                    texmf: ReferenceTeX.current.distribution(), fontProfile: .computerModern, engineProfile: .dvi)) {
                    XCTAssertTrue(String(describing: $0).contains(reason), "\($0)")
                }
            }
        }
    }

    func testEmptyPageRunsBothLivePickupsBeforeShipoutAndRestoresBodySize() throws {
        let source = #"""
        \documentclass{article}\makeatletter\pagestyle{empty}
        \newcount\serial
        \def\report#1{\typeout{PU:#1/\thepage/\the\serial/\f@size}}
        \AddToHook{shipout/before}{\report{before}}
        \begin{document}\fontsize{9}{11}\selectfont
        \g@addto@macro\pickup@font{\begingroup\global\advance\serial by1\relax
          \report{\expandafter\fontname\font@name}\endgroup}
        \noindent A\clearpage\report{body}\noindent B\clearpage\report{end}
        \end{document}
        """#
        let expected = [
            "PU:cmr9/1/1/9", "PU:cmr10/1/2/10", "PU:before/1/2/9", "PU:body/2/2/9",
            "PU:cmr9/2/3/9", "PU:cmr10/2/4/10", "PU:before/2/4/9", "PU:end/3/4/9"
        ]
        let doc = try compile(source)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PU:") }, expected)
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["A", "B"])
        XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.sizeSP), [589_824, 589_824])
    }

    func testOutputPickupRejectsPaintAndPersistentChangesInTheReset() {
        for (change, reason) in [(#"X"#, "Text in standard output"), (#"\kern1pt"#, "Layout or delayed"),
                                 (#"\global\topskip=27pt"#, "persistent change"),
                                 (#"\gdef\@oddhead{X}"#, "Changed running material"),
                                 (#"\global\let\pickup@font\relax"#, "changed NFSS pickup"),
                                 (#"\gdef\f@family{cmss}"#, "Changing the request"),
                                 (#"\xdef\f@size{12}"#, "Changing the request")] {
            let source = #"""
            \documentclass{article}\makeatletter\pagestyle{empty}
            \begin{document}\noindent A\par
            \g@addto@macro\pickup@font{\begingroup \#(change)\endgroup}
            \clearpage\end{document}
            """#
            XCTAssertThrowsError(try compile(source), change) {
                XCTAssertTrue(String(describing: $0).contains(reason), "\(change): \($0)")
            }
        }
    }

    func testEmptyOverrideTakesEffectBeforeTheLiveFontReset() throws {
        let source = #"""
        \documentclass{article}\makeatletter\pagestyle{plain}
        \begin{document}\thispagestyle{empty}
        \g@addto@macro\pickup@font{\begingroup
          \typeout{PU:\ifx\@oddfoot\@empty empty\else plain\fi}\endgroup}
        \noindent A\end{document}
        """#
        let doc = try compile(source)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PU:") }, ["PU:empty", "PU:empty"])
        XCTAssertEqual(doc.pages.first?.runs.map(\.text), ["A"])
    }

    func testLocalMathTextSizeChangesBoxesAndRestoresTheOuterSelection() throws {
        let source = #"""
        \documentclass{article}\pagestyle{empty}\makeatletter
        \def\info{\typeout{F:\fontname\font/\f@size/\the\baselineskip/\fontname\textfont0}}
        \def\local#1{\begingroup\fontsize{9}{11}\selectfont\info#1\endgroup\info}
        \begin{document}
        \noindent A $x+\local{y+\hbox{T}}+z$ B.\par
        \end{document}
        """#
        for engine in [BarenEngineProfile.dvi, .pdfTeX] {
            let doc = try compile(source, engineProfile: engine)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("F:") },
                           ["F:cmr9/9/11.0pt/cmr10", "F:cmr10/10/12.0pt/cmr10"])
            let runs = doc.pages.flatMap(\.runs)
            XCTAssertEqual(runs.filter { $0.texFont == "cmr9" }.map(\.text), ["T"])
            XCTAssertEqual(runs.filter { $0.texFont == "cmmi10" }.map(\.text), ["x", "y", "z"])
            XCTAssertEqual(runs.last?.texFont, "cmr10")
        }
    }

    func testLocalMathTextSelectionRunsPickupAndSelectfontHook() throws {
        let source = #"""
        \documentclass{article}\pagestyle{empty}\makeatletter
        \begin{document}\noindent $x$\let\savedpickup\pickup@font
        \g@addto@macro\pickup@font{\begingroup
          \typeout{PU:\expandafter\fontname\font@name}\endgroup}%
        \AddToHookNext{selectfont}{\typeout{HOOK:\fontname\font/\the\baselineskip}}%
        $\begingroup\fontsize{9}{11}\selectfont\hbox{T}\endgroup$%
        \let\pickup@font\savedpickup
        \end{document}
        """#
        let doc = try compile(source, engineProfile: .pdfTeX)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PU:") || $0.hasPrefix("HOOK:") },
                       ["PU:cmr9", "HOOK:cmr9/12.0pt"])
        let changed = source.replacingOccurrences(of: #"\typeout{PU:\expandafter\fontname\font@name}"#,
                                                  with: #"\global\let\pickup@font\relax"#)
        let observed = changed.replacingOccurrences(of: #"\let\pickup@font\savedpickup"#,
            with: #"\ifx\pickup@font\relax\typeout{PU:changed}\fi\let\pickup@font\savedpickup"#)
        XCTAssertTrue(try compile(observed, engineProfile: .pdfTeX).messages.contains("PU:changed"))
        let rebound = changed.replacingOccurrences(of: #"\global\let\pickup@font\relax"#,
                                                   with: #"\gdef\font@name{X}"#)
        XCTAssertThrowsError(try compile(rebound, engineProfile: .pdfTeX)) {
            XCTAssertTrue(String(describing: $0).contains("Changing the font key"), "\($0)")
        }
    }

    func testTextDesignAndLineSpacingAfterALocalECSelection() throws {
        let source = #"""
        \documentclass{article}\pagestyle{empty}\makeatletter
        \#(ecRoman)
        \begin{document}
        \noindent A\par
        \noindent B $\begingroup\fontsize{9}{11}\selectfont\hbox{T}\endgroup$ C\par
        \noindent D\par
        \end{document}
        """#
        let grouped = source.replacingOccurrences(of: #"\begingroup"#, with: "{")
                            .replacingOccurrences(of: #"\endgroup"#, with: "}")
        for engine in [BarenEngineProfile.dvi, .pdfTeX] {
            let doc = try compile(source, engineProfile: engine)
            let runs = doc.pages.flatMap(\.runs)
            XCTAssertEqual(runs.map(\.texFont), ["ecrm1000", "ecrm1000", "ecrm0900", "ecrm1000", "ecrm1000"])
            let baseline = runs.filter { ["A", "B", "D"].contains($0.text) }.map(\.ySP)
            XCTAssertEqual(zip(baseline.dropFirst(), baseline).map { $0 - $1 }, [786432, 786432])
            XCTAssertThrowsError(try compile(grouped, engineProfile: engine)) {
                XCTAssertTrue(String(describing: $0).contains("Unsupported math command"), "\($0)")
            }
        }
    }

    func testMathSetupDoesNotSkipChangedPickup() throws {
        let source = #"""
        \documentclass{article}\makeatletter\begin{document}
        \let\original\pickup@font
        \def\pickup@font{\original\typeout{PU:math}}
        $x$
        \let\pickup@font\original
        \end{document}
        """#
        XCTAssertThrowsError(try compile(source)) {
            XCTAssertTrue(String(describing: $0).contains("unsupported: pickup@font"), "\($0)")
        }
    }

    func testUnpublishedMathSelectorsCannotTriggerANewBodyDefinition() throws {
        // With the stock article class the first formula defines both
        // roman selectors globally. The original retains M, not N.
        let optical = #"\DeclareMathSizes{10}{10}{7.5}{5}"#
        for (size, declaration) in [("7", ""), ("5", ""), ("7.5", optical), ("7", optical)] {
            let source = #"""
            \documentclass{article}\makeatletter
            \#(declaration)
            \begin{document}
            \noindent $x^2$%
            \gdef\marker{M}\let\orignew\define@newfont
            \def\define@newfont{\gdef\marker{N}\orignew}%
            {\fontsize{\#(size)}{9}\selectfont X}%
            \let\define@newfont\orignew
            \marker\end{document}
            """#
            XCTAssertThrowsError(try compile(source), size) {
                XCTAssertTrue(String(describing: $0).contains("unpublished math selector: OT1/cmr/m/n/" + size), "\($0)")
            }
        }
    }

    func testBBMPickupBeforeBoldUsesFamilyNumbersButReplaysInProgramOrder() throws {
        let source = #"""
        \documentclass{article}\pagestyle{empty}\makeatletter
        \DeclareMathAlphabet{\mathbbm}{U}{bbm}{m}{n}
        \DeclareSymbolFont{AMSa}{U}{msa}{m}{n}
        \DeclareSymbolFont{AMSb}{U}{msb}{m}{n}
        \begin{document}\noindent $x^2$\let\original\pickup@font
        \g@addto@macro\pickup@font{\begingroup
          \typeout{PU:\expandafter\fontname\font@name/\the\c@mv@normal}\endgroup}%
        $\mathbbm{1}\mathbf{X}$ {\boldmath $z$} $\mathbf{Y}\mathbbm{N}$%
        \let\pickup@font\original
        \end{document}
        """#
        for engine in [BarenEngineProfile.dvi, .pdfTeX] {
            let doc = try compile(source, engineProfile: engine)
            let names = doc.messages.filter { $0.hasPrefix("PU:") }.map { String($0.dropFirst(3)) }
            XCTAssertEqual(names.count, 48)
            XCTAssertEqual(Array(names.prefix(6)), ["bbm10/6", "bbm7/6", "bbm5/6", "cmbx10/7", "cmbx7/7", "cmbx5/7"])
            XCTAssertEqual(Array(names.suffix(12)), [
                "cmbx10/8", "cmbx7/8", "cmbx5/8", "bbm10/8", "bbm7/8", "bbm5/8",
                "msam10/8", "msam7/8", "msam5/8", "msbm10/8", "msbm7/8", "msbm5/8"
            ])
            XCTAssertEqual(doc.pages.flatMap(\.runs).filter { $0.texFont == "bbm10" }.map(\.text), ["1", "N"])
        }
    }

    func testBBMRechecksTheFamilyOnReturnToNormalWithoutAMS() throws {
        let source = #"""
        \documentclass{article}\pagestyle{empty}\makeatletter
        \DeclareMathAlphabet{\mathbbm}{U}{bbm}{m}{n}
        \begin{document}\noindent $x^2$\let\original\pickup@font
        \g@addto@macro\pickup@font{\begingroup\typeout{PU:\expandafter\fontname\font@name}\endgroup}%
        $\mathbbm{1}$ {\boldmath $z$} $\mathbbm{Y}$%
        \let\pickup@font\original
        \typeout{LAST:\fontname\textfont4/\the\c@mv@normal}
        \end{document}
        """#
        let changed = source.replacingOccurrences(of: #"{\boldmath"#,
            with: #"\expandafter\gdef\csname U+bbm\endcsname{X}{\boldmath"#)
        for engine in [BarenEngineProfile.dvi, .pdfTeX] {
            let doc = try compile(source, engineProfile: engine)
            XCTAssertEqual(doc.messages.last, "LAST:bbm10/5")
            XCTAssertEqual(Array(doc.messages.suffix(4).prefix(3)), ["PU:bbm10", "PU:bbm7", "PU:bbm5"])
            XCTAssertThrowsError(try compile(changed, engineProfile: engine)) {
                XCTAssertTrue(String(describing: $0).contains("Changed math alphabet declaration"), "\($0)")
            }
        }
    }

    func testBBMPickupRejectsReplacedFacesAndChangedFamilyInputs() throws {
        let source = #"""
        \documentclass{article}\pagestyle{empty}\makeatletter
        \DeclareMathAlphabet{\mathbbm}{U}{bbm}{m}{n}
        \begin{document}\noindent $x^2$\let\original\pickup@font
        \g@addto@macro\pickup@font{\begingroup\typeout{PU:here}\endgroup}%
        $\mathbbm{1}$\let\pickup@font\original
        \end{document}
        """#
        for (input, reason) in [
            (source.replacingOccurrences(of: "{bbm}{m}{n}", with: "{bbm}{bx}{n}"), "Unsupported alphabet"),
            (source.replacingOccurrences(of: #"\begin{document}"#,
                with: #"\DeclareFontFamily{U}{bbm}{\relax}\begin{document}"#), "Changed math alphabet declaration"),
            (source.replacingOccurrences(of: #"\typeout{PU:here}"#,
                with: #"\expandafter\gdef\csname U/bbm/m/n\endcsname{X}"#), "family input changed")
        ] {
            XCTAssertThrowsError(try compile(input)) { XCTAssertTrue(String(describing: $0).contains(reason), "\($0)") }
        }
    }

    func testMathSizeLookupLeavesTheCurrentTextFontVisibleToPickup() throws {
        let source = #"""
        \documentclass{article}\pagestyle{empty}\makeatletter
        \font\largeface=cmr10 at 12pt \font\smallface=cmr10 at 8pt
        \newcount\picks
        \begin{document}\noindent $x^2$\let\original\pickup@font
        \g@addto@macro\pickup@font{\begingroup
          \ifnum\fontdimen6\font>700000 \global\advance\picks1\relax\fi
          \typeout{PU:\fontname\font/\number\fontdimen6\font/\expandafter\fontname\font@name}\endgroup}%
        {\largeface{\boldmath $x$} $y$}%
        {\smallface{\boldmath $x$} $y$}%
        \let\pickup@font\original
        \typeout{END:\the\picks/\fontname\font/\f@size}
        \end{document}
        """#
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            let doc = try compile(source, engineProfile: profile)
            let trace = doc.messages.filter { $0.hasPrefix("PU:") }
            XCTAssertEqual(trace.count, 48)
            XCTAssertTrue(trace.prefix(24).allSatisfy { $0.hasPrefix("PU:cmr10 at 12.0pt/786434/") })
            XCTAssertTrue(trace.suffix(24).allSatisfy { $0.hasPrefix("PU:cmr10 at 8.0pt/524289/") })
            XCTAssertEqual(trace.first, "PU:cmr10 at 12.0pt/786434/cmbx10")
            XCTAssertEqual(trace.last, "PU:cmr10 at 8.0pt/524289/cmex10")
            XCTAssertTrue(doc.messages.contains("END:24/cmr10/10"))
            let runs = doc.pages.flatMap(\.runs)
            XCTAssertEqual(runs.map(\.texFont), ["cmmi10", "cmr7", "cmmib10", "cmmi10", "cmmib10", "cmmi10"])
            XCTAssertEqual(runs.map(\.sizeSP), [655360, 458752, 655360, 655360, 655360, 655360])
        }
    }

    func testUnselectedTextSizeStillChoosesTheNewMathRegisters() throws {
        let source = #"""
        \documentclass{article}\pagestyle{empty}\makeatletter
        \begin{document}\noindent $x^2$\let\original\pickup@font
        \g@addto@macro\pickup@font{\begingroup
          \typeout{PU:\fontname\font/\number\fontdimen6\font/\f@size/\expandafter\fontname\font@name}\endgroup}%
        {\fontsize{12}{14}$y$}%
        \let\pickup@font\original
        \end{document}
        """#
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            let doc = try compile(source, engineProfile: profile)
            let trace = doc.messages.filter { $0.hasPrefix("PU:") }
            XCTAssertEqual(trace.count, 12)
            XCTAssertTrue(trace.allSatisfy { $0.hasPrefix("PU:cmr10/655361/12/") })
            XCTAssertEqual(trace.prefix(3), ["PU:cmr10/655361/12/cmr12",
                                            "PU:cmr10/655361/12/cmr8", "PU:cmr10/655361/12/cmr6"])
            let runs = doc.pages.flatMap(\.runs)
            XCTAssertEqual(runs.map(\.texFont), ["cmmi10", "cmr7", "cmmi12"])
            XCTAssertEqual(runs.map(\.sizeSP), [655360, 458752, 786432])
        }
    }

    func testVersionSwitchKeepsTheOriginalProgramOrderForAnAllocatedAlphabet() throws {
        let source = #"""
        \documentclass{article}\pagestyle{empty}\makeatletter
        \newcount\picks
        \begin{document}\noindent $x^2$\let\original\pickup@font
        \g@addto@macro\pickup@font{\begingroup\global\advance\picks1\relax
          \typeout{PU:\expandafter\fontname\font@name}\endgroup}%
        $\mathbf{X}$ {\boldmath $z$} $\mathbf{Y}$%
        \let\pickup@font\original
        \typeout{LAST:\the\picks/\the\c@mv@normal/\the\c@mv@bold}
        \end{document}
        """#
        let extra = #"""
        \DeclareFontFamily{U}{msa}{}
        \DeclareFontShape{U}{msa}{m}{n}{<-6>msam5<6-8>msam7<8->msam10}{}
        \DeclareSymbolFont{AMSa}{U}{msa}{m}{n}
        \DeclareSymbolFont{AMSb}{U}{msb}{m}{n}
        """#
        let bold = ["cmbx10", "cmbx7", "cmbx5"]
        let symbols = ["cmmib10", "cmmib7", "cmmib5", "cmbsy10", "cmbsy7", "cmbsy5"]
        let normal = ["cmr10", "cmr7", "cmr5", "cmmi10", "cmmi7", "cmmi5", "cmsy10", "cmsy7", "cmsy5"]
        let large = Array(repeating: "cmex10", count: 3)
        let ams = ["msam10", "msam7", "msam5", "msbm10", "msbm7", "msbm5"]
        for engine in [BarenEngineProfile.dvi, .pdfTeX] {
            for additional in [false, true] {
                let input = additional ? source.replacingOccurrences(of: #"\begin{document}"#,
                                                                      with: extra + #"\begin{document}"#) : source
                let doc = try compile(input, engineProfile: engine)
                var expected = bold + bold + symbols + large
                if additional { expected += ams }
                expected += normal + large + bold
                if additional { expected += ams }
                XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PU:") }, expected.map { "PU:" + $0 })
                XCTAssertTrue(doc.messages.contains(additional ? "LAST:42/7/6" : "LAST:30/5/4"))
                XCTAssertEqual(doc.pages.flatMap(\.runs).filter { ["X", "z", "Y"].contains($0.text) }.map(\.texFont),
                               ["cmbx10", "cmmib10", "cmbx10"])
            }
        }
    }

    func testEulerSymbolPickupSwitchesWeightAndRestoresItsPosition() throws {
        let source = #"""
        \documentclass{article}\pagestyle{empty}\makeatletter
        \DeclareFontFamily{U}{eur}{\skewchar\font'177}
        \DeclareFontShape{U}{eur}{m}{n}{<-6>eurm5<6-8>eurm7<8->eurm10}{}
        \DeclareFontShape{U}{eur}{b}{n}{<-6>eurb5<6-8>eurb7<8->eurb10}{}
        \DeclareSymbolFont{eu}{U}{eur}{m}{n}
        \SetSymbolFont{eu}{bold}{U}{eur}{b}{n}
        \newcount\picks
        \begin{document}\noindent $x^2$\let\original\pickup@font
        \g@addto@macro\pickup@font{\begingroup\global\advance\picks1\relax
          \typeout{PU:\expandafter\fontname\font@name/\the\picks}\endgroup}%
        $\mathbf{X}$ {\boldmath $z$} $a$\let\pickup@font\original
        \typeout{LAST:\the\picks/\the\c@mv@normal/\the\c@mv@bold}
        \end{document}
        """#
        for engine in [BarenEngineProfile.dvi, .pdfTeX] {
            let doc = try compile(source, engineProfile: engine)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PU:eur") }, [
                "PU:eurb10/16", "PU:eurb7/17", "PU:eurb5/18", "PU:eurm10/34", "PU:eurm7/35", "PU:eurm5/36"
            ])
            XCTAssertTrue(doc.messages.contains("LAST:36/6/5"))
            let unsupported = source.replacingOccurrences(of: #"$\mathbf{X}$ {\boldmath $z$}"#,
                                                          with: #"{\boldmath $\mathbf{z}$}"#)
            XCTAssertThrowsError(try compile(unsupported, engineProfile: engine)) {
                XCTAssertTrue(String(describing: $0).contains("Unsupported alphabet during NFSS pickup"), "\($0)")
            }
        }
    }

    func testContinuousMathPickupWithInstalledFontPackages() throws {
        let base = try ReferenceTeX.current.distribution().appendingPathComponent("tex/latex")
        var files: [String: String] = [:]
        for path in ["base/article.cls", "base/size10.clo", "base/ts1enc.def", "base/fix-cm.sty", "type1cm/type1cm.sty"] {
            let url = base.appendingPathComponent(path)
            guard FileManager.default.fileExists(atPath: url.path) else {
                throw XCTSkip("The reference tree lacks \(path)")
            }
            files[url.lastPathComponent] = try String(contentsOf: url, encoding: .utf8)
        }
        for package in ["type1cm", "fix-cm"] {
            func run(_ size: String) throws -> [String] {
                var project = files
                project["main.tex"] = #"""
                \documentclass{article}\usepackage{\#(package)}\pagestyle{empty}
                \makeatletter\begin{document}\#(size)\noindent $x^2$\let\savedpickup\pickup@font
                \g@addto@macro\pickup@font{\begingroup
                  \typeout{PU:\expandafter\fontname\font@name/\the\c@mv@normal}\endgroup}%
                $\mathbf{X}$\let\pickup@font\savedpickup
                \end{document}
                """#
                return try Baren.compile(entry: "main.tex", files: project, fontProfile: .computerModern,
                                         engineProfile: .dvi).messages.filter { $0.hasPrefix("PU:") }
            }
            XCTAssertEqual(try run(""), ["PU:cmbx10/4", "PU:cmbx7/4", "PU:cmbx5/4"])
            XCTAssertEqual(try run(#"\fontsize{10.95}{13}\selectfont"#),
                           ["PU:cmbx10 at 10.95pt/4", "PU:cmbx8/4", "PU:cmbx6/4"])
            // The real package uses 11, 7.69997 and 5.5 pt here. Do not
            // silently replace these with the discrete math size table.
            XCTAssertThrowsError(try run(#"\fontsize{11}{13}\selectfont"#)) {
                XCTAssertTrue(String(describing: $0).contains("optical substitution"), "\($0)")
            }
        }
    }

    func testContinuousBoldMathAlphabetUsesEachDeclaredOpticalFace() throws {
        let spec = "<-6>cmbx5<6-7>cmbx6<7-8>cmbx7<8-9>cmbx8<9-10>cmbx9<10-12>cmbx10<12->cmbx12"
        let source = #"""
        \documentclass{article}\pagestyle{empty}\makeatletter
        \DeclareFontShape{OT1}{cmr}{bx}{n}{\#(spec)}{}
        \begin{document}
        \noindent $x^2$\let\savedpickup\pickup@font
        \g@addto@macro\pickup@font{\begingroup
          \typeout{PU:\expandafter\fontname\font@name/\the\c@mv@normal}\endgroup}%
        $\mathbf{X}_{\mathbf{Y}_{\mathbf{Z}}}$\let\pickup@font\savedpickup
        \typeout{PU:after=\the\c@mv@normal}
        \end{document}
        """#
        for engine in [BarenEngineProfile.dvi, .pdfTeX] {
            for (size, faces) in [(10, ["cmbx10", "cmbx7", "cmbx5"]), (12, ["cmbx12", "cmbx8", "cmbx6"])] {
                let input = source.replacingOccurrences(of: #"\noindent"#, with: #"\fontsize{\#(size)}{14}\selectfont\noindent"#)
                let document = try compile(input, engineProfile: engine)
                XCTAssertEqual(document.messages.filter { $0.hasPrefix("PU:") },
                               faces.map { "PU:" + $0 + "/4" } + ["PU:after=5"])
                XCTAssertEqual(document.pages.flatMap(\.runs).filter { ["X", "Y", "Z"].contains($0.text) }.map(\.texFont), faces)
            }
            for changed in [
                source.replacingOccurrences(of: "cmbx7", with: "cmbx8"),
                source.replacingOccurrences(of: #"{\#(spec)}{}"#, with: #"{\#(spec)}{\relax}"#),
                source.replacingOccurrences(of: #"\begin{document}"#, with:
                    #"\begin{document}\expandafter\let\csname OT1/cmr/bx/n\endcsname\relax"#)
            ] {
                XCTAssertThrowsError(try compile(changed, engineProfile: engine)) { error in
                    XCTAssertTrue(String(describing: error).contains("Changed bold math alphabet declaration"), "\(error)")
                }
            }
        }
    }

    func testNewBoldMathAlphabetRunsEachPickupBeforeAllocatingItsFamily() throws {
        let source = #"""
        \documentclass{article}\pagestyle{empty}\makeatletter\newcount\picks
        \begin{document}
        \noindent $x^2$\let\original\pickup@font
        \g@addto@macro\pickup@font{\begingroup\global\advance\picks1\relax
          \typeout{PU:\expandafter\fontname\font@name/\the\picks/\the\c@mv@normal}\endgroup}%
        $\mathbf{X}\mathbf{Y}$\par $z_{\mathbf{Z}}$%
        \let\pickup@font\original
        \typeout{PU:after=\the\picks/\the\c@mv@normal}
        \end{document}
        """#
        for engine in [BarenEngineProfile.dvi, .pdfTeX] {
            for prefix in ["", #"{\bfseries B}"#] {
                let document = try compile(source.replacingOccurrences(of: "$x^2$", with: prefix + "$x^2$"),
                                           engineProfile: engine)
                XCTAssertEqual(document.messages.filter { $0.hasPrefix("PU:") }, [
                    "PU:cmbx10/1/4", "PU:cmbx7/2/4", "PU:cmbx5/3/4", "PU:after=3/5"
                ])
                XCTAssertEqual(document.pages.flatMap(\.runs).filter { ["X", "Y", "Z"].contains($0.text) }.map(\.texFont),
                               ["cmbx10", "cmbx10", "cmbx7"])
            }
            let extra = #"""
            \DeclareFontFamily{U}{msa}{}
            \DeclareFontShape{U}{msa}{m}{n}{<-6>msam5<6-8>msam7<8->msam10}{}
            \DeclareSymbolFont{AMSa}{U}{msa}{m}{n}
            \DeclareSymbolFont{AMSb}{U}{msb}{m}{n}
            """#
            let withAMS = source.replacingOccurrences(of: #"\begin{document}"#, with: extra + #"\begin{document}"#)
            let ams = try compile(withAMS, engineProfile: engine)
            XCTAssertEqual(ams.messages.filter { $0.hasPrefix("PU:") }, [
                "PU:cmbx10/1/6", "PU:cmbx7/2/6", "PU:cmbx5/3/6", "PU:after=3/7"
            ])
            let reuse = source.replacingOccurrences(of: "$x^2$", with: #"$\mathbf{W}$"#)
            let document = try compile(reuse, engineProfile: engine)
            XCTAssertEqual(document.messages.filter { $0.hasPrefix("PU:") }, ["PU:after=0/5"])
            for (mutation, expected) in [
                (#"\global\advance\c@mv@normal1\relax"#, "Changed math alphabet allocation"),
                (#"\global\let\math@bgroup\relax"#, "family input changed"),
                (#"\global\let\getanddefine@fonts\relax"#, "family input changed"),
                (#"\gdef\font@name{bad}"#, "changed selector"),
                (#"\global\expandafter\let\csname OT1/cmr/bx/n/10\endcsname\relax"#, "changed selector")
            ] {
                let changed = source.replacingOccurrences(of: #"\endgroup}%"#, with: mutation + #"\endgroup}%"#)
                XCTAssertThrowsError(try compile(changed, engineProfile: engine)) {
                    XCTAssertTrue(String(describing: $0).contains(expected), "\(mutation): \($0)")
                }
            }
        }
    }

    func testFirstBoldAlphabetScansItsArgumentBeforeThePickupChangesCatcodes() throws {
        let source = #"""
        \documentclass{article}\pagestyle{empty}\makeatletter
        \begin{document}
        \noindent $x^2$\let\original\pickup@font
        \g@addto@macro\pickup@font{\begingroup\global\catcode88=9\relax\endgroup}%
        $\mathbf{X}+X$\let\pickup@font\original\global\catcode88=11\relax Y
        \end{document}
        """#
        for engine in [BarenEngineProfile.dvi, .pdfTeX] {
            for argument in ["{X}", " X", "{{X}}"] {
                let changed = source.replacingOccurrences(of: "{X}", with: argument)
                let document = try compile(changed, engineProfile: engine)
                // The first X was scanned by select@group. The second X
                // is read only after the global change and must disappear.
                let runs = document.pages.flatMap(\.runs)
                XCTAssertEqual(runs.filter { $0.text == "X" }.map(\.texFont), ["cmbx10"])
                XCTAssertEqual(runs.last?.text, "Y")
            }
        }
    }

    func testChangedPickupCannotSkipFirstMathAlphabetActivation() throws {
        for command in [#"\pickup@font"#, #"\define@newfont"#] {
            // The original invokes each helper three times for the first
            // independent alphabet load, but never on a same-size reuse.
            let source = #"""
            \documentclass{article}\makeatletter\newcount\picks
            \begin{document}
            \noindent $x^2$%
            \let\original\#(command)
            \def\#(command){\global\advance\picks1\relax\original}%
            $\mathbf{X}$%
            \let\#(command)\original
            \typeout{PU:after=\the\picks}
            Y\end{document}
            """#
            XCTAssertThrowsError(try compile(source), command) {
                XCTAssertTrue(String(describing: $0).contains("unsupported: " + command.dropFirst()), "\($0)")
            }
            let reuse = source.replacingOccurrences(of: "$x^2$", with: #"$\mathbf{x}$"#)
            let document = try compile(reuse)
            XCTAssertEqual(document.messages.filter { $0.hasPrefix("PU:") }, ["PU:after=0"])
        }
    }

    func testOrdinarySelectionsAndProvenTextCachesRemainAvailableAfterMath() throws {
        let source = #"""
        \documentclass{article}\makeatletter\newcount\loads
        \begin{document}
        \noindent $x^2$%
        {\fontsize{7}{9}\selectfont Z}%
        \let\orignew\define@newfont
        \def\define@newfont{\global\advance\loads1\relax\orignew}%
        {\fontsize{7}{9}\selectfont X}%
        \typeout{PU:hit=\the\loads}%
        {\fontsize{9}{11}\selectfont Y}%
        \typeout{PU:miss=\the\loads}%
        \let\define@newfont\orignew
        \end{document}
        """#
        let document = try compile(source)
        XCTAssertEqual(document.messages.filter { $0.hasPrefix("PU:") }, ["PU:hit=0", "PU:miss=1"])
    }

    func testPickupCannotChangeRequestOrSwallowContinuation() throws {
        for (change, message) in [
            (#"\def\f@size{12}"#, "Changing the request"),
            (#"\def\font@name{bad}"#, "Changing the font key"),
            (#"\selectfont"#, "Reentrant selectfont"),
            (#"\afterassignment\relax"#, "altered NFSS"),
            (#"\@gobble"#, "Inspecting an NFSS body acquisition continuation"),
            (#"\futurelet\look\relax"#, "Inspecting an NFSS body acquisition continuation")
        ] {
            let source = #"""
            \documentclass{article}\makeatletter\begin{document}
            \let\original\pickup@font
            \def\pickup@font{\original\#(change)}
            \fontsize{9}{11}\selectfont
            \let\pickup@font\original
            X\end{document}
            """#
            XCTAssertThrowsError(try compile(source), change) {
                XCTAssertTrue(String(describing: $0).contains(message), "\(change): \($0)")
            }
        }
    }

    func testRunningPagePickupRemainsAnExplicitBoundary() throws {
        let source = #"""
        \documentclass{article}\makeatletter\begin{document}
        \let\original\pickup@font
        \def\pickup@font{\original\typeout{PU:page}}
        X\clearpage\end{document}
        """#
        XCTAssertThrowsError(try compile(source)) {
            XCTAssertTrue(String(describing: $0).contains("redefined pickup@font during standard page output"), "\($0)")
        }
    }
}
