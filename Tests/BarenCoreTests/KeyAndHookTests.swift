import XCTest
@testable import BarenCore

final class KeyAndHookTests: XCTestCase {
    private func run(_ preamble: String, _ text: String = "") throws -> PageDocument {
        try Baren.compile(entry: "main.tex", files: ["main.tex": #"\documentclass{baren}"# + preamble +
            #"\begin{document}"# + text + #"\end{document}"#])
    }

    func testKeyInitializersRunInOrderAndMetaKeysPreserveBracedCommas() throws {
        let doc = try run(#"""
        \ExplSyntaxOn
        \tl_new:N\l_baren_sink_tl
        \keys_define:nn{demo}{sink.tl_set:N=\l_baren_sink_tl, forward.meta:n={sink={#1}},
          flag.bool_gset_inverse:N=\g_baren_flag_bool,flag.initial:n=false,
          mark.code:n={\typeout{first=#1}}, mark.initial:n=A, mark.code:n={\typeout{second=#1}}}
        \typeout{initial=\bool_if:NTF\g_baren_flag_bool{true}{false}}
        {\keys_set:nn{demo}{forward={A,B},flag}
         \typeout{local=\l_baren_sink_tl/\bool_if:NTF\g_baren_flag_bool{true}{false}}}
        \typeout{outer=\l_baren_sink_tl/\bool_if:NTF\g_baren_flag_bool{true}{false}}
        \keys_set:nn{demo}{mark=B}
        \ExplSyntaxOff
        """#)
        XCTAssertEqual(doc.messages, ["first=A","initial=true","local=A,B/false","outer=/false","second=B"])
    }

    func testExplLoaderChecksThePreloadedFormatDate() throws {
        let first = #"\ExplSyntaxOn\def\Date{2025-01-17}\__kernel_dependency_version_check:Nn\Date{old.sty}"#
        let doc = try run(first + #"\typeout{same=\ifx\tex_let:D\let yes\else no\fi}\ExplSyntaxOff"#)
        XCTAssertEqual(doc.messages, ["same=yes"])
        XCTAssertThrowsError(try run(first + #"\def\Date{2025-01-19}\__kernel_dependency_version_check:Nn\Date{new.sty}\ExplSyntaxOff"#))
    }

    func testNamedChoiceDefaultCustomUnknownAndScope() throws {
        let doc = try run(#"""
        \ExplSyntaxOn
        \keys_define:nn {outer}{ mode .choice:, mode/a .code:n = {\typeout{C1=#1|\l_keys_key_str|\l_keys_path_str|\l_keys_choice_tl|\int_use:N\l_keys_choice_int}},mode/unknown .code:n={\typeout{C2=#1|\l_keys_path_str}}, mode.default:n=a }
        \keys_set:nn{outer}{mode,mode=z}
        {\keys_define:nn {outer}{mode/a .code:n = {\typeout{C3=override}}}\keys_set:nn{outer}{mode=a}}
        \keys_set:nn{outer}{mode=a}
        \ExplSyntaxOff
        """#)
        XCTAssertEqual(doc.messages, ["C1=a|mode|outer/mode||0", "C2=z|outer/mode", "C3=override", "C1=a|mode|outer/mode||0"])
    }

    func testValueBoundariesLateDefinitionAndLocalAssignments() throws {
        let doc = try run(#"""
        \DeclareKeys[m]{k .code:n={\def\value{#1}},prepare .code:n={\DeclareKeys[m]{next .code:n={\def\late{##1}}}}}
        \SetKeys[m]{k={One,Two=Three},prepare,next=Late}
        {\DeclareKeys[m]{k .code:n={\def\value{Local}}}\SetKeys[m]{k=x}}
        \message{RESULT:[\value][\late]}
        """#)
        XCTAssertTrue(doc.messages.contains("RESULT:[One,Two=Three][Late]"))
    }

    func testKeyErrorsCarryTheKeyOrUnsupportedProperty() throws {
        for (program, expected) in [
            (#"\DeclareKeys[m]{flag .code:n={},flag .value_forbidden:n=true}\SetKeys[m]{flag=}"#, "flag"),
            (#"\DeclareKeys[m]{letter .choices:nn={a,b}{}}\SetKeys[m]{letter=c}"#, "c"),
            (#"\DeclareKeys[m]{word .unimplemented:n={x}}"#, "unimplemented:n"),
            (#"\DeclareKeys[m]{a .code:n={}}\SetKeys[m]{b}"#, "m/b")
        ] {
            XCTAssertThrowsError(try run(program)) { XCTAssertTrue(String(describing: $0).contains(expected), String(describing: $0)) }
        }
    }

    func testPendingDocumentHookCanBeCalledAndStillRunsAtEntry() throws {
        let d = try run(#"""
        \AddToHook{begindocument/before}{\message{BEFORE}}
        \AddToHook{begindocument}{\message{MAIN}}
        \AddToHook{begindocument/end}{\message{AFTER}}
        \UseHook{begindocument}\message{MIDDLE}
        """#, #"\UseHook{begindocument}\AddToHook{begindocument}{\message{BODY}}\AddToHook{begindocument/end}{\message{LATE}}X"#)
        XCTAssertEqual(d.messages, ["MAIN", "MIDDLE", "BEFORE", "MAIN", "AFTER", "BODY", "LATE"])
    }

    func testExplSyntaxIsScopedAcrossNestedFileAndReentersAtReturn() throws {
        let source = #"\documentclass{baren}\usepackage{outer}\begin{document}X\end{document}"#
        let doc = try Baren.compile(entry: "main.tex", files: [
            "main.tex": source,
            "outer.sty": #"\ExplSyntaxOn\RequirePackage{inner}\typeout{O=\the\catcode95/\the\endlinechar}\ExplSyntaxOff"#,
            "inner.sty": #"\typeout{I=\the\catcode95/\the\endlinechar}\ExplSyntaxOn"#
        ])
        XCTAssertTrue(doc.messages.contains("I=8/13"))
        XCTAssertTrue(doc.messages.contains("O=11/32"))
    }
}

extension KeyAndHookTests {
    func testLateDocumentPhasesShipWritesBeforeEndAndScopeAuxHooks() throws {
        let doc = try run(#"""
        \def\word{A}
        \AtEndDocument{\message{END}\AddToHook{enddocument/end}{\message{LAST-\word}}}
        \AddToHook{enddocument/afterlastpage}{\message{PAGE}}
        \AddToHook{enddocument/afteraux}{\def\word{B}\message{AUX}}
        \AddToHook{enddocument/info}{\message{INFO-\word}}
        """#, #"X\write16{SHIP}"#)
        XCTAssertEqual(doc.messages.filter { ["END","SHIP","PAGE","AUX","INFO-B","LAST-A"].contains($0) },
                       ["END","SHIP","PAGE","AUX","INFO-B","LAST-A"])
    }

    func testKeyVariablePreservesLiteralParameterTokens() throws {
        let doc = try run(#"""
        \ExplSyntaxOn\keys_define:nn{probe}{v.tl_set:N=\l_probe_tl}
        \keys_set:nn{probe}{v={#1}}\typeout{TEST:[\expandafter\detokenize\expandafter{\l_probe_tl}]}\ExplSyntaxOff
        """#)
        XCTAssertTrue(doc.messages.contains("TEST:[##1]"))
    }
}

extension KeyAndHookTests {
    func testGroupedCommaAndUnderscoreReachDefaultClassOptionHandler() throws {
        let doc = try Baren.compile(entry: "main.tex", files: [
            "main.tex": #"\documentclass[line_length=25pt,paper={20mm,30mm}]{sample}\begin{document}X\end{document}"#,
            "sample.cls": #"\DeclareOption*{\typeout{OPTION:\CurrentOption}}\ProcessOptions\relax\LoadClass{baren}"#
        ])
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("OPTION:") }, ["OPTION:line_length=25pt","OPTION:paper={20mm,30mm}"])
    }
}
