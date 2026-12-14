import XCTest
@testable import BarenCore

final class ContentsTests: XCTestCase {
    func testContentsAreAvailableInTheNextPassAndPreserveProtectedText() throws {
        let source = #"""
        \documentclass{baren}
        \makeatletter\def\l@section#1#2{\noindent #1/#2\par}\def\showlist{\@starttoc{toc}}\makeatother
        \begin{document}
        \showlist\noindent Body\par\newpage\noindent Tail\par
        \def\itemname{First}\addcontentsline{toc}{section}{\itemname}
        \def\itemname{Second}\end{document}
        """#
        let out = try Baren.compileProject(entry:"main.tex",files:["main.tex":source])
        XCTAssertEqual(out.auxiliary.passes,2)
        XCTAssertEqual(out.auxiliary.status,.stable)
        XCTAssertEqual(out.auxiliary.files["main.toc"],"\\contentsline {section}{First}{2}{}%\n")
        XCTAssertTrue(out.document.pages[0].runs.map(\.text).joined().contains("First/2"))
    }

    func testUnopenedListsProduceOnlyAuxiliaryRecords() throws {
        let source = #"\documentclass{baren}\begin{document}A\addtocontents{foo}{Plain}\end{document}"#
        let out = try Baren.compileProject(entry:"main.tex",files:["main.tex":source])
        XCTAssertEqual(out.auxiliary.files,["main.aux":"\\@writefile{foo}{Plain}\n"])
        XCTAssertEqual(out.auxiliary.passes,1)
    }

    private let immediate = #"""
    \documentclass{baren}\makeatletter
    \long\def\instant#1#2#3{\begingroup#2\let\protect\@unexpandable@protect
      \edef\sendentry{\immediate\write#1{#3}}\sendentry\endgroup}
    """#

    func testCopiesSuppressEntryCommandsOnlyDuringTheProtectedWrite() throws {
        let source = #"""
        \documentclass{baren}
        \NewCommandCopy\sendentry\addtocontents
        \begin{document}
        \def\inline{\label{notananchor}\index{omit}\glossary{discard}}
        A\addtocontents{foo}{first\inline}\sendentry{foo}{second\inline}
        \label{kept}\end{document}
        """#
        let out = try Baren.compileProject(entry: "main.tex", files: ["main.tex": source])
        let aux = try XCTUnwrap(out.auxiliary.files["main.aux"])
        XCTAssertTrue(aux.hasPrefix("\\@writefile{foo}{first}\n\\@writefile{foo}{second}\n"), aux)
        XCTAssertTrue(aux.contains(#"\newlabel{kept}"#), aux)
        XCTAssertEqual(out.document.pages.first?.anchors.map(\.id), ["kept"])
    }

    func testCopiedContentsMacroAcceptsTwoPackagePatchesAndWritesImmediately() throws {
        let dist = try ReferenceTeX.current.distribution()
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/command-copy")
        let out = try Baren.compileProject(entry: "patch.tex", root: root, texmf: dist,
            fontProfile: .computerModern, engineProfile: .dvi)
        XCTAssertEqual(out.document.pages.map { $0.runs.map(\.text).joined() }, ["TT", "Z"])
        XCTAssertEqual(out.auxiliary.files["patch.aux"],
            "\\@writefile{foo}{second}\n\\@writefile{foo}{first}\n\\@writefile{foo}{last}\n")
    }

    func testImmediateContentsAfterTheLastPhysicalPage() throws {
        let source = immediate + #"""
        \AddToHook{enddocument/afterlastpage}{\let\protected@write\instant
          \addtocontents{toc}{\string\providecommand\string\done{}\string\done}%
          \addtocontents{logx}{P\thepage}}
        \makeatother
        \begin{document}\makeatletter\@starttoc{toc}\makeatother A\end{document}
        """#
        let out = try Baren.compileProject(entry: "main.tex", files: ["main.tex": source])
        XCTAssertEqual(out.document.pages.count, 1)
        XCTAssertEqual(out.auxiliary.status, .stable)
        XCTAssertEqual(out.auxiliary.files["main.aux"],
            "\\@writefile{toc}{\\providecommand\\done{}\\done}\n\\@writefile{logx}{P2}\n")
        XCTAssertEqual(out.auxiliary.files["main.toc"], "\\providecommand \\done {}\\done \n")
        XCTAssertNil(out.auxiliary.files["main.logx"])
    }

    func testContentsWriterRestoresTheSetupAndOrdersImmediateAndDeferredEntries() throws {
        let source = immediate + #"""
        \begin{document}
        A\addtocontents{foo}{first}
        {\let\protected@write\instant
         \addtocontents{foo}{now\label{ignored}\index{omit}\glossary{gone}}
         \addcontentsline{foo}{part}{entry}}
        \addtocontents{foo}{last}\newpage B\end{document}
        """#
        let out = try Baren.compileProject(entry: "main.tex", files: ["main.tex": source])
        XCTAssertEqual(out.auxiliary.files["main.aux"],
            "\\@writefile{foo}{now}\n" +
            "\\@writefile{foo}{\\protect \\contentsline {part}{entry}{1}{}\\protected@file@percent }\n" +
            "\\@writefile{foo}{first}\n\\@writefile{foo}{last}\n")
    }

    func testChangedContentsCallbackSeesTheUnexpandedLine() throws {
        let source = immediate + #"""
        \long\def\addtocontents#1#2{\typeout{CAPTURE=#1}}
        \begin{document}A\addcontentsline{mylist}{\badlevel}{\badentry}\end{document}
        """#
        let out = try Baren.compileProject(entry: "main.tex", files: ["main.tex": source])
        XCTAssertEqual(out.document.messages.filter { $0 == "CAPTURE=mylist" }, ["CAPTURE=mylist"])
        XCTAssertTrue(out.auxiliary.files.isEmpty)
    }

    func testOrdinaryLineKeepsReferenceKeyValidation() throws {
        let source = #"\documentclass{baren}\begin{document}A\addcontentsline{foo}{}{text}\end{document}"#
        XCTAssertThrowsError(try Baren.compileProject(entry: "main.tex", files: ["main.tex": source])) {
            XCTAssertTrue(String(describing: $0).contains("Invalid reference key length"), String(describing: $0))
        }
    }

    func testChangedWriterCannotUseAReservedOrMalformedLiteralExtension() throws {
        for ext in ["aux", "bad.name", "../list", String(repeating: "a", count: 33)] {
            let code = immediate + #"\begin{document}\let\protected@write\instant A\addtocontents{"#
                + ext + #"}{text}\end{document}"#
            XCTAssertThrowsError(try Baren.compileProject(entry: "main.tex", files: ["main.tex": code])) {
                XCTAssertTrue(String(describing: $0).contains("contents-list extension"), String(describing: $0))
            }
        }
    }

    func testNoFilesSkipsTheArgumentsAndDoesNotCreateAList() throws {
        let source = #"""
        \documentclass{baren}\nofiles
        \begin{document}A\addcontentsline{toc}{part}{\notexpanded}
        \addtocontents{foo}{\notexpanded}\end{document}
        """#
        let out = try Baren.compileProject(entry: "main.tex", files: ["main.tex": source])
        XCTAssertTrue(out.auxiliary.files.isEmpty)
        XCTAssertEqual(out.document.pages.count, 1)
    }

    func testAWriterErrorIsNotLostWhenThereIsNoFollowingPage() throws {
        let source = immediate + #"""
        \AddToHook{enddocument/afterlastpage}{%
          \long\def\protected@write#1#2#3{\missingwriter}%
          \addtocontents{toc}{ignored}}
        \begin{document}A\end{document}
        """#
        XCTAssertThrowsError(try Baren.compileProject(entry: "main.tex", files: ["main.tex": source])) {
            XCTAssertTrue(String(describing: $0).contains("missingwriter"), String(describing: $0))
        }
    }

    func testStaleListIsClearedOnTheFollowingPass() throws {
        let source = #"\documentclass{baren}\begin{document}\makeatletter\@starttoc{toc}\makeatother Current\end{document}"#
        let out = try Baren.compileProject(entry:"main.tex",files:["main.tex":source,"main.toc":"Old\\par\n"])
        XCTAssertEqual(out.auxiliary.passes,2)
        XCTAssertEqual(out.auxiliary.files["main.toc"],"")
        XCTAssertFalse(out.document.pages.flatMap(\.runs).map(\.text).joined().contains("Old"))
    }
}
