import Foundation
import XCTest
@testable import BarenCore

final class StreamsAndReferencesTests: XCTestCase {
    private func compile(_ source: String, files: [String: String] = [:], limit: Int = 5) throws -> CompilationOutput {
        var inputs = files
        inputs["main.tex"] = source
        return try Baren.compileProject(entry: "main.tex", files: inputs, maxPasses: limit)
    }
    private func document(_ body: String) -> String {
        #"\documentclass{baren}\newcounter{example}\begin{document}"# + body + #"\end{document}"#
    }
    private func text(_ output: CompilationOutput, _ page: Int) -> String {
        output.document.pages[page].runs.filter { $0.role == "body" }.map(\.text).joined()
    }

    func testExpandableReferenceFieldsReadLiveRecordsWithoutCreatingMissingKeys() throws {
        let result = try compile(document(#"""
        \makeatletter
        \def\fields#1{\@kernel@ref@exp{#1}/\@kernel@pageref@exp{#1}}%
        \def\key{a b}\expandafter\def\csname r@\key\endcsname{{-3}{12}}%
        \def\r@modern{{9}{7}{Title}{dest}{extra}}\let\r@absent\relax
        \edef\values{\fields{\key},\fields{modern},\fields{absent},\fields{missing}}%
        \def\r@modern{{1}{2}}\values,\fields{modern}%
        \ifcsname r@missing\endcsname X\else Y\fi
        \makeatother
        """#))
        XCTAssertEqual(text(result, 0), "-3/12,9/7,0/0,0/0,1/2Y")
        XCTAssertTrue(result.auxiliary.unresolved.isEmpty)
    }

    func testExpandableReaderCopyTracksUseButReplacementDoesNot() throws {
        let prefix = #"""
        \makeatletter\let\saved\@kernel@pageref@exp
        \def\@kernel@pageref@exp#1{7}\label{item}
        """#
        let replaced = try compile(document(prefix + #"\@kernel@pageref@exp{item}\makeatother"#))
        XCTAssertEqual(replaced.auxiliary.status, .singlePass)
        XCTAssertEqual(text(replaced, 0), "7")
        let copied = try compile(document(prefix + #"\saved{item}\makeatother"#))
        XCTAssertEqual(copied.auxiliary.status, .stable)
        XCTAssertEqual(text(copied, 0), "1")
    }

    func testExpandableReaderMetadataDoesNotChangeIfxOrEdef() throws {
        let result = try compile(document(#"""
        \makeatletter
        \def\manual#1{\csname cs_if_exist:cTF\endcsname
           {r@#1}{\csname tl_item:cn\endcsname{r@#1}{1}}{0}}%
        \ifx\manual\@kernel@ref@exp Y\else N\fi
        \protected@edef\prior{\@kernel@ref@exp{item}}\prior
        \makeatother\refstepcounter{example}\label{item}
        """#))
        XCTAssertEqual(result.auxiliary.status, .stable)
        XCTAssertEqual(text(result, 0), "Y1")
    }

    func testIfThenReadsPriorPageAndCounterAfterRerun() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = #"""
        \documentclass{article}\usepackage{ifthen}\pagestyle{empty}
        \newcounter{example}\begin{document}
        \ifthenelse{\pageref{lastpage}>1 \and \ref{lastpage}=1}{Y}{N}%
        \newpage\refstepcounter{example}\label{lastpage}A\end{document}
        """#
        try source.write(to: root.appendingPathComponent("main.tex"), atomically: true, encoding: .utf8)
        let dist = try ReferenceTeX.current.distribution()
        let first = try Baren.compileProject(entry: "main.tex", root: root, maxPasses: 1,
            texmf: dist, fontProfile: .computerModern, engineProfile: .dvi)
        XCTAssertEqual(text(first, 0), "N")
        let result = try Baren.compileProject(entry: "main.tex", root: root,
            texmf: dist, fontProfile: .computerModern, engineProfile: .dvi)
        XCTAssertEqual(result.auxiliary.status, .stable)
        XCTAssertEqual(result.auxiliary.passes, 2)
        XCTAssertEqual(text(result, 0), "Y")
        XCTAssertTrue(result.auxiliary.unresolved.isEmpty)
    }

    func testReferenceRecordFollowsLocalAndGlobalDefinitions() throws {
        let source = #"""
        \documentclass{baren}\nofiles\begin{document}\makeatletter
        \ref{x}{\def\r@x{{B}{2}}\ref*{x}\pageref{x}}\ref{x}%
        {\gdef\r@x{{C}{3}{}{}{}}}\pageref*{x}\ref{x}%
        \makeatother\end{document}
        """#
        let result = try compile(source, files: ["main.aux": #"\newlabel{x}{{A}{1}{}{}{}}"#])
        XCTAssertEqual(text(result, 0), "AB2A3C")
        XCTAssertEqual(result.auxiliary.passes, 1)
        XCTAssertTrue(result.auxiliary.unresolved.isEmpty)
    }

    func testLocallyRelaxedReferenceDoesNotReuseTheLoadedFields() throws {
        let source = #"""
        \documentclass{baren}\nofiles\begin{document}\makeatletter
        {\let\r@x\relax\ref{x}\pageref*{x}}\ref{x}%
        \makeatother\end{document}
        """#
        let result = try compile(source, files: ["main.aux": #"\newlabel{x}{{A}{1}}"#])
        XCTAssertEqual(text(result, 0), "????A")
        XCTAssertEqual(result.document.messages.filter { $0 == "Undefined reference 'x'" }.count, 1)
        XCTAssertEqual(result.auxiliary.unresolved, ["x"])
    }

    func testReferenceNameLookupUsesCSNameContextAndLocalScope() throws {
        let result = try compile(document(#"""
        \makeatletter
        \def\r@inner{{X}{Y}}\def\key{\ifincsname inner\else outer\fi}%
        \ref{\key}%
        {\pageref{absent}\ifcsname r@absent\endcsname T\else F\fi}%
        \ifcsname r@absent\endcsname T\else F\fi
        \makeatother
        """#))
        XCTAssertEqual(text(result, 0), "X??TF")
        XCTAssertEqual(result.auxiliary.unresolved, ["absent"])
    }

    func testLookupCreatesALocalRelaxRegardlessOfGlobaldefs() throws {
        // Keep the normal undefined-reference font selection out of this
        // test. It makes assignments of its own under nonzero globaldefs.
        for scope in [-1, 0, 1] {
            let result = try compile(document(#"""
            \makeatletter
            {\def\@setref#1#2#3{\ifx#1\relax U\else V\fi}%
             \globaldefs=\#(scope)\relax
             \pageref{absent}\ifcsname r@absent\endcsname T\else F\fi}%
            \ifcsname r@absent\endcsname T\else F\fi
            \makeatother
            """#))
            XCTAssertEqual(text(result, 0), "UTF")
            XCTAssertEqual(result.auxiliary.unresolved, ["absent"])
        }
    }

    func testReferenceDispatcherGetsLiveRecordSelectorAndOriginalKey() throws {
        let result = try compile(document(#"""
        \makeatletter
        \def\r@x{{A}{3}}\def\key{x}%
        \def\@setref#1#2#3{%
          \ifx#1\relax M\else D\fi
          \ifx#2\@firstoffive V\else P\fi
          {\def\key{K}#3}}%
        \ref{\key}\pageref*{z}%
        \makeatother
        """#))
        XCTAssertEqual(text(result, 0), "DVKMPz")
        XCTAssertEqual(result.auxiliary.unresolved, ["z"])
    }

    func testReferenceFieldsUseTheCurrentReaderAndTrailer() throws {
        let source = #"""
        \documentclass{baren}\nofiles\begin{document}\makeatletter
        {\def\@firstoffive#1#2#3#4#5{F}\ref{x}\pageref*{x}}%
        {\def\null{Q}\ref{x}}\ref{x}%
        \makeatother\end{document}
        """#
        let result = try compile(source, files: ["main.aux": #"\newlabel{x}{{A}{1}{}{}{}}"#])
        XCTAssertEqual(text(result, 0), "F1AQA")
    }

    func testPlainReferencePreservesJapaneseSpacing() throws {
        let aux = #"\newlabel{x}{{7}{4}{}{}{}}"#
        for profile in [BarenEngineProfile.pTeX, .upTeX] {
            let japanese = profile == .upTeX ? "upjisr-h" : "min10"
            let source = #"""
            \documentclass{baren}\nofiles\begin{document}
            \jfont\ja=\#(japanese) at 10pt \ja\parindent=0pt
            \xkanjiskip=3pt\autoxspacing
            \noindent 日\ref{x}日\par
            \noindent 日7日\par
            \end{document}
            """#
            let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source, "main.aux": aux],
                                        engineProfile: profile)
            let runs = doc.pages.flatMap(\.runs).filter { $0.role == "body" }
            XCTAssertEqual(runs.map(\.text), ["日", "7", "日", "日", "7", "日"])
            XCTAssertEqual(runs.prefix(3).map(\.xSP), runs.suffix(3).map(\.xSP))
        }
    }

    func testJapaneseReferenceFollowsTheLiveEveryHBoxWrapper() throws {
        let aux = #"\newlabel{x}{{7}{4}{}{}{}}"#
        for profile in [BarenEngineProfile.pTeX, .upTeX] {
            let japanese = profile == .upTeX ? "upjisr-h" : "min10"
            let source = #"""
            \documentclass{baren}\nofiles\begin{document}
            \jfont\ja=\#(japanese) at 10pt \ja\parindent=0pt
            \xkanjiskip=3pt\autoxspacing
            \def\beforebox{}\def\afterbox{}\toksdef\storage=108\relax
            \everyhbox{\beforebox\the\storage\afterbox}
            \noindent 日\ref{x}日\par
            \noindent 日7日\par
            \noindent 日\pageref{x}日\par
            \noindent 日4日\par
            {\storage={T}\noindent P\ref{x}C\par}
            {\def\beforebox{B}\noindent P\ref{x}C\par}
            {\def\afterbox{A}\noindent P\ref{x}C\par}
            \noindent 日\ref{x}日\par
            \end{document}
            """#
            let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source, "main.aux": aux],
                                        engineProfile: profile)
            let runs = doc.pages.flatMap(\.runs).filter { $0.role == "body" }
            XCTAssertEqual(runs.map(\.text).joined(), "日7日日7日日4日日4日P7TCP7BCP7AC日7日")
            let first = runs.prefix(3).map(\.xSP)
            XCTAssertEqual(first, runs.dropFirst(3).prefix(3).map(\.xSP))
            XCTAssertEqual(runs.dropFirst(6).prefix(3).map(\.xSP), runs.dropFirst(9).prefix(3).map(\.xSP))
            XCTAssertEqual(runs.suffix(3).map(\.xSP), first)
        }
    }

    func testWrappedReferenceKeepsTheMissingKeyAndWarnsOnce() throws {
        let result = try compile(document(#"""
        \makeatletter\let\saved\@setref
        \def\@setref#1#2#3{\saved#1#2{#3}}
        \ref{absent}\pageref{absent}\makeatother
        """#))
        XCTAssertEqual(text(result, 0), "????")
        XCTAssertEqual(result.auxiliary.unresolved, ["absent"])
        XCTAssertEqual(result.document.messages.filter { $0 == "Undefined reference 'absent'" }.count, 1)
    }

    func testAStoredReferenceTrailerDoesNotRequireASingleReplay() throws {
        for padding in ["", "{}{}{}"] {
            let aux = #"\newlabel{x}{{A\toks0=\bgroup}{1}\#(padding)}"#
            for (replay, expected) in [("", "AZ"), (#"\the\toks0 "#, "AtailZ"),
                                       (#"\the\toks0 \the\toks0 "#, "AtailtailZ")] {
                let source = #"""
                \documentclass{baren}\nofiles\begin{document}
                \noindent\ref{x}tail}\#(replay)Z\end{document}
                """#
                let result = try compile(source, files: ["main.aux": aux])
                XCTAssertEqual(text(result, 0), expected)
            }
        }
    }

    func testAnEmptyLiveRecordCannotSwallowTheClosingConditional() throws {
        let source = #"""
        \documentclass{baren}\nofiles\begin{document}\makeatletter
        {\def\r@x{}\ref{x}\pageref{x}}{\def\r@x{ }\ref{x}}%
        {\let\r@x\@empty\pageref{x}}{\def\r@x{{}{}}\ref{x}\pageref{x}}%
        {\def\r@x{}\def\@setref#1#2#3{!}\ref{x}}%
        \makeatother\end{document}
        """#
        for aux in ["", #"\newlabel{x}{{A}{1}}"#] {
            let result = try compile(source, files: ["main.aux": aux])
            XCTAssertEqual(text(result, 0), "????????!")
            XCTAssertEqual(result.auxiliary.unresolved, ["x"])
            XCTAssertEqual(result.document.messages.filter { $0 == "Undefined reference 'x'" }.count, 1)
        }
    }

    func testIncompleteLabelRecordsDoNotConsumeTheClosingConditional() throws {
        let source = #"""
        \documentclass{baren}\nofiles\begin{document}\makeatletter
        \ref{x}\pageref{x}{\def\r@x{{B}{2}}\ref{x}}\ref{x}%
        \ref{empty}\pageref{empty}\makeatother\end{document}
        """#
        for record in ["", " ", "{Only}", "R"] {
            let aux = #"\newlabel{x}{\#(record)}\newlabel{empty}{{}{}}"#
            let result = try compile(source, files: ["main.aux": aux])
            XCTAssertEqual(text(result, 0), "????B??")
            XCTAssertEqual(result.auxiliary.unresolved, ["x"])
            XCTAssertEqual(result.document.messages.filter { $0 == "Undefined reference 'x'" }.count, 1)
        }
    }

    func testLoadedReferenceKeepsTheTextSpaceFactorAndBreaks() throws {
        let source = #"""
        \documentclass{baren}\nofiles\begin{document}
        \hsize=35pt\rightskip=0pt plus 1fil\relax
        \noindent\ref{x}.\ifnum\spacefactor=1000\relax\else F\fi\space Next\par
        \noindent\pageref{x}.\ifnum\spacefactor=1000\relax\else F\fi\space Next\par
        \noindent\ref{end}\ifnum\spacefactor=3000\relax T\else F\fi\par
        \end{document}
        """#
        let aux = #"\newlabel{x}{{A}{A}{}{}{}}\newlabel{end}{{word.}{3}}"#
        let result = try compile(source, files: ["main.aux": aux])
        XCTAssertEqual(text(result, 0), "A.NextA.Nextword.T")
        let runs = try XCTUnwrap(result.document.pages.first).runs.filter { $0.role == "body" }
        XCTAssertEqual(Set(runs.map(\.ySP)).count, 3)
    }

    func testJapaneseReferencesKeepSpacingInsideBoxesAndAtLineBreaks() throws {
        let aux = #"\newlabel{mixed}{{第1章}{全角}}\newlabel{number}{{7}{4}{}{}{}}"#
        for profile in [BarenEngineProfile.pTeX, .upTeX] {
            let japanese = profile == .upTeX ? "upjisr-h" : "min10"
            func render(_ mixed: String, _ full: String, _ number: String) throws -> String {
                let source = #"""
                \documentclass{baren}\nofiles\begin{document}
                \jfont\ja=\#(japanese) at 10pt \ja\parindent=0pt
                \kanjiskip=2pt\xkanjiskip=3pt\autospacing\autoxspacing
                \prebreakpenalty`、=10000\relax
                \noindent 日\#(mixed)日Q\par
                \noindent 日\#(full)日Q\par
                \noindent \mbox{日\#(number)日}Q\par
                \noindent \hbox{日\#(number)日}Q\par
                \hsize=47pt\rightskip=0pt plus 1fil\relax
                \noindent 日\#(mixed)、日Q\par
                \end{document}
                """#
                let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source, "main.aux": aux],
                                            engineProfile: profile)
                let runs = doc.pages.flatMap(\.runs).filter { $0.role == "body" }
                XCTAssertEqual(runs.map(\.text).joined(), "日第1章日Q日全角日Q日7日Q日7日Q日第1章、日Q")
                return runs.map { "\($0.text)@\($0.xSP),\($0.ySP)" }.joined(separator: " ")
            }
            let control = try render("第1章", "全角", "7")
            XCTAssertEqual(try render(#"\ref{mixed}"#, #"\pageref{mixed}"#, #"\ref{number}"#), control)
        }
    }

    func testGeneralTextCanReadAcrossTheEndOfALoadedField() throws {
        let source = #"""
        \documentclass{baren}\nofiles\begin{document}
        \noindent\ref{x}b}\ref{y}b}\ref{z}b}%
        \end{document}
        """#
        let aux = #"""
        \newlabel{x}{{A\detokenize\bgroup}{1}}
        \newlabel{y}{{A\expanded\bgroup}{1}}
        \newlabel{z}{{A\unexpanded\bgroup}{1}}
        """#
        let result = try compile(source, files: ["main.aux": aux])
        XCTAssertEqual(text(result, 0), "AbAbAb")
    }

    func testConditionalsCanCrossALoadedFieldInBothDirections() throws {
        let source = #"""
        \documentclass{baren}\nofiles\begin{document}
        \noindent\ref{a}hidden\fi B%
        \ref{a}hidden\else V\fi B%
        \iftrue\ref{z}B%
        \iftrue\ref{s}hidden\fi B%
        \ref{n}1Z\fi B%
        \ref{c}\relax H\or V\else Y\fi Z%
        \end{document}
        """#
        let aux = #"""
        \newlabel{a}{{A\iffalse}{1}}
        \newlabel{z}{{A\fi}{1}}
        \newlabel{s}{{A\else}{1}}
        \newlabel{n}{{A\ifnum 1=}{1}}
        \newlabel{c}{{A\ifcase 1}{1}}
        """#
        let result = try compile(source, files: ["main.aux": aux])
        XCTAssertEqual(text(result, 0), "ABAVBABABAZBAVZ")
    }

    func testOnlyWrappedDispatcherExposesMaterialBeyondTheFifthArgument() throws {
        let source = #"""
        \documentclass{baren}\nofiles\begin{document}
        \hsize=35pt\rightskip=0pt plus 1fil\relax
        \noindent\ref{x}.\ifnum\spacefactor=1000\relax\else F\fi\space Next\par
        \noindent\pageref{y}.\ifnum\spacefactor=1000\relax\else F\fi\space Next\par
        \noindent\ref{z}.\ifnum\spacefactor=1000\relax\else F\fi\space Next\par
        \noindent\ref{tail}%
        \makeatletter\let\saved\@setref
        \def\@setref#1#2#3{\saved#1#2{#3}}%
        \ref{tail}%
        \end{document}
        """#
        let aux = #"""
        \newlabel{x}{{A}{A}T}
        \newlabel{y}{{A}{A} {One} T {Three}}
        \newlabel{z}{{A}{A} X Y \relax}
        \newlabel{tail}{{A}{A} X Y Z Q}
        """#
        let result = try compile(source, files: ["main.aux": aux])
        XCTAssertEqual(text(result, 0), "A.NextA.NextA.NextAAQ")
        let runs = try XCTUnwrap(result.document.pages.first).runs.filter { $0.role == "body" }
        XCTAssertEqual(Set(runs.map(\.ySP)).count, 4)
    }

    func testConditionalInspectionInClosedScansKeepsReferenceLevels() throws {
        let source = #"""
        \documentclass{baren}\nofiles\begin{document}
        \def\check#1{\edef\a{\the#1}\edef\b{\expanded{\expanded{\the#1}}}%
          \ifnum\a=\b\relax T\else F\fi}%
        \noindent\ref{x}\pageref{x}\end{document}
        """#
        let aux = #"""
        \newlabel{x}{{\check\currentiflevel\check\currentiftype\check\currentifbranch}%
          {\iftrue\check\currentiflevel\check\currentifbranch\fi}}
        """#
        let result = try compile(source, files: ["main.aux": aux])
        XCTAssertEqual(text(result, 0), "TTTTT")
    }

    func testParagraphHooksCannotEndAConditionalOpenedByAField() throws {
        let source = #"""
        \documentclass{baren}\nofiles\begin{document}
        {\everypar{\def\null{Q}}\ref{x}hidden\fi B\par}%
        {\everypar{\def\null{Q}}\pageref{x}hidden\else V\fi B\par}%
        {\everypar{\def\null{Q}}\ref{y}hidden\or V\fi B\par}%
        \end{document}
        """#
        let aux = #"""
        \newlabel{x}{{A\iffalse}{A\ifnum 1=2\relax}}
        \newlabel{y}{{A\ifcase 1\relax}{1}}
        """#
        let result = try compile(source, files: ["main.aux": aux])
        XCTAssertEqual(text(result, 0), "ABAVBAVB")
    }

    func testParagraphHooksCannotCloseAnOuterBranchSkip() throws {
        let source = #"""
        \documentclass{baren}\nofiles\begin{document}
        {\everypar{\def\null{Q}}\iftrue\ref{x}hidden\fi B\par}%
        {\everypar{\def\null{Q}}\ifcase0 \pageref{x}hidden\or gone\fi B\par}%
        {\everypar{\def\null{Q}}\iftrue\ref{y}\else hidden\fi B\par}%
        \end{document}
        """#
        let aux = #"""
        \newlabel{x}{{A\else}{A\or}}
        \newlabel{y}{{A}{1}}
        """#
        let result = try compile(source, files: ["main.aux": aux])
        XCTAssertEqual(text(result, 0), "ABABAQB")
    }

    func testParagraphHooksCannotInsertATerminatorIntoAnArgument() throws {
        let source = #"""
        \documentclass{baren}\nofiles\begin{document}
        \def\drop#1|{g}\def\first#1{g}%
        {\everypar{\def\null{Q}}\ref{x}b}\par}%
        {\everypar{\def\null{Q}}\pageref{x}b}\par}%
        {\everypar{\def\null{Q}}\ref{y}b|c\par}%
        {\everypar{\def\null{Q}}\pageref{y}bc\par}%
        \end{document}
        """#
        let aux = #"""
        \newlabel{x}{{A\detokenize\bgroup}{A\unexpanded\bgroup}}
        \newlabel{y}{{A\drop}{A\first}}
        """#
        let result = try compile(source, files: ["main.aux": aux])
        XCTAssertEqual(text(result, 0), "AbAbAgcAgc")
    }

    func testNestedReadersInAStoredFieldKeepTheCallingArgument() throws {
        let source = #"""
        \documentclass{baren}\nofiles\begin{document}
        \def\wrap#1{(#1)}%
        {\everypar{\def\null{Q}}\ref{x}B}\later\par}%
        {\everypar{\def\null{Q}}\pageref{x}B}}\later\par}%
        \end{document}
        """#
        let aux = #"""
        \newlabel{x}{{A\expandafter\xdef\expandafter\later\expandafter{\iffalse}\fi\wrap}{A\expandafter\xdef\expandafter\later\expandafter{\iffalse}\fi\detokenize\bgroup}}
        """#
        let result = try compile(source, files: ["main.aux": aux])
        XCTAssertEqual(text(result, 0), "A(B)AB")
    }

    func testNewlyUndefinedTrailerReportsTheReferenceInTheManuscript() throws {
        let source = #"""
        \documentclass{baren}\nofiles\begin{document}
        \everypar{\let\null\undefined}
        \ref{x}B\par\end{document}
        """#
        XCTAssertThrowsError(try compile(source, files: ["main.aux": #"\newlabel{x}{{A}{1}}"#])) {
            XCTAssertTrue(String(describing: $0).hasPrefix(#"main.tex:3:1: Undefined control sequence \null"#),
                          String(describing: $0))
        }
    }

    func testIncompleteAuxiliaryRecordsStayUnresolvedWithACustomReader() throws {
        let source = #"""
        \documentclass{baren}\nofiles\makeatletter\begin{document}
        \def\@setref#1#2#3{!}\ref{x}\pageref{x}\ref{y}\makeatother
        \end{document}
        """#
        for body in ["", " ", "Raw", "{Only}"] {
            let aux = #"\newlabel{x}{\#(body)}\newlabel{y}{{A}{1}}"#
            let result = try compile(source, files: ["main.aux": aux])
            XCTAssertEqual(text(result, 0), "????!")
            XCTAssertEqual(result.auxiliary.unresolved, ["x"])
        }
    }

    func testMathTrailerReportsTheCallingFileWhenReadAsANumber() throws {
        let source = #"""
        \documentclass{baren}\nofiles\begin{document}\makeatletter
        $\ref{x}1Q\fi B$\par\makeatother\end{document}
        """#
        XCTAssertThrowsError(try compile(source, files: ["main.aux": #"\newlabel{x}{{A\ifnum 1=}{1}}"#])) {
            XCTAssertTrue(String(describing: $0) == "main.tex:2:8: Expected integer", String(describing: $0))
        }
    }

    func testMathFieldsKeepTheOriginalConditionalBoundary() throws {
        let source = #"""
        \documentclass{baren}\nofiles\begin{document}
        \noindent$\ref{x}hidden\fi B$%
        \iftrue$\pageref{x}hidden\fi B$%
        \end{document}
        """#
        let aux = #"\newlabel{x}{{A\iffalse}{A\else}}"#
        let result = try compile(source, files: ["main.aux": aux])
        let runs = try XCTUnwrap(result.document.pages.first).runs.filter { $0.role == "math" }
        XCTAssertEqual(runs.map(\.text).joined(), "ABAB")
    }

    func testRepeatedReferenceTailCallsKeepEveryConditionalAndLateHook() throws {
        let source = #"""
        \documentclass{baren}\nofiles\begin{document}
        \newcount\n \newcount\hits \n=600
        \def\again{\ref{x}}%
        \def\step{\advance\n-1 \ifnum\n>0 \expandafter\again\else
          \number\numexpr\currentiflevel-\oldlevel-1\relax
          \def\null{\advance\hits1 }\fi}%
        \noindent\edef\oldlevel{\the\currentiflevel}\ref{x}B\the\hits
        \end{document}
        """#
        let result = try compile(source, files: ["main.aux": #"\newlabel{x}{{\step}{1}}"#])
        XCTAssertEqual(text(result, 0), "600B600")
    }

    func testAlternatingTailCallsKeepDistinctPaddingAndReturnOrder() throws {
        let source = #"""
        \documentclass{baren}\nofiles\begin{document}\makeatletter
        \newcount\n \newcount\hits \newcount\pads \n=600
        \def\gox{\ref{x}}\def\goy{\pageref{y}}%
        \def\stepx{\advance\n-1 \ifnum\n>0 \expandafter\goy\fi}%
        \def\stepy{\advance\n-1 \ifnum\n>0 \expandafter\gox\else
          \number\numexpr\currentiflevel-\oldlevel-1\relax
          \def\@empty{\advance\pads1 }%
          \def\null{\advance\hits1 \ifnum\hits=1 \edef\first{\the\pads}\fi}\fi}%
        \noindent{\edef\oldlevel{\the\currentiflevel}\ref{x}B\the\hits C\the\pads D\first}%
        \makeatother\end{document}
        """#
        let aux = #"""
        \newlabel{x}{{\stepx}{1}}
        \newlabel{y}{{2}{\stepy}{}{}{}}
        """#
        let result = try compile(source, files: ["main.aux": aux])
        XCTAssertEqual(text(result, 0), "600B600C900D3")
    }

    func testUnreadMacroSuffixRetainsOneFramePerNestedReference() throws {
        let source = #"""
        \documentclass{baren}\nofiles\begin{document}
        \newcount\n \n=510 \def\again{\ref{x}Q}%
        \def\step{\advance\n-1 \ifnum\n>0 \expandafter\again\fi}%
        \noindent\ref{x}B\end{document}
        """#
        let result = try compile(source, files: ["main.aux": #"\newlabel{x}{{\step}{1}}"#])
        XCTAssertEqual(text(result, 0), String(repeating: "Q", count: 509) + "B")
    }

    func testEachUnreadSuffixFollowsItsOwnReferenceTrailer() throws {
        let source = #"""
        \documentclass{baren}\nofiles\begin{document}
        \newcount\n \n=3 \newcount\hits
        \def\again{\ref{x}Q\the\hits}%
        \def\step{\advance\n-1 \ifnum\n>0 \expandafter\again\else
          \def\null{\advance\hits1 }\fi}%
        \noindent\ref{x}B\the\hits\end{document}
        """#
        let result = try compile(source, files: ["main.aux": #"\newlabel{x}{{\step}{1}}"#])
        XCTAssertEqual(text(result, 0), "Q1Q2B3")
    }

    func testNestedReferencesWithUnreadTextStillReachTheFrameLimit() throws {
        let source = #"""
        \documentclass{baren}\nofiles\begin{document}
        \newcount\n \n=600 \def\again{\ref{x}Q}%
        \def\step{\advance\n-1 \ifnum\n>0 \expandafter\again\fi}%
        \noindent\ref{x}B\end{document}
        """#
        XCTAssertThrowsError(try compile(source, files: ["main.aux": #"\newlabel{x}{{\step}{1}}"#])) {
            XCTAssertTrue(String(describing: $0).contains("TeX expansion limit exceeded"), String(describing: $0))
        }
    }

    func testInspectingTheDispatcherDoesNotHideNestedConditions() throws {
        let source = #"""
        \documentclass{baren}\nofiles\begin{document}
        \noindent\edef\oldlevel{\the\currentiflevel}\ref{x}%
        \edef\afterlevel{\the\currentiflevel}%
        \ifnum\oldlevel=\afterlevel\relax T\else F\fi
        \end{document}
        """#
        let aux = #"""
        \newlabel{x}{{\number\numexpr\currentiflevel-\oldlevel\relax
          \number\currentifbranch\relax
          \iftrue\number\currentifbranch\relax
          \number\numexpr\currentiflevel-\oldlevel\relax\fi}{1}}
        """#
        let result = try compile(source, files: ["main.aux": aux])
        XCTAssertEqual(text(result, 0), "1-112T")
    }

    func testLoadedFieldCanReadMacroArgumentsFromTheSurroundingText() throws {
        let source = #"""
        \documentclass{baren}\nofiles\begin{document}
        \def\wrap#1{(#1)}\def\discard#1.{}\def\repeatarg#1.{#1#1}
        \NewDocumentCommand\bracket{O{B}}{#1}
        \NewDocumentCommand\markarg{sm}{\IfBooleanTF{#1}{Y}{N}(#2)}
        \noindent\ref{x}B\pageref{x}{BC}\par
        \noindent\ref{y}B. C\pageref{y}B. C\par
        \noindent\ref{z}[C]\ref{z}\relax\par
        \noindent\pageref{z}*B.\pageref{z}{C}\par
        \end{document}
        """#
        let aux = #"""
        \newlabel{x}{{A\wrap}{D\wrap}}
        \newlabel{y}{{A\discard}{D\repeatarg}{}{}{}}
        \newlabel{z}{{A\bracket}{D\markarg}}
        """#
        let result = try compile(source, files: ["main.aux": aux])
        XCTAssertEqual(text(result, 0), "A(B)D(BC)ACDBBCACABDY(B).DN(C)")
        XCTAssertTrue(result.auxiliary.unresolved.isEmpty)
    }

    func testNonliteralReferencesKeepSentenceSpacingAcrossTheFrameBoundary() throws {
        let source = #"""
        \documentclass{baren}\nofiles\begin{document}
        \hsize=35pt\rightskip=0pt plus 1fil\relax
        \noindent\ref{x}. Next\par\noindent\pageref{x}. Next\par
        \end{document}
        """#
        let result = try compile(source, files: ["main.aux": #"\newlabel{x}{{\relax A}{\relax A}}"#])
        XCTAssertEqual(text(result, 0), "A.NextA.Next")
        let runs = try XCTUnwrap(result.document.pages.first).runs.filter { $0.role == "body" }
        XCTAssertEqual(Set(runs.map(\.ySP)).count, 2)
    }

    func testMathReferencesBeforeScriptsAndPrimesKeepTheEmptyBox() throws {
        func render(_ value: String) throws -> [String] {
            let source = #"""
            \documentclass{baren}\nofiles\begin{document}
            \noindent$\#(value)^2$ $\#(value)'$ $x^\#(value)$ $\#(value)_0$
            \end{document}
            """#
            let result = try compile(source, files: ["main.aux": #"\newlabel{x}{{7}{3}}"#])
            let runs = try XCTUnwrap(result.document.pages.first).runs.filter { $0.role == "math" }
            XCTAssertFalse(runs.isEmpty)
            return runs.map { "\($0.text)@\($0.xSP),\($0.ySP),\($0.advanceSP)" }
        }
        XCTAssertEqual(try render(#"\ref{x}"#), try render(#"7\hbox{}"#))
    }

    func testReferenceSpacingIsPreservedInOutputRoutineBoxes() throws {
        let source = #"""
        \documentclass{baren}\nofiles\begin{document}
        \jfont\ja=upjisr-h at 10pt\ja\kanjiskip=2pt\xkanjiskip=3pt\autospacing\autoxspacing
        \output={%
          \setbox0=\hbox{日\ref{x}日}\setbox1=\hbox{日7日}%
          \immediate\write16{REFERENCE-GLUE=\ifdim\wd0=\wd1 equal\else different\fi}%
          \shipout\vbox{\unvbox255\hbox{\box0Q}\hbox{\box1Q}}%
        }%
        \noindent Body\par\newpage
        \end{document}
        """#
        let doc = try Baren.compile(entry: "main.tex", files: [
            "main.tex": source, "main.aux": #"\newlabel{x}{{7}{4}{}{}{}}"#
        ], engineProfile: .upTeX)
        let checks = doc.messages.filter { $0.contains("REFERENCE-GLUE=") }
        XCTAssertFalse(checks.isEmpty)
        XCTAssertTrue(checks.allSatisfy { $0.contains("REFERENCE-GLUE=equal") }, "\(checks)")
    }

    func testLoadedFieldsCanReadFollowingTextAndDimensions() throws {
        let source = #"""
        \documentclass{baren}\nofiles\begin{document}\makeatletter
        \def\look{\@ifnextchar.{P}{N}}%
        \noindent\ref{old}.\ref{extra}.\ref{new}.\par
        \noindent\ref{ignore} B\par
        \noindent AB\par
        \noindent\ref{width}ptB\par
        \noindent A\kern1ptB\par
        \makeatother\end{document}
        """#
        let aux = #"""
        \newlabel{old}{{A\look}{2}}
        \newlabel{extra}{{A\look}{2} {Title} {target}}
        \newlabel{new}{{A\look}{2}{}{}{}}
        \newlabel{ignore}{{A\ignorespaces}{2}{}{}{}}
        \newlabel{width}{{A\kern1}{2}}
        """#
        let result = try compile(source, files: ["main.aux": aux])
        XCTAssertEqual(text(result, 0), "AP.AP.AP.ABABABAB")
        // Adjacent A and B in the literal control may be coalesced into one run.
        let ends = try XCTUnwrap(result.document.pages.first).runs
            .filter { $0.role == "body" && $0.text.hasSuffix("B") }
            .map { $0.xSP + $0.advanceSP }
        let first = try XCTUnwrap(ends.first)
        XCTAssertEqual(ends, [first, first, first + 65536, first + 65536])
    }

    func testLoadedRecordSpacingBetweenAndAfterGroups() throws {
        let source = #"""
        \documentclass{baren}\nofiles\begin{document}
        \hsize=35pt\rightskip=0pt plus 1fil\relax
        \noindent\ref{a}. Next\par
        \noindent\pageref{b}. Next\par
        \noindent\ref{c}. Next\par
        \noindent\pageref{d}. Next\par
        \end{document}
        """#
        let aux = #"""
        \newlabel{a}{{A}{A}{Title}}
        \newlabel{b}{{A}{A} {Title} {target}}
        \newlabel{c}{{A} {A} {}{}{}}
        \newlabel{d}{ {A}{A}{Title}{target}{more} }
        """#
        let result = try compile(source, files: ["main.aux": aux])
        let runs = try XCTUnwrap(result.document.pages.first).runs.filter { $0.role == "body" }
        XCTAssertEqual(runs.map(\.text).joined(), String(repeating: "A.Next", count: 4))
        XCTAssertEqual(Set(runs.map(\.ySP)).count, 4)
    }

    func testStoredReferenceKeepsCapitalPeriodSpacingOnReplay() throws {
        let source = #"""
        \documentclass{baren}\nofiles\begin{document}
        \hsize=34pt\rightskip=0pt plus 1fil\relax
        \noindent\ref{x}.}\par
        \noindent B\later\space Next\par
        \noindent B\later\ifnum\spacefactor=1000\relax T\else F\fi\par
        \end{document}
        """#
        let aux = #"\newlabel{x}{{A\expandafter\gdef\expandafter\later\expandafter{\iffalse}\fi}{1}{}{}{}}"#
        let result = try compile(source, files: ["main.aux": aux])
        XCTAssertEqual(text(result, 0), "AB.NextB.T")
        let body = result.document.pages[0].runs.filter { $0.role == "body" }
        XCTAssertEqual(Set(body.map(\.ySP)).count, 3)
    }

    func testStoredReplacementDoesNotSaveTheDispatcherCondition() throws {
        let source = #"""
        \documentclass{baren}\nofiles\begin{document}
        \everypar{\everypar{}\def\null{Q}}\ref{x}T}%
        \the\toks0 \the\toks0 Z\end{document}
        """#
        let result = try compile(source, files: ["main.aux": #"\newlabel{x}{{A\toks0=\bgroup}{1}}"#])
        XCTAssertEqual(text(result, 0), "AQTQTZ")
    }

    func testStoredStandardTextFieldLeavesNoBoxOnReplay() throws {
        let source = #"""
        \documentclass{baren}\nofiles\makeatletter\begin{document}
        \def\checktail{\setbox4=\lastbox\ifvoid4 F\else T\fi}%
        \noindent\ref{capture}\checktail}%
        \later\par
        \everypar{\everypar{}\expandafter\gdef\expandafter\later\expandafter{\iffalse}\fi}%
        \ref{plain}\checktail}%
        \later\par
        \makeatother\end{document}
        """#
        let aux = #"""
        \newlabel{capture}{{A\expandafter\gdef\expandafter\later\expandafter{\iffalse}\fi}{1}{}{}{}}
        \newlabel{plain}{{B}{3}{}{}{}}
        """#
        let result = try compile(source, files: ["main.aux": aux])
        XCTAssertEqual(text(result, 0), "AFBF")
    }

    func testReferencesInsideCapturedHorizontalBoxesPreserveJapaneseGlue() throws {
        for profile in [BarenEngineProfile.pTeX, .upTeX] {
            let japanese = profile == .upTeX ? "upjisr-h" : "min10"
            let source = #"""
            \documentclass{baren}\nofiles\begin{document}
            \jfont\ja=\#(japanese) at 10pt \ja\kanjiskip=2pt\xkanjiskip=3pt\autospacing\autoxspacing
            \setbox0=\hbox{$\hbox{日\ref{x}日}$}\setbox1=\hbox{$\hbox{日7日}$}
            \setbox2=\vbox{\setbox6=\hbox{日\ref{x}日}\copy6}
            \setbox3=\vbox{\setbox6=\hbox{日7日}\copy6}
            \ifdim\wd0=\wd1 T\else F\fi\ifdim\wd2=\wd3 T\else F\fi
            \end{document}
            """#
            let doc = try Baren.compile(entry: "main.tex", files: [
                "main.tex": source, "main.aux": #"\newlabel{x}{{7}{4}{}{}{}}"#
            ], engineProfile: profile)
            XCTAssertEqual(doc.pages.flatMap(\.runs).filter { $0.role == "body" }.map(\.text).joined(), "TT")
        }
    }

    func testActiveMathCharacterCanChangeTheReferenceTrailer() throws {
        let source = #"""
        \documentclass{baren}\nofiles\begin{document}\makeatletter
        {\catcode65=13 \gdef A{\def\null{Q}b}}
        \mathcode65="8000\relax
        \noindent$\ref{x}$%
        {\def\r@x{{A}{3}}$\ref{x}$}%
        \makeatother\end{document}
        """#
        let result = try compile(source, files: ["main.aux": #"\newlabel{x}{{A}{3}}"#])
        let runs = try XCTUnwrap(result.document.pages.first).runs.filter { $0.role == "math" }
        XCTAssertEqual(runs.map(\.text).joined(), "bQbQ")
        XCTAssertTrue(result.auxiliary.unresolved.isEmpty)
    }

    func testParagraphHookSeesTheDispatcherAndItsActualTrailingTokens() throws {
        let source = #"""
        \documentclass{baren}\nofiles\makeatletter
        \begin{document}
        {\def\seen{missing}%
        \everypar{\def\null#1{\edef\seen{\string#1}#1}}%
        \ref{x}Z\par
        \immediate\write16{BAR-LEGACY=\seen}}
        {\def\seen{missing}\let\savedempty\@empty
        \everypar{\def\@empty#1#2#3{\let\@empty\savedempty\edef\seen{\string#3}#3}}%
        \ref{b}Z\par
        \immediate\write16{BAR-MODERN=\seen}}
        {\edef\oldlevel{\the\currentiflevel}%
        \everypar{\edef\level{\the\numexpr\currentiflevel-\oldlevel\relax}}%
        \ref{x}Z\par
        \immediate\write16{BAR-LEVEL=\level}}
        \makeatother\end{document}
        """#
        let aux = #"""
        \newlabel{x}{{7}{4}}
        \newlabel{b}{{8}{5}{}{}{}}
        """#
        let result = try compile(source, files: ["main.aux": aux])
        XCTAssertEqual(result.document.messages.filter { $0.hasPrefix("BAR-") },
                       [#"BAR-LEGACY=\fi"#, #"BAR-MODERN=\null"#, "BAR-LEVEL=1"])
    }

    func testEveryParCanChangeTheReferenceTrailer() throws {
        let source = #"""
        \documentclass{baren}\nofiles\begin{document}\makeatletter
        {\everypar{\def\null{Q}}\ref{x}\par}%
        {\everypar{\def\null{Q}}\def\r@x{{A}{3}}\ref{x}\par}%
        \makeatother\end{document}
        """#
        let result = try compile(source, files: ["main.aux": #"\newlabel{x}{{A}{3}}"#])
        XCTAssertEqual(text(result, 0), "AQAQ")
    }

    func testReferenceRecordInstallationUsesTheSameNameContextAsLookup() throws {
        let source = #"""
        \documentclass{baren}\nofiles\def\key{\ifincsname a\else b\fi}%
        \begin{document}\ref{\key}\pageref{a}\end{document}
        """#
        let result = try compile(source, files: ["main.aux": #"\newlabel{\key}{{X}{4}}"#])
        XCTAssertEqual(text(result, 0), "X4")
        XCTAssertTrue(result.auxiliary.unresolved.isEmpty)
    }

    func testReferencePaddingUsesTheLiveEmptyCommand() throws {
        let source = #"""
        \documentclass{baren}\nofiles\begin{document}\makeatletter\noindent
        {\def\@empty{E}\ref{x}\pageref{x}}%
        {\def\@empty{E}\ref{y}\pageref{y}}%
        \ref{x}\pageref{y}%
        \makeatother\end{document}
        """#
        let aux = #"""
        \newlabel{x}{{A}{1}}
        \newlabel{y}{{B}{2}{}{}{}}
        """#
        let result = try compile(source, files: ["main.aux": aux])
        XCTAssertEqual(text(result, 0), "A1BEEE2EEEA2")
    }

    func testUnmodifiedReaderKeepsSurplusFieldsOutOfTheParagraph() throws {
        let source = #"""
        \documentclass{baren}\nofiles\begin{document}%
        \noindent\ref{x}\pageref{x}\ref{y}\pageref{y}\ref{z}\pageref{z}\ref{w}%
        \end{document}
        """#
        let aux = #"""
        \newlabel{x}{{A}{1}{}{}{}é}
        \newlabel{y}{{B}{2} X Y Z Q}
        \newlabel{z}{{C}{3}{X}{Y}é}
        \newlabel{w}{{D}{4}{}{}{}{\errmessage{not selected}}}
        """#
        let result = try compile(source, files: ["main.aux": aux])
        XCTAssertEqual(text(result, 0), "A1B2C3D")
        XCTAssertTrue(result.auxiliary.unresolved.isEmpty)
    }

    func testWrappedReaderRetainsTrailingTokensAndFieldEffects() throws {
        let source = #"""
        \documentclass{baren}\nofiles\begin{document}%
        \makeatletter\let\saved\@setref
        \def\@setref#1#2#3{\saved#1#2{#3}}%
        \ref{x}{\ref{late}}\pageref{x}\end{document}
        """#
        let aux = #"""
        \newlabel{x}{{A}{1}{{B}}{}{}{Z}}
        \newlabel{late}{{\def\null{Q}C}{2}}
        """#
        let result = try compile(source, files: ["main.aux": aux])
        XCTAssertEqual(text(result, 0), "AZCQ1Z")
        XCTAssertTrue(result.auxiliary.unresolved.isEmpty)
    }

    func testSavedSetRefWarnsAndMarksUndefinedReferences() throws {
        let source = document(#"""
        \makeatletter\let\savedref\@setref\def\@setref#1#2#3{L}%
        \savedref\relax\@firstoffive{missing}\@refundefined\makeatother
        """#)
        XCTAssertEqual(text(try compile(source), 0), "??")
        let messages = try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex": source]).messages
        XCTAssertTrue(messages.contains { $0.contains("Reference `missing' on page 1 undefined") }, "\(messages)")
        XCTAssertTrue(messages.contains { $0.contains("There were undefined references") }, "\(messages)")
    }

    func testSavedSetRefSelectsFieldsInBothLabelFormats() throws {
        let result = try compile(document(#"""
        \makeatletter
        \let\savedref\@setref\def\@setref#1#2#3{L}
        \def\old{{A}{B}}\def\modern{{C}{D}{Title}{dest}{extra}}
        \savedref\old\@firstoffive{x}\savedref\old\@secondoffive{x}%
        \savedref\modern\@firstoffive{y}\savedref\modern\@secondoffive{y}%
        \@setref\modern\@firstoffive{y}
        \makeatother
        """#))
        XCTAssertEqual(text(result, 0), "ABCDL")
    }

    func testGeneratedFileCanBeReadInTheSameJob() throws {
        let source = #"""
        \newwrite\out \newread\in
        \immediate\openout\out=\jobname-data.txt
        \def\valueA{red}\immediate\write\out{\valueA}
        \immediate\write\out{second line}\immediate\closeout\out
        \openin\in=\jobname-data.txt \read\in to \first \readline\in to \second
        \typeout{values:[\first][\second]}\closein\in
        """#
        let out = try compile(source)
        XCTAssertEqual(out.auxiliary.files, ["main-data.txt":"red\nsecond line\n"])
        XCTAssertEqual(out.document.messages, ["values:[red ][second line^^M]"])
        XCTAssertEqual(out.auxiliary.passes, 1)
    }

    func testDeferredAndImmediateWritesUseTheCorrectExpansionTime() throws {
        let body = #"""
        \newwrite\out\immediate\openout\out=late.txt
        \def\color{red}A\write\out{\thepage=\color}B
        \immediate\write\out{now=\color}
        \def\color{blue}\newpage
        \def\color{green}C\write\out{\thepage=\color}D\closeout\out
        """#
        let out = try compile(document(body))
        XCTAssertEqual(out.auxiliary.files["late.txt"], "now=red\n1=blue\n2=green\n")
        XCTAssertTrue(text(out, 0).contains("AB"))
        XCTAssertTrue(text(out, 1).contains("CD"))
    }

    func testFilenameExpansionQuotedInputAndReopening() throws {
        let source = #"""
        \def\part{side}\newwrite\out
        \immediate\openout\out="a \part.txt" \immediate\write\out{old}
        \immediate\openout\out="a \part.txt" \immediate\write\out{New}
        \immediate\closeout\out \input "a \part.txt" \relax
        """#
        let out = try compile(source)
        XCTAssertEqual(out.auxiliary.files, ["a side.txt":"New\n"])
        XCTAssertTrue(text(out, 0).contains("New"))
    }

    func testReadTokenizesBalancedLinesAndReadlinePreservesLiteralCharacters() throws {
        let source = #"""
        \newread\in \openin\in=source.txt \read\in to \grouped
        \typeout{group:[\grouped]}\begingroup\endlinechar=-1
        \global\readline\in to \literal\endgroup\typeout{literal:[\literal]}
        """#
        let out = try compile(source, files:["source.txt":"left {One\nTwo} right\n\\unknown%content {#}\n"])
        XCTAssertEqual(out.document.messages, ["group:[left {One Two} right ]", "literal:[\\unknown%content {#}]"])
    }

    func testLogOnlyStreamAndTerminalLineSeparator() throws {
        let out = try compile(#"\newlinechar=46 \immediate\write16{A.B}\immediate\write-1{C.D}\message{E.F}"#)
        XCTAssertEqual(out.document.messages, ["A\nB", "E\nF"])
        XCTAssertEqual(out.auxiliary.logOnly, ["C\nD"])
    }

    func testMessageAndBothWriteDestinationsShareTheTranscriptLimit() throws {
        for command in [#"\message{XY}"#, #"\typeout{XY}"#, #"\immediate\write-1{XY}"#, #"\immediate\write16{XY}"#] {
            let job = EngineJob(project: try ProjectInputs(files: ["main.tex": command]))
            job.io.transcriptBytes = ProjectInputs.jobLimit - 2
            XCTAssertThrowsError(try job.run("main.tex")) {
                XCTAssertTrue(String(describing: $0).contains("Stream transcript limit exceeded"))
            }
            XCTAssertEqual(job.io.transcriptBytes, ProjectInputs.jobLimit - 2)
        }
    }

    func testTwoWritersCannotSilentlyOverwriteEachOther() throws {
        XCTAssertThrowsError(try compile(#"\immediate\openout0=same.txt \immediate\openout2=same.txt "#)) {
            XCTAssertTrue(String(describing:$0).contains("same virtual file"))
        }
    }

    func testOutOfScopeStreamPathsAndTerminalInputHaveLocations() throws {
        for source in [#"\immediate\openout0=../outside "#, #"\openin0=/secret "#, #"\openin16=x "#,
                       #"\read0 to \a"#, #"\immediate\write18{echo}"#] {
            XCTAssertThrowsError(try compile(source)) { error in
                XCTAssertTrue(String(describing:error).contains("main.tex:"), String(describing:error))
            }
        }
    }

    func testReferencesInMathUseThePreviousPassAndRenderUndefinedValues() throws {
        let source = document(#"\noindent $\ref*{item}+\pageref{item}$\newpage\refstepcounter{example}\label{item}B"#)
        let first = try compile(source, limit: 1)
        XCTAssertEqual(first.auxiliary.unresolved, ["item"])
        XCTAssertTrue(first.document.pages[0].runs.map(\.text).joined().contains("??+??"))
        let settled = try compile(source)
        XCTAssertTrue(settled.auxiliary.unresolved.isEmpty)
        XCTAssertTrue(settled.document.pages[0].runs.map(\.text).joined().contains("1+2"))
    }

    func testFreshControlDataAndPageAreReadFromTheSecondPass() throws {
        let body = #"A\ref{my_key}B\pageref{my_key}C\newpage\refstepcounter{example}\label{my_key}D"#
        let first = try compile(document(body), limit:1)
        XCTAssertEqual(first.auxiliary.status, .passLimit)
        XCTAssertEqual(first.auxiliary.unresolved, ["my_key"])
        XCTAssertTrue(text(first, 0).contains("A??B??C"))
        let settled = try compile(document(body))
        XCTAssertEqual(settled.auxiliary.status, .stable)
        XCTAssertEqual(settled.auxiliary.passes, 2)
        XCTAssertEqual(settled.auxiliary.unresolved, [])
        XCTAssertTrue(text(settled, 0).contains("A1B2C"))
        XCTAssertEqual(settled.auxiliary.files["main.aux"], "\\newlabel{my_key}{{1}{2}{}{example.1}{}}\n")
        XCTAssertEqual(settled.document.pages[1].anchors.map(\.id), ["my_key"])
        XCTAssertFalse(settled.document.messages.contains { $0.contains("Undefined reference") })
    }

    func testFormattedPageAndScopedCounterValue() throws {
        let body = #"\pagenumbering{Roman}\refstepcounter{example}{\refstepcounter{example}\label{inner}}\label{outer}X\newpage Y\label{second}\ref{inner}\ref{outer}\pageref{second}"#
        let out = try compile(document(body))
        XCTAssertEqual(out.auxiliary.files["main.aux"], "\\newlabel{inner}{{2}{I}{}{example.2}{}}\n\\newlabel{outer}{{1}{I}{}{example.2}{}}\n\\newlabel{second}{{1}{II}{}{example.2}{}}\n")
        XCTAssertTrue(text(out, 1).contains("Y21II"))
    }

    func testInitialAuxiliaryAcceptsFiveAndLegacyTwoFields() throws {
        let source = #"\documentclass{baren}\nofiles\begin{document}A\ref{a}B\pageref{b}C\end{document}"#
        let aux = "\\relax\n\\newlabel{a}{{X}{iii}}\n\\newlabel{b}{{Y}{II}{Title}{anchor}{extra}}\n"
        let out = try compile(source, files:["main.aux":aux])
        XCTAssertTrue(text(out, 0).contains("AXB IIC".replacingOccurrences(of:" ",with:"")))
        XCTAssertEqual(out.auxiliary.passes, 1)
        XCTAssertEqual(out.auxiliary.files, [:])
    }

    func testStaleAndUnresolvedLabelsDoNotSurviveRebuild() throws {
        let out = try compile(document(#"A\ref{removed}B\ref{absent}C"#),
                              files:["main.aux":"\\newlabel{removed}{{7}{1}}\n"])
        XCTAssertEqual(out.auxiliary.passes, 2)
        XCTAssertEqual(out.auxiliary.unresolved, ["absent","removed"])
        XCTAssertTrue(text(out, 0).contains("A??B??C"))
    }

    func testLabelWordsAndQuestionMarksRoundTripThroughTheAuxiliaryFile() throws {
        let body = #"""
        \def\prefix{fig}\noindent A\ref{fig:  first?}B\pageref*{fig:\space first?}C\newpage
        \refstepcounter{example}\label{\prefix: first?}D%
        \refstepcounter{example}\label{fig:first?}E\ref*{fig: first?}F\ref{fig:first?}G
        """#
        let first = try compile(document(body), limit: 1)
        XCTAssertEqual(Set(first.auxiliary.unresolved), ["fig: first?", "fig:first?"])
        let out = try compile(document(body))
        XCTAssertEqual(out.auxiliary.status, .stable)
        XCTAssertTrue(out.auxiliary.unresolved.isEmpty)
        XCTAssertTrue(text(out, 0).contains("A1B2C"))
        XCTAssertTrue(text(out, 1).contains("DE1F2G"))
        XCTAssertEqual(out.document.pages[1].anchors.map(\.id), ["fig: first?", "fig:first?"])
        XCTAssertEqual(out.auxiliary.files["main.aux"],
                       "\\newlabel{fig: first?}{{1}{2}{}{example.1}{}}\n\\newlabel{fig:first?}{{2}{2}{}{example.2}{}}\n")
    }

    func testLabelSeparatorsDoNotChangeContentsLevelsOrAllowUnstableKeys() throws {
        let key = String(repeating: "a", count: 1_021) + " b?"
        let exact = try compile(document("X\\label{" + key + "}"))
        XCTAssertEqual(exact.document.pages.first?.anchors.first?.id, key)
        for (invalid, reason) in [("", "Invalid reference key length"), (key + "c", "Invalid reference key length"),
                                  (" a", "Invalid label spacing"), ("a ", "Invalid label spacing"),
                                  (#"a\space\space b"#, "Invalid label spacing"),
                                  ("a,b", "Unsupported character in reference key")] {
            XCTAssertThrowsError(try compile(document("X\\label{" + invalid + "}")), invalid) {
                XCTAssertTrue(String(describing: $0).contains(reason), "\($0)")
            }
        }
        for level in ["part one", "section?"] {
            XCTAssertThrowsError(try compile(document("X\\addcontentsline{toc}{" + level + "}{T}")), level) {
                XCTAssertTrue(String(describing: $0).contains("Unsupported character in reference key"), "\($0)")
            }
        }
    }

    func testDuplicateLabelsUseLastDefinitionAndOneDestination() throws {
        let body = #"\refstepcounter{example}\label{x}A\newpage\refstepcounter{example}\label{x}B\ref{x}"#
        let out = try compile(document(body))
        XCTAssertTrue(text(out, 1).contains("B2"))
        XCTAssertEqual(out.document.pages.flatMap(\.anchors).count, 1)
        XCTAssertEqual(out.document.messages.filter { $0.contains("multiply defined") }.count, 1)
    }

    func testAlternatingAuxiliaryFileStopsWithCycleDiagnostic() throws {
        let body = #"\makeatletter\ifcsname r@x\endcsname A\else\refstepcounter{example}\label{x}B\fi\ref{x}\makeatother"#
        let out = try compile(document(body))
        XCTAssertEqual(out.auxiliary.status, .cycle)
        XCTAssertEqual(out.auxiliary.passes, 2)
        XCTAssertTrue(out.document.messages.contains("Cross-reference cycle detected"))
        XCTAssertThrowsError(try compile(document("X"), limit:0))
        XCTAssertThrowsError(try compile(document("X"), limit:9))
    }
}
