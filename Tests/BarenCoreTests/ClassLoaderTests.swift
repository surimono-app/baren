import Foundation
import XCTest
@testable import BarenCore

final class ClassLoaderTests: XCTestCase {
    private func evaluate(_ source: String, _ files: [String:String] = [:]) throws -> EngineResult {
        var project = files
        project["main.tex"] = source
        return try TeXEngine.evaluate(entry: "main.tex", files: project)
    }

    func testLookaheadPastBothFileHooksReadsThePackageTrailer() throws {
        let files = [
            "demo.cls": "",
            "card.sty": #"""
            \DeclareOption{good}{\typeout{EOF:option}}
            \AtEndOfPackage{\typeout{EOF:end}}
            \def\third{\ifx\next\expandafter\typeout{EOF:trailer}\fi\ProcessOptions\relax}
            \def\inspect#1#2#3#4#5{\typeout{EOF:\string#1,\string#3,\string#5}%
              #1{#2}#3{#4}#5\futurelet\next\third}
            \def\look#1#2#3#4#5{#1{#2}{#3}{#4}{#5}\futurelet\next\inspect}
            \futurelet\saved\look%
            """#
        ]
        let result = try evaluate(#"""
        \documentclass{demo}
        \AddToHook{file/card.sty/after}{\typeout{EOF:file}}
        \AddToHook{file/after}{\typeout{EOF:generic}}
        \usepackage[good]{card}
        \begin{document}X\end{document}
        """#, files)
        XCTAssertEqual(result.messages.filter { $0.hasPrefix("EOF:") }, [
            #"EOF:\UseHook,\UseHook,\@expl@@@filehook@file@pop@@"#, "EOF:file", "EOF:generic",
            "EOF:trailer", "EOF:option", "EOF:end"
        ])
        XCTAssertThrowsError(try evaluate(#"""
        \documentclass{demo}\usepackage[bad]{card}
        \begin{document}X\end{document}
        """#, files)) { error in
            XCTAssertEqual((error as? EngineDiagnostic)?.reason, "Unknown option 'bad' for card.sty")
        }
    }

    func testSecondLookaheadCanProcessOptionsBeforeFileHooksRun() throws {
        let files = [
            "demo.cls": "",
            "card.sty": #"""
            \DeclareOption{good}{\typeout{EOF:option}}
            \AtEndOfPackage{\typeout{EOF:end}}
            \def\inspect{\ifx\next\UseHook\typeout{EOF:hook}\fi\ProcessOptions\relax}
            \def\look#1#2#3#4#5{#1{#2}{#3}{#4}{#5}\futurelet\next\inspect}
            \futurelet\saved\look%
            """#
        ]
        let result = try evaluate(#"""
        \documentclass{demo}
        \AddToHook{file/card.sty/after}{\typeout{EOF:file}}
        \usepackage[good]{card}
        \begin{document}X\end{document}
        """#, files)
        XCTAssertEqual(result.messages.filter { $0.hasPrefix("EOF:") }, [
            "EOF:hook", "EOF:option", "EOF:file", "EOF:end"
        ])
        XCTAssertThrowsError(try evaluate(#"""
        \documentclass{demo}\usepackage[bad]{card}
        \begin{document}X\end{document}
        """#, files)) { error in
            XCTAssertEqual((error as? EngineDiagnostic)?.reason, "Unknown option 'bad' for card.sty")
        }
    }

    func testLookingAtAFileHookDoesNotAcknowledgeUnprocessedOptions() {
        XCTAssertThrowsError(try evaluate(#"""
        \documentclass{demo}\usepackage[good]{card}
        \begin{document}X\end{document}
        """#, [
            "demo.cls": "",
            "card.sty": #"""
            \DeclareOption{good}{\relax}
            \def\look#1#2#3#4#5{#1{#2}{#3}{#4}{#5}\futurelet\next\relax}
            \futurelet\saved\look%
            """#
        ])) { error in
            XCTAssertEqual((error as? EngineDiagnostic)?.reason, "Unprocessed package option 'good' for card.sty")
        }
    }

    func testProcessOptionsAtEndOfReplayedFileRestoreStillReportsUnknownOption() {
        XCTAssertThrowsError(try evaluate(#"""
        \documentclass{demo}\usepackage[bad]{card}
        \begin{document}X\end{document}
        """#, [
            "demo.cls": "",
            "card.sty": #"""
            \AtEndOfPackage{\errmessage{end hook executed too early}}
            \def\look#1#2#3#4#5{#1{#2}{#3}{#4}{#5}\ProcessOptions}
            \futurelet\saved\look%
            """#
        ])) { error in
            XCTAssertEqual((error as? EngineDiagnostic)?.reason, "Unknown option 'bad' for card.sty")
        }
    }

    func testIfNextCharAtPackageEndSkipsASpaceBeforeFileRestore() throws {
        for suffix in ["%", " %"] {
            let result = try evaluate(#"""
            \documentclass{demo}\usepackage{card}
            \begin{document}X\end{document}
            """#, [
                "demo.cls": "",
                "card.sty": #"""
                \AtEndOfPackage{\typeout{EOF:end}}
                \@ifnextchar\@expl@@@filehook@file@pop@assign@@nnnn{\typeout{EOF:yes}}{\typeout{EOF:no}}
                """# + suffix
            ])
            XCTAssertEqual(result.messages.filter { $0.hasPrefix("EOF:") }, ["EOF:yes", "EOF:end"])
        }
    }

    func testPackageEndLookaheadCanEndTheCallingFileAfterItsCurrentLine() throws {
        let result = try evaluate(#"""
        \documentclass{demo}
        \usepackage{outer}
        \typeout{EOF:main}
        \begin{document}X\end{document}
        """#, [
            "demo.cls": "",
            "outer.sty": #"""
            \AtEndOfPackage{\typeout{EOF:end-outer}}
            \RequirePackage{card}\relax\typeout{EOF:same-line}
            \typeout{EOF:later-line}
            """#,
            "card.sty": #"""
            \AtEndOfPackage{\typeout{EOF:end-card}}
            \def\look{\typeout{EOF:\CurrentFile-\number\inputlineno}\endinput}
            \futurelet\saved\look%
            """#
        ])
        XCTAssertEqual(result.messages.filter { $0.hasPrefix("EOF:") }, [
            "EOF:card.sty-2", "EOF:end-card", "EOF:same-line", "EOF:end-outer", "EOF:main"
        ])
    }

    func testOptionProcessingInTheLookaheadPrecedesEndHooks() {
        XCTAssertThrowsError(try evaluate(#"""
        \documentclass{demo}\usepackage[bad]{card}
        \begin{document}X\end{document}
        """#, [
            "demo.cls": "",
            "card.sty": #"""
            \AtEndOfPackage{\errmessage{end hook executed too early}}
            \def\look{\ProcessOptions\relax}\futurelet\saved\look%
            """#
        ])) { error in
            XCTAssertEqual((error as? EngineDiagnostic)?.reason, "Unknown option 'bad' for card.sty")
        }
    }

    func testFutureletAtPhysicalPackageEndExposesTheFileRestoreAndRunsEachHookOnce() throws {
        let result = try evaluate(#"""
        \documentclass{demo}
        \AddToHook{file/card.sty/after}{\typeout{EOF:file-\CurrentFile}}
        \AddToHook{package/card/after}{\typeout{EOF:package}}
        \usepackage{card}\typeout{EOF:caller}
        \begin{document}X\end{document}
        """#, [
            "demo.cls": "",
            "card.sty": #"""
            \AtEndOfPackage{\typeout{EOF:end}}
            \def\peek#1{\ifx\saved\@expl@@@filehook@file@pop@assign@@nnnn
              \typeout{EOF:match}\fi\typeout{EOF:\string#1}#1}
            \def\CurrentFile{changed.sty}
            \futurelet\saved\peek%
            """#
        ])
        XCTAssertEqual(result.messages.filter { $0.hasPrefix("EOF:") }, [
            "EOF:match", #"EOF:\@expl@@@filehook@file@pop@assign@@nnnn"#, "EOF:file-card.sty",
            "EOF:end", "EOF:package", "EOF:caller"
        ])
    }

    func testFutureletAtEndOfNestedLoadKeepsEachFileName() throws {
        let result = try evaluate(#"""
        \documentclass{demo}\typeout{EOF:caller-\CurrentFile}
        \begin{document}X\end{document}
        """#, [
            "demo.cls": #"""
            \def\look{\ifx\saved\@expl@@@filehook@file@pop@assign@@nnnn
                \typeout{EOF:next-\CurrentFile}\fi}
            \RequirePackage{child}\typeout{EOF:back-\CurrentFile}
            \futurelet\saved\look%
            """#,
            "child.sty": #"\futurelet\saved\look%"#
        ])
        XCTAssertEqual(result.messages.filter { $0.hasPrefix("EOF:") }, [
            "EOF:next-child.sty", "EOF:back-demo.cls", "EOF:next-demo.cls", "EOF:caller-"
        ])
    }

    func testFutureletAtEndOfOptionBodyStillStopsAtTheInternalBoundary() throws {
        XCTAssertThrowsError(try evaluate(#"""
        \documentclass{demo}
        \usepackage[one]{card}
        \begin{document}X\end{document}
        """#, [
            "demo.cls": "",
            "card.sty": #"\DeclareOption{one}{\futurelet\saved\relax}\ProcessOptions\relax"#
        ])) { error in
            XCTAssertEqual((error as? EngineDiagnostic)?.reason, "Incomplete futurelet lookahead at loader boundary")
        }
    }

    func testManualFilenameContextHasItsOwnIdentityAndRestoresTheActualInput() throws {
        let result = try evaluate(#"""
        \documentclass{demo}
        \NewHook{packet}\def\Flavor{card}
        \usepackage{paperkit}
        \UseHook{packet}\RemoveFromHook{packet}[skin-card]\UseHook{packet}
        \begin{document}X\end{document}
        """#, [
            "demo.cls": "",
            "paperkit.sty": #"""
            \def\report#1{\typeout{FILE:#1=\@currname.\@currext|\CurrentFile|\@currnamestack|\@kernel@currpathstack}%
            \typeout{FILE:l3=\csname g_file_curr_name_str\endcsname|\csname g_file_curr_ext_str\endcsname}}
            \AddToHook{packet}{\typeout{FILE:outside}}
            \@pushfilename\edef\@currname{skin-\Flavor}\edef\@currext{sto}
            \report{before}
            \AddToHook{packet}[.]{\typeout{FILE:explicit}}
            \AddToHook{packet}{\typeout{FILE:implicit}}
            \RequirePackage{thinleaf}
            \InputIfFileExists{\@currname.\@currext}{}{\errmessage{Missing input}}
            \report{return}\@popfilename\report{after}
            """#,
            "thinleaf.sty": #"\report{thin}"#,
            "skin-card.sto": #"\report{skin}"#
        ])
        XCTAssertEqual(result.messages.filter { $0.hasPrefix("FILE:") }, [
            "FILE:before=skin-card.sto|paperkit.sty|{paperkit}{sty}{11}{}{}{12}|{}{}",
            "FILE:l3=skin-card|.sty",
            "FILE:thin=thinleaf.sty|thinleaf.sty|{skin-card}{sto}{11}{paperkit}{sty}{11}{}{}{12}|{}{}{}",
            "FILE:l3=thinleaf|.sto",
            "FILE:skin=skin-card.sto|skin-card.sto|{paperkit}{sty}{11}{}{}{12}|{}{}",
            "FILE:l3=skin-card|.sty",
            "FILE:return=skin-card.sto|paperkit.sty|{paperkit}{sty}{11}{}{}{12}|{}{}",
            "FILE:l3=skin-card|.sty",
            "FILE:after=paperkit.sty|paperkit.sty|{}{}{12}|{}",
            "FILE:l3=paperkit|.",
            "FILE:outside", "FILE:explicit", "FILE:implicit", "FILE:outside"
        ])
    }

    func testManualFilenameContextRestoresAtSyntaxPathsAndWrappers() throws {
        let result = try evaluate(#"""
        \documentclass{demo}\makeatletter
        \def\@currpath{outer/}
        \let\savepush\@pushfilename \let\savepop\@popfilename
        \def\@pushfilename{\typeout{FILE:push}\savepush}
        \def\@popfilename{\savepop\typeout{FILE:pop}}
        \def\run{\@pushfilename\def\@currname{parent}\def\@currext{cfg}%
          \def\@currpath{inner/}%
          \@pushfilename\def\@currname{child}\def\@currext{sty}%
          \makeatother\typeout{FILE:child=\@kernel@currpathstack|\the\catcode64|\the\catcode58}%
          \@popfilename
          \typeout{FILE:parent=\@currname.\@currext|\@currpath|\the\catcode64|\the\catcode58}%
          \@popfilename}
        \ExplSyntaxOn\run
        \typeout{FILE:outer=\@currpath|\the\catcode64|\the\catcode58}
        \ExplSyntaxOff\let\@pushfilename\savepush\let\@popfilename\savepop
        \makeatother\begin{document}X\end{document}
        """#, ["demo.cls": ""])
        XCTAssertEqual(result.messages.filter { $0.hasPrefix("FILE:") }, [
            "FILE:push", "FILE:push", "FILE:child={inner/}{outer/}|12|12",
            "FILE:pop", "FILE:parent=parent.cfg|inner/|11|12",
            "FILE:pop", "FILE:outer=outer/|11|11"
        ])
    }

    func testPackageWrappersRunWhenNestedAndWhenTheDefiningPackageCloses() throws {
        let result = try evaluate(#"""
        \documentclass{demo}\usepackage{outer}
        \makeatletter\let\@pushfilename\savepush\let\@popfilename\savepop
        \typeout{FILE:return=\@currname.\@currext|\CurrentFile}
        \makeatother\begin{document}X\end{document}
        """#, [
            "demo.cls": "",
            "outer.sty": #"""
            \let\savepush\@pushfilename \let\savepop\@popfilename
            \def\@pushfilename{\typeout{FILE:in=\@currname}\savepush}
            \def\@popfilename{\savepop\typeout{FILE:out=\@currname}}
            \AtEndOfPackage{\typeout{FILE:end=\@currname}}
            \RequirePackage{inner}
            """#,
            "inner.sty": #"\typeout{FILE:input=\@currname|\CurrentFile}"#
        ])
        XCTAssertEqual(result.messages.filter { $0.hasPrefix("FILE:") }, [
            "FILE:in=outer", "FILE:input=inner|inner.sty", "FILE:out=outer",
            "FILE:end=outer", "FILE:out=", "FILE:return=.|"
        ])
    }

    func testFileHooksBracketOnlyThePhysicalReadAndPrecedeThePackageEndHook() throws {
        let result = try evaluate(#"""
        \documentclass{demo}
        \AddToHook{file/before}{\typeout{FILE:before=\CurrentFile}}
        \AddToHook{file/after}{\typeout{FILE:after=\CurrentFile}}
        \AddToHook{file/paperkit.sty/before}{\typeout{FILE:open-package}}
        \AddToHook{file/paperkit.sty/after}{\typeout{FILE:close-package}}
        \AddToHook{file/skin.sto/before}{\typeout{FILE:open-style}}
        \AddToHook{file/skin.sto/after}{\typeout{FILE:close-style}}
        \usepackage{paperkit}
        \RemoveFromHook{file/before}[*]\RemoveFromHook{file/after}[*]
        \begin{document}X\end{document}
        """#, [
            "demo.cls": "",
            "paperkit.sty": #"""
            \AtEndOfPackage{\typeout{FILE:package-end=\CurrentFile}}
            \InputIfFileExists{absent.sto}{}{\typeout{FILE:missing=\CurrentFile}}
            \InputIfFileExists{skin.sto}{\typeout{FILE:yes=\CurrentFile}}{}
            \typeout{FILE:back=\CurrentFile}
            """#,
            "skin.sto": #"\typeout{FILE:body=\CurrentFile}\endinput"#
        ])
        XCTAssertEqual(result.messages.filter { $0.hasPrefix("FILE:") }, [
            "FILE:before=paperkit.sty", "FILE:open-package", "FILE:missing=paperkit.sty",
            "FILE:yes=skin.sto", "FILE:before=skin.sto", "FILE:open-style", "FILE:body=skin.sto",
            "FILE:close-style", "FILE:after=skin.sto", "FILE:back=paperkit.sty",
            "FILE:close-package", "FILE:after=paperkit.sty", "FILE:package-end=paperkit.sty"
        ])
    }

    func testFileEndRestoresTheFrozenNameBeforeAfterHooksAndThenTheCaller() throws {
        let result = try evaluate(#"""
        \documentclass{demo}
        \def\report#1{\typeout{FILE:#1=\CurrentFile|\CurrentFilePath|\CurrentFileUsed|\CurrentFilePathUsed}}
        \def\observe#1{\typeout{FILE:next=\string#1}\report{seen}#1}
        \AddToHook{file/after}{\report{after}\afterassignment\observe}
        \InputIfFileExists{dir/use.sto}{}{}
        \RemoveFromHook{file/after}[*]\report{return}
        \begin{document}X\end{document}
        """#, [
            "demo.cls": "",
            "dir/use.sto": #"""
            \def\CurrentFile{wrong}\def\CurrentFilePath{path}
            \def\CurrentFileUsed{used}\def\CurrentFilePathUsed{upath}
            \afterassignment\observe
            """#
        ])
        // The body callback sees just the first of four assignments. The
        // hook callback sees the shortened stack but not the restored caller.
        XCTAssertEqual(result.messages.filter { $0.hasPrefix("FILE:") }, [
            #"FILE:next=\tl_set:Nn"#, "FILE:seen=wrong|path|used|dir",
            "FILE:after=use.sto|dir|use.sto|dir",
            #"FILE:next=\tl_set:Nn"#, "FILE:seen=use.sto|dir|use.sto|dir",
            "FILE:return=|||"
        ])
    }

    func testSpecificFileHookObservesSuccessCodeSnapshotAndDoesNotLeakAfterassignment() throws {
        let result = try evaluate(#"""
        \documentclass{demo}
        \def\tapped{\ifdefined\probe\errmessage{late}\fi\typeout{FILE:hook=\CurrentFile}}
        \AddToHook{file/alias.sto/after}{\afterassignment\tapped}
        \usepackage{outer}
        \begin{document}X\end{document}
        """#, [
            "demo.cls": "",
            "outer.sty": #"""
            \def\alias{alias.sto}
            \InputIfFileExists{use.sto}{\def\CurrentFile{\alias}}{}
            \def\probe{one}\typeout{FILE:return=\CurrentFile}
            """#,
            "use.sto": #"\def\alias{changed}\def\CurrentFile{wrong}"#
        ])
        XCTAssertEqual(result.messages.filter { $0.hasPrefix("FILE:") }, [
            "FILE:hook=alias.sto", "FILE:return=outer.sty"
        ])
    }

    func testSpecificAfterAssignmentObservesThePreambleHookCompilerBeforeGenericCode() throws {
        let result = try evaluate(#"""
        \documentclass{demo}
        \def\tap#1{\typeout{FILE:next=\string#1|\CurrentFile}#1}
        \AddToHook{file/part.sto/after}{\afterassignment\tap}
        \InputIfFileExists{part.sto}{}{}
        \AddToHook{file/after}{\typeout{FILE:generic=\CurrentFile}}
        \InputIfFileExists{part.sto}{}{}
        \AddToHook{file/after}[label]{\typeout{FILE:label=\CurrentFile}}
        \InputIfFileExists{part.sto}{}{}
        \RemoveFromHook{file/after}[*]
        \begin{document}\InputIfFileExists{part.sto}{}{}X\end{document}
        """#, ["demo.cls": "", "part.sto": #"\relax"#])
        // Until begin-document the kernel compiles the generic file hook on
        // demand. In the body the next assignment is the stack pop instead.
        XCTAssertEqual(result.messages.filter { $0.hasPrefix("FILE:") }, [
            #"FILE:next=\fi:|part.sto"#,
            #"FILE:next=\fi:|part.sto"#, "FILE:generic=part.sto",
            #"FILE:next=\cs_set_eq:NN|part.sto"#, "FILE:generic=part.sto", "FILE:label=part.sto",
            #"FILE:next=\tl_set:Nn|part.sto"#
        ])
    }

    func testPreambleFileHookCallbacksSeeLiveTopLevelAndAlreadySelectedLabelPool() throws {
        let result = try evaluate(#"""
        \documentclass{demo}
        \def\tap{\AddToHook{file/after}{\typeout{FILE:top}}\AddToHook{file/after}[late]{\typeout{FILE:late}}}
        \AddToHook{file/part.sto/after}{\afterassignment\tap}
        \InputIfFileExists{part.sto}{}{}
        \RemoveFromHook{file/after}[*]
        \AddToHook{file/after}[early]{\typeout{FILE:early}}
        \InputIfFileExists{part.sto}{}{}
        \RemoveFromHook{file/after}[*]
        \begin{document}X\end{document}
        """#, ["demo.cls": "", "part.sto": #"\relax"#])
        // Without labels the hook has already been compiled when tap runs.
        // With labels the callback precedes the copy of the label pool.
        XCTAssertEqual(result.messages.filter { $0.hasPrefix("FILE:") }, [
            "FILE:top", "FILE:top", "FILE:late", "FILE:early"
        ])
    }

    func testObserversCanJoinAnAlreadyNestedFileStack() throws {
        let result = try evaluate(#"""
        \documentclass{demo}
        \ExplSyntaxOn
        \cs_new:Npn\showstack{\seq_map_inline:Nn\g__filehook_input_file_seq
            {\typeout{FILE:stack=\tl_item:nn{##1}{2}}}}
        \ExplSyntaxOff
        \usepackage{outer}
        \showstack
        \begin{document}X\end{document}
        """#, [
            "demo.cls": "",
            "outer.sty": #"\showstack\InputIfFileExists{use.sto}{}{}\showstack"#,
            "use.sto": #"\showstack"#
        ])
        XCTAssertEqual(result.messages.filter { $0.hasPrefix("FILE:") }, [
            "FILE:stack=outer.sty", "FILE:stack=",
            "FILE:stack=outer.sty", "FILE:stack=outer.sty", "FILE:stack=",
            "FILE:stack=outer.sty", "FILE:stack="
        ])
    }

    func testSuccessCodeAndNestedInputsSeeTheirOwnPhysicalFilenames() throws {
        let result = try evaluate(#"""
        \documentclass{demo}
        \def\report#1{\typeout{FILE:#1=\CurrentFile|\CurrentFilePath|\CurrentFileUsed|\CurrentFilePathUsed}}
        \InputIfFileExists{outer/first.cfg}{\report{yes}}{\errmessage{Missing first}}
        \report{final}
        \begin{document}X\end{document}
        """#, [
            "demo.cls": "",
            "outer/first.cfg": #"""
            \report{first}
            \InputIfFileExists{second.sto}{\report{nested}}{}
            \InputIfFileExists{nothing.sto}{}{\report{missing}}
            \report{again}
            """#,
            "second.sto": #"\report{second}"#
        ])
        XCTAssertEqual(result.messages.filter { $0.hasPrefix("FILE:") }, [
            "FILE:yes=first.cfg|outer|first.cfg|outer", "FILE:first=first.cfg|outer|first.cfg|outer",
            "FILE:nested=second.sto||second.sto|", "FILE:second=second.sto||second.sto|",
            "FILE:missing=first.cfg|outer|first.cfg|outer", "FILE:again=first.cfg|outer|first.cfg|outer",
            "FILE:final=|||"
        ])
    }

    func testFilenameWrappersObserveTheBackendLoadAtDocumentEntry() throws {
        let result = try evaluate(#"""
        \documentclass{demo}\makeatletter
        \let\savepush\@pushfilename \let\savepop\@popfilename
        \def\@pushfilename{\typeout{FILE:push}\savepush}
        \def\@popfilename{\savepop\typeout{FILE:pop}}
        \makeatother
        \begin{document}X\end{document}
        """#, [
            "demo.cls": "",
            "l3backend-dvips.def": #"""
            \ProvidesExplFile{l3backend-dvips.def}{2025-01-01}{}{Test backend}
            \typeout{FILE:backend=\CurrentFile}
            \ExplSyntaxOff
            """#
        ])
        XCTAssertEqual(result.messages.filter { $0.hasPrefix("FILE:") },
                       ["FILE:push", "FILE:backend=l3backend-dvips.def", "FILE:pop"])
    }

    func testFileLoadCannotSilentlySkipAnOverriddenPushOrPop() throws {
        for override in [#"\def\@pushfilename{}"#, #"\let\@popfilename\relax"#] {
            XCTAssertThrowsError(try evaluate(#"""
            \documentclass{demo}\usepackage{outer}\begin{document}X\end{document}
            """#, ["demo.cls": "", "outer.sty": override + #"\RequirePackage{inner}"#, "inner.sty": ""])) {
                XCTAssertTrue(String(describing: $0).contains("filename"), String(describing: $0))
            }
        }
    }

    func testManualFilenameCannotPopTheEnclosingPackageOrEscapeItsPreamble() throws {
        let body = #"\documentclass{demo}\usepackage{paperkit}\begin{document}X\end{document}"#
        for code in [#"\@popfilename"#, #"\@pushfilename\def\@currname{orphan}"#] {
            XCTAssertThrowsError(try evaluate(body, ["demo.cls": "", "paperkit.sty": code])) {
                XCTAssertTrue(String(describing: $0).contains("filename"), String(describing: $0))
            }
        }
        XCTAssertThrowsError(try evaluate(#"""
        \documentclass{demo}\begin{document}\makeatletter
        \@pushfilename\def\@currname{late}\@popfilename\end{document}
        """#, ["demo.cls": ""])) {
            XCTAssertTrue(String(describing: $0).contains("preamble"), String(describing: $0))
        }
    }

    func testNestedPackageSavesTheLiveFilenamePathAndExtension() throws {
        let result = try evaluate(#"""
        \documentclass{demo}\usepackage{paperkit}
        \makeatletter
        \typeout{FILE:done[\@currname.\@currext|\@currpath|\@currnamestack|\@kernel@currpathstack]}
        \makeatother\begin{document}X\end{document}
        """#, [
            "demo.cls": "",
            "paperkit.sty": #"""
            \def\Flavor{custom}\def\@currname{\Flavor}\def\@currext{cfg}\def\@currpath{folder/}
            \RequirePackage{thinleaf}\def\Flavor{changed}
            \typeout{FILE:after[\@currname.\@currext|\@currpath|\@currnamestack|\@kernel@currpathstack]}
            """#,
            "thinleaf.sty": #"""
            \typeout{FILE:inner[\@currname.\@currext|\@currpath|\@currnamestack|\@kernel@currpathstack]}
            \typeout{FILE:expl[\csname g_file_curr_name_str\endcsname|\csname g_file_curr_ext_str\endcsname]}
            """#
        ])
        XCTAssertEqual(result.messages.filter { $0.hasPrefix("FILE:") }, [
            "FILE:inner[thinleaf.sty||{custom}{cfg}{11}{}{}{12}|{folder/}{}]",
            "FILE:expl[thinleaf|.cfg]",
            "FILE:after[custom.cfg|folder/|{}{}{12}|{}]",
            "FILE:done[.|||]"
        ])
    }

    func testExternalFilesCanDefineLinkCommandsWithoutImplicitDocumentShortcuts() throws {
        // LaTeX sees all three names as undefined before the package defines
        // them. In particular a saved undefined meaning must stay undefined.
        let definitions = #"""
        \typeout{NAV:link=\meaning\hyperlink}
        \typeout{NAV:href=\meaning\href}
        \typeout{NAV:target=\meaning\hypertarget}
        \ifdefined\hyperlink\typeout{NAV:defined}\else\typeout{NAV:absent}\fi
        \ifcsname hyperlink\endcsname\typeout{NAV:cs-yes}\else\typeout{NAV:cs-no}\fi
        \ifx\hyperlink\@undefined\typeout{NAV:undefined}\fi
        \let\savedlink\hyperlink
        \newcommand{\hyperlink}[2]{(#2)}
        \providecommand{\href}[2]{[#2]}
        \providecommand{\hypertarget}[2]{#2}
        \ifdefined\savedlink\typeout{NAV:saved}\else\typeout{NAV:saved-undefined}\fi
        """#
        let body = #"""
        \begin{document}
        \typeout{NAV:\href{u}{A}\hypertarget{p}{B}\hyperlink{p}{C}}
        X\end{document}
        """#
        for (preamble, files) in [
            (#"\documentclass{demo}"#, ["demo.cls": definitions]),
            (#"\documentclass{demo}\usepackage{links}"#, ["demo.cls": "", "links.sty": definitions])
        ] {
            let doc = try evaluate(preamble + body, files)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("NAV:") }, [
                "NAV:link=undefined", "NAV:href=undefined", "NAV:target=undefined",
                "NAV:absent", "NAV:cs-no", "NAV:undefined", "NAV:saved-undefined", "NAV:[A]B(C)"
            ])
        }
    }

    func testNestedPackageSeesTheActualClassDefinitionAndTheDocumentKeepsIt() throws {
        let doc = try evaluate(#"\documentclass{demo}\begin{document}\typeout{NAV:\hyperlink{a}{b}}X\end{document}"#, [
            "demo.cls": #"\newcommand\hyperlink[2]{#2}\RequirePackage{inner}"#,
            "inner.sty": #"""
            \let\saved\hyperlink
            \providecommand\hyperlink[2]{wrong}
            \renewcommand\hyperlink[2]{[\saved{#1}{#2}]}
            """#
        ])
        XCTAssertTrue(doc.messages.contains("NAV:[b]"))
    }

    func testExternalLinkChecksRejectMissingAndDuplicateDefinitions() throws {
        for (source, reason) in [
            (#"\hyperlink{x}{Y}"#, #"Undefined control sequence \hyperlink"#),
            (#"\renewcommand\hyperlink[2]{#2}"#, #"Undefined control sequence: \hyperlink"#),
            (#"\newcommand\hyperlink[2]{#2}\newcommand\hyperlink[2]{#1}"#, #"Control sequence already defined: \hyperlink"#)
        ] {
            XCTAssertThrowsError(try evaluate(#"\documentclass{demo}\begin{document}X\end{document}"#,
                ["demo.cls": source])) { error in
                XCTAssertTrue(String(describing: error).contains(reason), String(describing: error))
            }
        }
    }

    func testDocumentLinksReturnAfterTheLoaderUnlessTheClassCreatedABinding() throws {
        let doc = try evaluate(#"""
        \documentclass{demo}
        \ifdefined\hyperlink\typeout{NAV:document}\fi
        \begin{document}\href{https://example.org}{Link}\end{document}
        """#, ["demo.cls": #"\ifcsname href\endcsname\typeout{NAV:unexpected}\fi"#])
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("NAV:") }, ["NAV:document"])
        XCTAssertTrue(doc.events.contains {
            if case .link("https://example.org", "Link", _) = $0 { return true }
            return false
        })

        // Unlike ifcsname, a plain csname really assigns relax. The loader
        // must not erase a binding made by class code when its file closes.
        let saved = try evaluate(#"""
        \documentclass{demo}\begin{document}
        \ifx\href\relax\typeout{NAV:relax}\fi X\end{document}
        """#, ["demo.cls": #"\expandafter\ifx\csname href\endcsname\relax\fi"#])
        XCTAssertTrue(saved.messages.contains("NAV:relax"))
        XCTAssertThrowsError(try evaluate(#"\documentclass{baren}\usepackage{links}"#,
            ["links.sty": #"\newcommand\href[2]{#2}"#])) { error in
            XCTAssertTrue(String(describing: error).contains(#"already defined: \href"#))
        }
    }

    func testRawOptionsRetainSpacingAndExpandJustTheLeadingTokenOfEachList() throws {
        let source = #"""
        \def\outervalue{outer}\def\pick{\outervalue}\def\arg#1{choice-#1}
        \PassOptionsToClass{before}{trial}
        \documentclass[\pick, a = {b, c},,d]{trial}
        \PassOptionsToPackage{\arg{Y}, \pick}{details}
        \PassOptionsToPackage{}{details}
        \usepackage[ \pick,k = {x,y}]{details}
        \begin{document}X\end{document}
        """#
        let doc = try evaluate(source, [
            "trial.cls": #"""
            \expandafter\let\expandafter\record\csname @raw@opt@trial.cls\endcsname
            \typeout{RAW-CLASS=[\meaning\record]}
            \typeout{RAW-GLOBAL=[\meaning\@raw@classoptionslist]}
            \DeclareOption*{}\ProcessOptions\relax
            """#,
            "details.sty": #"""
            \expandafter\let\expandafter\record\csname @raw@opt@details.sty\endcsname
            \typeout{RAW-PACKAGE=[\meaning\record]}
            \DeclareOption*{}\ProcessOptions\relax
            """#
        ])
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("RAW-") }, [
            #"RAW-CLASS=[macro:->before,\outervalue , a = {b, c},,d]"#,
            #"RAW-GLOBAL=[macro:->\pick , a = {b, c},,d]"#,
            #"RAW-PACKAGE=[macro:->choice-Y, \pick ,, \pick ,k = {x,y}]"#
        ])
    }

    func testRawRecordsPreserveActiveTokensAndInheritanceAndPathSnapshots() throws {
        let source = #"""
        \documentclass{trial}
        \catcode33=13\relax
        \def!{active}
        \PassOptionsToPackage{!A,!B}{outerpkg}
        \PassOptionsToPackage{path}{folder/pending}
        \PassOptionsToPackage{base}{pending}
        \usepackage[local]{outerpkg}
        \makeatletter
        \typeout{RAW-PATH=[\csname @raw@opt@folder/pending.sty\endcsname]}
        \typeout{RAW-BASE=[\csname @raw@opt@pending.sty\endcsname]}
        \begin{document}X\end{document}
        """#
        let doc = try evaluate(source, [
            "trial.cls": #"\ProvidesClass{trial}"#,
            "outerpkg.sty": #"""
            \DeclareOption*{}\ProcessOptions\relax
            \RequirePackageWithOptions{nested}
            """#,
            "nested.sty": #"""
            \expandafter\let\expandafter\record\csname @raw@opt@nested.sty\endcsname
            \typeout{RAW-INHERITED=[\meaning\record]}
            \DeclareOption*{}\ProcessOptions\relax
            """#
        ])
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("RAW-") }, [
            "RAW-INHERITED=[macro:->activeA,!B,local,]", "RAW-PATH=[path]", "RAW-BASE=[base]"
        ])
    }

    func testKeyOptionProcessingAndReloadUseTheSamePublicRawList() throws {
        let doc = try evaluate(#"""
        \def\currentchoice{a=12}
        \documentclass{trial}
        \usepackage[\currentchoice]{keys}
        \usepackage[a=51]{keys}
        \makeatletter\typeout{RAW-AFTER=[\csname @raw@opt@keys.sty\endcsname]}
        \begin{document}X\end{document}
        """#, [
            "trial.cls": #"\ProvidesClass{trial}"#,
            "keys.sty": #"""
            \def\currentchoice{a=21}
            \DeclareKeys[m]{a.code={\typeout{RAW-VALUE=#1}}}
            \ProcessKeyOptions[m]
            """#
        ])
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("RAW-") }, [
            "RAW-VALUE=12", "RAW-VALUE=51", "RAW-AFTER=[a=51]"
        ])
    }

    func testLegacyShipoutPackageIsSubstitutedOnceAtTheRealFilename() throws {
        let files = [
            "atbegshi.sty": #"\theMissingSubstitution"#,
            "atbegshi-ltx.sty": #"""
            \ProvidesPackage{atbegshi-ltx}[2021/01/10 v1.0c]
            \let\AtBeginShipoutBox\ShipoutBox
            \typeout{LOADED=\@currname:\number\AtBeginShipoutBox}
            """#
        ]
        for (names, old) in [("atbegshi,atbegshi-ltx", true), ("atbegshi-ltx,atbegshi", false),
                             ("atbegshi", true), ("atbegshi-ltx", false)] {
            let source = #"""
            \documentclass{baren}
            \usepackage{\#(names)}
            \makeatletter
            \@ifpackageloaded{atbegshi}{\typeout{OLD=yes}}{\typeout{OLD=no}}
            \@ifpackageloaded{atbegshi-ltx}{\typeout{ACTUAL=yes}}{\typeout{ACTUAL=no}}
            \typeout{OPTIONS=[\csname opt@atbegshi-ltx.sty\endcsname]}
            \makeatother\begin{document}X\end{document}
            """#
            for profile in [BarenEngineProfile.standard, .pdfTeX, .dvi] {
                var inputs = files
                inputs["main.tex"] = source
                let result = try TeXEngine.evaluate(entry: "main.tex", files: inputs, engineProfile: profile)
                XCTAssertEqual(result.inputs, ["main.tex", "atbegshi-ltx.sty"])
                XCTAssertEqual(result.messages, ["LOADED=atbegshi-ltx:44", old ? "OLD=yes" : "OLD=no", "ACTUAL=yes", "OPTIONS=[]"])
            }
        }
        for options in [#"\usepackage[foo]{atbegshi}"#,
                        #"\PassOptionsToPackage{foo}{atbegshi}\usepackage{atbegshi}"#,
                        #"\PassOptionsToPackage{foo}{atbegshi-ltx}\usepackage{atbegshi}"#] {
            var inputs = files
            inputs["main.tex"] = #"\documentclass{baren}"# + options + #"\begin{document}X\end{document}"#
            for profile in [BarenEngineProfile.standard, .pdfTeX, .dvi] {
                XCTAssertThrowsError(try TeXEngine.evaluate(entry: "main.tex", files: inputs, engineProfile: profile)) {
                    XCTAssertTrue(String(describing: $0).contains("foo"), String(describing: $0))
                }
            }
        }
    }

    func testPDFFormatSubstitutionDoesNotChangeJapanesePackageSelection() throws {
        let files = [
            "main.tex": #"\documentclass{baren}\usepackage{atbegshi}\begin{document}X\end{document}"#,
            "atbegshi.sty": #"\ProvidesPackage{atbegshi}"#,
            "atbegshi-ltx.sty": #"\unexpectedFormatSubstitution"#
        ]
        for profile in [BarenEngineProfile.pTeX, .upTeX] {
            let result = try TeXEngine.evaluate(entry: "main.tex", files: files, engineProfile: profile)
            XCTAssertEqual(result.inputs, ["main.tex", "atbegshi.sty"])
        }
    }

    func testPassingOptionsAfterShipoutPackageUsesTheRequestedRecord() throws {
        let files = ["atbegshi-ltx.sty": #"\ProvidesPackage{atbegshi-ltx}"#]
        let before = #"\documentclass{baren}\usepackage{atbegshi}\PassOptionsToPackage{foo}"#
        let after = #"""
        \usepackage[foo]{atbegshi}\makeatletter
        \typeout{OPTIONS=\csname opt@atbegshi.sty\endcsname/\csname opt@atbegshi-ltx.sty\endcsname}
        \newbox\probe\typeout{BOX=\number\probe}
        \makeatother\begin{document}X\end{document}
        """#
        let result = try evaluate(before + "{atbegshi}" + after, files)
        XCTAssertEqual(result.messages, ["OPTIONS=,foo/,foo", "BOX=52"])
        XCTAssertThrowsError(try evaluate(before + "{atbegshi-ltx}" + after, files)) {
            XCTAssertTrue(String(describing: $0).contains("Option clash"), String(describing: $0))
        }
    }

    func testClassAndPackageCodeCanCallReplaceAndRetireOptionHandlers() throws {
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/option-handlers")
        let main = try String(contentsOf: fixture.appendingPathComponent("main.tex"), encoding: .utf8)
        let style = try String(contentsOf: fixture.appendingPathComponent("livehandlers.sty"), encoding: .utf8)
        let result = try evaluate(main.replacingOccurrences(of: "{article}", with: "{baren}"), ["livehandlers.sty": style])
        XCTAssertEqual(result.messages.filter { $0.hasPrefix("OPT-") }, [
            "OPT-DECLARED=[,blue,green]", "OPT-BLUE=[]:value-ok", "OPT-GREEN=original",
            "OPT-GREEN=live", "OPT-ABSENT=relax", "OPT-BLUE=[blue]:value-ok", "OPT-GREEN=live",
            "OPT-WILDCARD=[unknown]", "OPT-RETIRED=relax", "OPT-EXTRA=[extra]"
        ])
    }

    func testTraditionalKeyConsumersCanReadFileOptionsAndEndHookConsumesSentinelOnce() throws {
        let source = #"\documentclass[alpha,beta]{c}\PassOptionsToPackage{first}{keys}\usepackage[second,first]{keys}\begin{document}X\end{document}"#
        let files = [
            "c.cls": #"\DeclareOption*{}\ProcessOptions"#,
            "keys.sty": #"\typeout{C=\@classoptionslist}\typeout{OPTIONS=\@ptionlist{\@currname.\@currext}}\typeout{MISSING=\@ptionlist{absent.sty}}\AtEndOfPackage{\let\@unprocessedoptions\relax}"#,
        ]
        XCTAssertEqual(try evaluate(source, files).messages, ["C=alpha,beta", "OPTIONS=first,second,first", "MISSING="])
        var second = files
        second["unhandled.sty"] = #"\ProvidesPackage{unhandled}"#
        XCTAssertThrowsError(try evaluate(source.replacingOccurrences(of: #"\begin{document}"#,
            with: #"\usepackage[orphan]{unhandled}\begin{document}"#), second)) {
            XCTAssertTrue(String(describing: $0).contains("Unprocessed package option"))
        }
    }

    func testFirstPageDVIMediaReadsValuesAtShipoutAndRejectsOtherDriverCommands() throws {
        let lead = #"\documentclass{baren}\textwidth=160pt\textheight=225pt\paperwidth=235pt\paperheight=364pt"#
        let tail = #"\begin{document}\noindent Text\end{document}"#
        let matching = lead + #"\AtBeginDvi{\special{papersize=\the\paperwidth,\the\paperheight}}\paperwidth=241pt"# + tail
        let doc = try Baren.compile(entry: "m.tex", files: ["m.tex": matching])
        XCTAssertEqual(doc.pages.first?.widthSP, 241 * 65_536)
        for (material, fragment) in [
            (#"\special{papersize=230pt,364pt}"#, "differs from the first page"),
            (#"\special{unhandled-driver-instruction}"#, "Unsupported first-page DVI special"),
            (#"\hbox{typeset material}"#, "Unsupported first-page DVI material")
        ] {
            XCTAssertThrowsError(try Baren.compile(entry: "m.tex", files: ["m.tex": lead + #"\AtBeginDvi{"# + material + "}" + tail])) {
                XCTAssertTrue(String(describing: $0).contains(fragment), String(describing: $0))
            }
        }
    }

    func testReferenceOrderAndCurrentOptionReset() throws {
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/class-options")
        let expected = try String(contentsOf: fixture.appendingPathComponent("trace.txt"), encoding: .utf8)
            .split(separator: "\n").map(String.init)
        let result = try TeXEngine.evaluate(entry: "main.tex", root: fixture)
        XCTAssertEqual(result.messages, expected)
        XCTAssertEqual(result.inputs, ["main.tex","probeclass.cls","probeopts.sty"])
    }

    func testStarredClassAndOrdinaryPackageUseDifferentOrders() throws {
        let result = try evaluate(#"\documentclass[c,b,c,a]{order}\usepackage[c,a]{use}\begin{document}X\end{document}"#, [
            "order.cls": #"\DeclareOption{a}{\typeout{CLASS-a}}\DeclareOption{b}{\typeout{CLASS-b}}\DeclareOption{c}{\typeout{CLASS-c}}\ProcessOptions*"#,
            "use.sty": #"\DeclareOption{a}{\typeout{PKG-a}}\DeclareOption{b}{\typeout{PKG-b}}\DeclareOption{c}{\typeout{PKG-c}}\ProcessOptions"#
        ])
        XCTAssertEqual(result.messages, ["CLASS-c","CLASS-b","CLASS-c","CLASS-a","PKG-a","PKG-b","PKG-c"])
    }

    func testPassToBaseAndUseExplicitOptionsForMembersOfAForwardedList() throws {
        let result = try evaluate(#"\documentclass[feature]{outer}\usepackage[marked]{proxy}\begin{document}X\end{document}"#, [
            "outer.cls": #"\DeclareOption*{\PassOptionsToClass{\CurrentOption}{inner}}\ProcessOptions\LoadClass{inner}\typeout{OUTER=\@currname.\@currext}"#,
            "inner.cls": #"\DeclareOption{feature}{\typeout{INNER=\@currname.\@currext-\CurrentOption}}\ProcessOptions"#,
            "proxy.sty": #"\RequirePackageWithOptions{first,second}"#,
            "first.sty": #"\DeclareOption*{\typeout{A=\CurrentOption}}\ProcessOptions*\RequirePackage[marked]{second}"#,
            "second.sty": #"\DeclareOption*{\typeout{B=\CurrentOption}}\ProcessOptions*"#
        ])
        XCTAssertEqual(result.messages, ["INNER=inner.cls-feature","OUTER=outer.cls","B=marked"])
        XCTAssertEqual(result.inputs, ["main.tex","outer.cls","inner.cls","proxy.sty","first.sty","second.sty"])
    }

    func testForwardedOptionsOverwriteTheRecordWithoutReloadingAPackage() throws {
        let main = #"\documentclass{baren}\usepackage[a]{first}\usepackage[b]{proxy}\usepackage[b]{first}\begin{document}X\end{document}"#
        let files = ["first.sty": #"\DeclareOption*{\typeout{A=\CurrentOption}}\ProcessOptions*"#,
                     "proxy.sty": #"\RequirePackageWithOptions{first}"#]
        XCTAssertEqual(try evaluate(main, files).messages, ["A=a"])
        let firstLoad = #"\documentclass{baren}\usepackage[b]{proxy}\begin{document}X\end{document}"#
        XCTAssertEqual(try evaluate(firstLoad, files).messages, ["A=b"])
    }

    func testDependencyLoadingStaysRestrictedUntilTheLastOptionCompletes() throws {
        let main = #"\documentclass[a,second]{sample}\begin{document}X\end{document}"#
        for dependency in [#"\RequirePackage{dep}"#, #"\LoadClass{base}"#] {
            let files = ["sample.cls": #"\DeclareOption{a}{"# + dependency + #"}\ProcessOptions"#,
                         "dep.sty": "", "base.cls": ""]
            XCTAssertThrowsError(try evaluate(main, files)) {
                XCTAssertTrue(String(describing: $0).contains("Options Section"), String(describing: $0))
            }
        }
        let files = ["sample.cls": #"\DeclareOption{a}{}\ProcessOptions\RequirePackage{dep}"#,
                     "dep.sty": #"\typeout{AFTER}"#]
        XCTAssertEqual(try evaluate(main, files).messages.first, "AFTER")
    }

    func testRepeatProcessingRetiresNamedBodiesAndRetainsTheWildcard() throws {
        let main = #"\documentclass{baren}\usepackage[a,b]{sample}\begin{document}X\end{document}"#
        let start = #"\DeclareOption{a}{\typeout{A}}\DeclareOption{b}{\ExecuteOptions{a}\typeout{B}}\DeclareOption*{\typeout{OTHER=\CurrentOption}}"#
        let normal = start + #"\ProcessOptions\ExecuteOptions{a}\ProcessOptions"#
        XCTAssertEqual(try evaluate(main, ["sample.sty":normal]).messages, ["A","B"])
        let starred = start + #"\ProcessOptions\ProcessOptions*"#
        XCTAssertEqual(try evaluate(main, ["sample.sty":starred]).messages, ["A","B","OTHER=a","OTHER=b"])
        let redeclared = normal + #"\DeclareOption{b}{\typeout{NEW}}\ProcessOptions"#
        XCTAssertEqual(try evaluate(main, ["sample.sty":redeclared]).messages, ["A","B","NEW"])
    }

    func testHandlerFinishesAssignmentsBeforeTheNextCallbackExpands() throws {
        for command in [#"\ProcessOptions"#, #"\ProcessOptions*"#, #"\ExecuteOptions{a,b}"#] {
            for rhs in ["1", #"\number\numexpr1"#] {
                let declaration = #"\def\record#1{\typeout{#1}}\DeclareOption{a}{\count207="# + rhs + #"}\DeclareOption{b}{\ifnum\count207=1 \record{OK}\else\record{STALE}\fi}"#
                let result = try evaluate(#"\documentclass[a,b]{sample}\begin{document}X\end{document}"#,
                                          ["sample.cls":declaration + command])
                XCTAssertEqual(result.messages, ["OK"], command + " " + rhs)
            }
        }
    }

    func testLoadedClassFinishesAssignmentBeforeParentExpandsConditional() throws {
        let main = #"\documentclass{outer}\ifnum\count207=1 \typeout{OK}\else\typeout{STALE}\fi\begin{document}X\end{document}"#
        let result = try evaluate(main, ["outer.cls":#"\LoadClass{baren}\count207=1%"#])
        XCTAssertEqual(result.messages, ["OK"])
    }

    func testUnknownClassOptionsMayBeConsumedLaterByAPackage() throws {
        let result = try evaluate(#"\documentclass[unused,used]{outer}\usepackage{inner}\begin{document}X\end{document}"#, [
            "outer.cls": #"\ProcessOptions\relax"#,
            "inner.sty": #"\DeclareOption{used}{\typeout{MATCH=\CurrentOption}}\DeclareOption*{\undefined}\ProcessOptions*"#
        ])
        XCTAssertEqual(result.messages, ["MATCH=used", "Unused global option(s): [unused]"])
    }

    func testOptionClashUnknownExplicitAndUnprocessedOptionsAreDiagnosed() {
        let sources = [
            (#"\usepackage[a]{known}\usepackage[b]{known}"#, #"\DeclareOption{a}{}\ProcessOptions"#, "Option clash"),
            (#"\usepackage[b]{known}"#, #"\DeclareOption{a}{}\ProcessOptions"#, "Unknown option 'b'"),
            (#"\usepackage[a]{known}"#, #"\ProvidesPackage{known}"#, "Unprocessed package option 'a'"),
            (#"\usepackage[{key={a,b}}]{known}"#, #"\ProcessOptions"#, "Unknown option")
        ]
        for (load, definition, diagnostic) in sources {
            XCTAssertThrowsError(try evaluate(#"\documentclass{baren}"# + load + #"\begin{document}X\end{document}"#, ["known.sty":definition])) { error in
                XCTAssertTrue(String(describing: error).contains(diagnostic), String(describing: error))
            }
        }
    }

    func testOneShotVersionSelectorEndsWithItsOwnPackageEvenWithoutADate() throws {
        let result = try evaluate(#"""
        \documentclass{baren}\makeatletter
        \usepackage{once}
        \@ifpackagelater{once}{2024/05/01}{\def\destination{top}}{\def\destination{bottom}}
        \typeout{link=\destination}
        \begin{document}X\end{document}
        """#, ["once.sty": #"""
        \ProvidesPackage{once}[2024-05-01]
        \AtEndOfPackage{\typeout{end}}
        \let\saved@test\@ifl@ter
        \def\@ifl@ter#1#2#3#4#5{\typeout{check=#2.#1[#3]}\let\@ifl@ter\saved@test}
        """#])
        XCTAssertEqual(result.messages, ["end", "check=once.sty[]", "link=top"])
    }

    func testPhysicalVersionSelectorsSeeNestedNamesAndDecideWarnings() throws {
        let result = try evaluate(#"""
        \documentclass{host}[2023/01/02]
        \begin{document}X\end{document}
        """#, [
            "host.cls": #"""
            \ProvidesClass{host}[2023/01/02]
            \let\saved@test\@ifl@ter
            \def\@ifl@ter#1#2#3{\typeout{check=#2.#1[#3]}\saved@test#1{#2}{#3}}
            \RequirePackage{inside}[2024/11/02]
            \typeout{back=\@currname}
            """#,
            "inside.sty": #"""
            \ProvidesPackage{inside}[2024/11/01]
            \AtEndOfPackage{\expandafter\def\csname ver@inside.sty\endcsname{2024-11-02}}
            """#
        ])
        XCTAssertEqual(result.messages, ["check=inside.sty[2024/11/02]", "back=host", "check=host.cls[2023/01/02]"])
    }

    func testMinimumDateReportsTheFinalVersionOnce() throws {
        let result = try evaluate(#"""
        \documentclass{baren}\usepackage{updated}[2024/11/02]
        \begin{document}X\end{document}
        """#, ["updated.sty": #"""
        \ProvidesPackage{updated}[2024/11/02]
        \AtEndOfPackage{\expandafter\def\csname ver@updated.sty\endcsname{2024-11-01}}
        """#])
        XCTAssertEqual(result.messages.count, 1)
        let warning = try XCTUnwrap(result.messages.first)
        XCTAssertTrue(warning.contains("updated.sty"))
        XCTAssertTrue(warning.contains("2024/11/02"))
        XCTAssertTrue(warning.contains("2024-11-01"))
    }

    func testFormatAndDeclaredFileDates() throws {
        let result = try evaluate(#"\documentclass{outer}[2030/01/01]\begin{document}X\end{document}"#, [
            "outer.cls": #"\NeedsTeXFormat{LaTeX2e}[2024/11/01]\NeedsTeXFormat{LaTeX2e}[2024-11-02]\ProvidesClass{outer}[2024/04/01 sample]\typeout{VER=\csname ver@outer.cls\endcsname}"#
        ])
        XCTAssertEqual(result.messages.count,3)
        XCTAssertTrue(result.messages[0].contains("2024-11-02"))
        XCTAssertEqual(result.messages[1], "VER=2024/04/01 sample")
        XCTAssertTrue(result.messages[2].contains("2030/01/01"))
        XCTAssertThrowsError(try evaluate(#"\NeedsTeXFormat{OTHER}\bye"#))
    }

    func testLongAndStarredMacroArgumentBoundaries() throws {
        let result = try evaluate(#"\long\def\a#1{L}\def\b#1{L}\ifx\a\b\typeout{BAD}\else\typeout{OK}\fi\newcommand\wide[1]{yes}\typeout{P=\wide{a\par b}}\providecommand*\wide[1]{no}\typeout{P=\wide{c\par d}}\bye"#)
        XCTAssertEqual(result.messages, ["OK","P=yes","P=yes"])
        for definition in [#"\newcommand*{\foo}[1]{X}"#, #"\providecommand*\foo[1]{X}"#, #"\def\foo#1{X}"#] {
            XCTAssertThrowsError(try evaluate(definition + #"\foo{one\par two}\bye"#)) {
                XCTAssertTrue(String(describing: $0).contains("non-long macro"))
            }
        }
    }

    func testCsnameRelaxCanBeDefinedButReservedNamesCannot() throws {
        let result = try evaluate(#"\makeatletter\expandafter\@ifdefinable\csname made\endcsname{\def\made{OK}}\typeout{VAL=\made}\bye"#)
        XCTAssertEqual(result.messages, ["VAL=OK"])
        XCTAssertThrowsError(try evaluate(#"\newcommand\endthing{}\bye"#))
        XCTAssertThrowsError(try evaluate(#"\makeatletter\@ifdefinable\relax{\undefined}\bye"#))
    }
}
