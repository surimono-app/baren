import XCTest
@testable import BarenCore

final class ReferenceFirstAidTests: XCTestCase {
    // A minimal package exposing just the callbacks used by the format.
    // It does not implement either the label data or the five-field readers.
    private let package = #"""
    \def\released{2018/03/27}
    \ProvidesPackage{cleveref}[\released\space v0.21.4 Intelligent cross-referencing]
    \def\cref@constructprefix#1#2{\def#2{}}
    \def\cref@override@label@type[#1][#2][#3]#4\@nil#5{[#5][#2][#3]#4}
    \AtBeginDocument{%
      \let\cref@old@label\label
      \def\label{\@ifnextchar[{\label@optarg}{\label@noarg}}%
      \def\label@noarg#1{\wrongversion}}
    """#

    private func compile(_ body: String, setup: String = "", version: String = "0.21.4",
                         passes: Int = 1) throws -> CompilationOutput {
        let source = #"\documentclass{baren}\pagestyle{empty}\makeatletter\newcounter{abc}"# +
            setup + #"\usepackage{cleveref}\begin{document}"# + body + #"\end{document}"#
        return try Baren.compileProject(entry: "main.tex", files: [
            "main.tex": source, "cleveref.sty": package.replacingOccurrences(of: "0.21.4", with: version)
        ], maxPasses: passes)
    }

    func testCounterAliasAndPageFormatReachBothRecordsAndReaders() throws {
        let out = try compile(#"""
        \def\cref@abc@alias{theorem}
        \renewcommand{\thepage}{\roman{page}}\setcounter{page}{3}
        \noindent A\refstepcounter{abc}\label{foo}\refstepcounter{abc}\label{bar}B%
        \@ifundefined{r@foo@cref}{}{%
          \cref@getref{foo}\first\cpageref@getref{bar}\second
          \typeout{READ:\first/\second}}
        """#, passes: 3)
        // LaTeX First Aid v1.1j plus cleveref 0.21.4 in latex and pdflatex.
        XCTAssertEqual(out.auxiliary.files["main.aux"], #"""
        \newlabel{foo}{{1}{iii}{}{abc.1}{}}
        \newlabel{foo@cref}{{[theorem][1][]1}{[i][3][]iii}{}{}{}}
        \newlabel{bar}{{2}{iii}{}{abc.2}{}}
        \newlabel{bar@cref}{{[theorem][2][]2}{[i][3][]iii}{}{}{}}
        """# + "\n")
        XCTAssertTrue(out.document.messages.contains("READ:[theorem][1][]1/[i][3][]iii"))
        XCTAssertEqual(out.auxiliary.passes, 2)
    }

    func testOptionalTypeAndGroupedUpdateKeepThePrintedCounter() throws {
        let out = try compile(#"""
        \noindent A\setcounter{abc}{3}\def\theabc{\Roman{abc}}\refstepcounter{abc}%
        {\firstaid@cref@updatelabeldata{\@currentcounter}}%
        \typeout{BEFORE:\cref@currentlabel}%
        \label[lemma]{foo}\typeout{AFTER:\cref@currentlabel}B
        """#)
        XCTAssertTrue(out.auxiliary.files["main.aux"]?.contains(
            #"\newlabel{foo@cref}{{[lemma][4][]IV}{[1][1][]1}{}{}{}}"#) == true)
        XCTAssertTrue(out.document.messages.contains("BEFORE:[abc][4][]IV"))
        XCTAssertTrue(out.document.messages.contains("AFTER:[lemma][4][]IV"))
    }

    func testPackageHookOrderAndUserOverride() throws {
        let setup = #"""
        \def\detect#1{\ifdefined\firstaid@cref@updatelabeldata
          \typeout{#1PATCH}\else\typeout{#1PLAIN}\fi}
        \AddToHook{package/cleveref/after}[second]{\detect{B}}
        \AddToHook{package/cleveref/after}{\detect{U}}
        """#
        let body = #"\detect{F}X"#
        let normal = try compile(body, setup: setup)
        XCTAssertEqual(normal.document.messages, ["UPLAIN", "BPLAIN", "FPATCH"])
        let ordered = try compile(body, setup: setup +
            #"\DeclareHookRule{package/cleveref/after}{second}{after}{firstaid}"#)
        XCTAssertEqual(ordered.document.messages, ["UPLAIN", "BPATCH", "FPATCH"])
    }

    func testVersionGateRemovalAndJobIsolation() throws {
        let check = #"\ifdefined\firstaid@cref@updatelabeldata\typeout{PATCH}\else\typeout{PLAIN}\fi X"#
        let removed = try compile(check, setup: #"\RemoveFromHook{package/cleveref/after}[firstaid]"#)
        XCTAssertTrue(removed.document.messages.contains("PLAIN"))
        let other = try compile(check, version: "0.21.5")
        XCTAssertTrue(other.document.messages.contains("PLAIN"))
        XCTAssertFalse(other.document.messages.contains("PATCH"))
        let original = try compile(check)
        XCTAssertTrue(original.document.messages.contains("PATCH"))
        let empty = try Baren.compile(entry: "main.tex", files: [
            "main.tex": #"\documentclass{baren}\makeatletter\begin{document}"# + check + #"\end{document}"#
        ])
        XCTAssertTrue(empty.messages.contains("PLAIN"))
    }
}
