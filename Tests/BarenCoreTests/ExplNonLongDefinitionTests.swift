import XCTest
@testable import BarenCore

final class ExplNonLongDefinitionTests: XCTestCase {
    private func evaluate(_ code: String) throws -> [String] {
        let document = #"\documentclass{baren}\begin{document}\ExplSyntaxOn"# + "\n" + code + "\n"
            + #"\ExplSyntaxOff\end{document}"#
        return try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex": document]).messages
    }

    func testImplicitDefinitionsUseTheSignatureWithoutMakingTheMacroLong() throws {
        let messages = try evaluate(#"""
        \cs_new_nopar:Nn\sample_short:Nn{#2/#1}
        \cs_new:Nn\sample_long:Nn{#2/#1}
        \def\sampleExplicit#1#2{#2/#1}
        \def\sampleFirst{first}
        \typeout{ARGS=\sample_short:Nn\sampleFirst{second}}
        \typeout{SAME=\ifx\sample_short:Nn\sampleExplicit Y\else N\fi}
        \typeout{LONG=\ifx\sample_short:Nn\sample_long:Nn Y\else N\fi}
        \cs_new_nopar:Nn\sample_empty:{zero}
        \cs_new_nopar:Nn\sample_ninth:nnnnnnnnn{#9}
        \typeout{LIMITS=\sample_empty:/\sample_ninth:nnnnnnnnn123456789}
        \cs_new_nopar:Nn\sample_par_body:{A\par B}
        \def\sampleExplicitBody{A\par B}
        \typeout{BODY=\ifx\sample_par_body:\sampleExplicitBody Y\else N\fi}
        \edef\sampleHeld{\cs_new_nopar:Nn}
        \def\sampleExplicitConstructor{\cs_new_nopar:Nn}
        \typeout{PROTECTED=\ifx\sampleHeld\sampleExplicitConstructor Y\else N\fi}
        """#)
        XCTAssertEqual(messages, ["ARGS=second/first", "SAME=Y", "LONG=N", "LIMITS=zero/9", "BODY=Y", "PROTECTED=Y"])
    }

    func testLocalAndGlobalDefinitionsIncludingSavedConstructor() throws {
        let messages = try evaluate(#"""
        \cs_new_nopar:Nn\sample:n{S#1}
        \let\savedConstructor\cs_new_nopar:Nn
        \begingroup
          \cs_set_nopar:Nn\sample:n{L#1}
          \cs_gset_nopar:Nn\sampleGlobal:n{G#1}
          \def\cs_new_nopar:Nn#1#2{\errmessage{Unexpected constructor}}
          \savedConstructor\sampleSaved:n{C#1}
          \typeout{INNER=\sample:n{a}}
        \endgroup
        \setbox0=\hbox{$\cs_new_nopar:Nn\sample_math:n{#1+3}\sample_math:n{2}$}
        \typeout{OUTER=\sample:n{b}/\sampleGlobal:n{b}/\sampleSaved:n{b}/\sample_math:n{4}}
        """#)
        XCTAssertEqual(messages, ["INNER=La", "OUTER=Sb/Gb/Cb/4+3"])
    }

    func testGlobaldefsOverridesLocalGlobalAndCheckedAssignments() throws {
        let messages = try evaluate(#"""
        \begingroup
          \globaldefs=-1\relax
          \cs_gset_nopar:Nn\sample_gset:n{G#1}
          \cs_new_protected_nopar:Nn\sample_new:n{\immediate\write16{NEW=#1}}
          \immediate\write16{GSET=\sample_gset:n{1}}
          \sample_new:n{2}
        \endgroup
        \typeout{RESTORED=\ifdefined\sample_gset:n Y\else N\fi/\ifdefined\sample_new:n Y\else N\fi}
        \begingroup
          \globaldefs=1\relax
          \cs_set_nopar:Nn\sample_set:n{S#1}
        \endgroup
        \typeout{SET=\sample_set:n{3}}
        """#)
        XCTAssertEqual(messages, ["GSET=G1", "NEW=2", "RESTORED=N/N", "SET=S3"])
    }

    func testReturningSignatureErrorsConsumeTheBodyAndUseTheReportedArity() throws {
        let messages = try evaluate(#"""
        \begingroup
          \def\msg_error:nne#1#2#3{\immediate\write16{ERROR=#1/#2}}
          \def\msg_error:nneee#1#2#3#4#5{\immediate\write16{ERROR=#1/#2/#4/#5}}
          \cs_new_nopar:Nn\sample{\errmessage{Body executed}}
          \typeout{MISSING=\ifdefined\sample Y\else N\fi}
          \cs_new_nopar:Nn\sample:o{X#1}
          \typeout{AFTER=\sample:o{4}}
        \endgroup
        """#)
        XCTAssertEqual(messages, [
            "ERROR=kernel/missing-colon", "MISSING=N",
            "ERROR=kernel/non-base-function/o/o", "AFTER=X4"
        ])
    }

    func testConstructorMeaningsIncludeProtectionAndParagraphFlags() throws {
        let cases = [
            (#"\cs_new_nopar:cpn"#, #"\protected\def\expected{\exp_args:Nc\cs_new_nopar:Npn}"#),
            (#"\cs_gset_protected_nopar:cx"#, #"\protected\long\def\expected{\exp_args:Nc\cs_gset_protected_nopar:Nx}"#),
            (#"\cs_set_nopar:Ne"#, #"\protected\long\def\expected{\__cs_generate_from_signature:NNn\cs_set_nopar:Npe}"#),
            (#"\cs_set_protected_nopar:Npn"#, #"\protected\long\def\expected{\tex_protected:D\tex_def:D}"#),
            (#"\cs_new_protected_nopar:Npe"#,
             #"\protected\long\def\expected#1{\__kernel_chk_if_free_cs:N#1\cs_gset_protected_nopar:Npe#1}"#),
            (#"\cs_gset_nopar:Npx"#, #"\let\expected\xdef"#)
        ]
        for (name, definition) in cases {
            let messages = try evaluate(definition + #"\typeout{MATCH=\ifx\expected\#(name) Y\else N\fi}"#)
            XCTAssertEqual(messages, ["MATCH=Y"], name)
        }
    }

    func testSignatureAssignmentPrecedesTargetAndUsesCurrentSetter() throws {
        let messages = try evaluate(#"""
        \protected\long\def\expected{\__cs_generate_from_signature:NNn\cs_new_nopar:Npn}
        \typeout{CTOR=\ifx\expected\cs_new_nopar:Nn Y\else N\fi}
        \cs_new_nopar:Nn{\sample_grouped:n}{X#1}
        \typeout{GROUPED=\sample_grouped:n{1}}
        \def\observe{\immediate\write16{BEFORE=\ifdefined\sample_callback:n Y\else N\fi}}
        \afterassignment\observe
        \cs_new_nopar:Nn\sample_callback:n{C#1}
        \typeout{CREATED=\sample_callback:n{2}}
        \begingroup
          \let\cs_set_nopar:Npn\cs_set:Npn
          \cs_set_nopar:Nn\sample_bound:n{B#1}
          \long\def\explicitLong#1{B#1}
          \typeout{REBOUND=\ifx\sample_bound:n\explicitLong Y\else N\fi}
        \endgroup
        """#)
        XCTAssertEqual(messages, ["CTOR=Y", "GROUPED=X1", "BEFORE=N", "CREATED=C2", "REBOUND=Y"])
    }

    func testCurrentErrorHandlerCanReturn() throws {
        let messages = try evaluate(#"""
        \begingroup
          \def\msg_error:nnee#1#2#3#4{\immediate\write16{ERROR=#1/#2}}
          \def\sample_existing:n#1{X#1}
          \cs_new_nopar:Nn\sample_existing:n{R#1}
          \typeout{AFTER=\sample_existing:n{4}}
          \cs_new_nopar:Nn\sample_excess:nnnnnnnnnn{unused}
          \typeout{EXCESS=\ifdefined\sample_excess:nnnnnnnnnn Y\else N\fi}
        \endgroup
        """#)
        XCTAssertEqual(messages, [
            "ERROR=kernel/command-already-defined", "AFTER=R4",
            "ERROR=kernel/bad-number-of-arguments", "EXCESS=N"
        ])
    }

    func testExplicitDelimiterAndFunctionNameSplit() throws {
        let messages = try evaluate(#"""
        \cs_new_nopar:Npn\probeDelimited#1/#2!{#2#1}
        \typeout{DELIM=\probeDelimited A/B!}
        \protected\def\probeReport#1#2#3{\typeout{SPLIT=#1|#2|\ifodd#3Y\else N\fi}}
        \use:e{\probeReport\cs_split_function:N\external:NnTF}
        \use:e{\probeReport\cs_split_function:N\external}
        """#)
        XCTAssertEqual(messages, ["DELIM=BA", "SPLIT=external|NnTF|Y", "SPLIT=external||N"])
    }

    func testScopeProtectionAndExpansionOfNonLongDefinitions() throws {
        for operation in ["new", "set", "gset"] {
            for kind in ["nopar", "protected_nopar"] {
                for signature in ["Np", "cp", "N", "c"] {
                    for mode in ["n", "e", "x"] {
                        let command = "\\cs_\(operation)_\(kind):\(signature)\(mode)"
                        let function = signature.hasPrefix("N") ? #"\sample:n"# : "{sample:n}"
                        let explicit = signature.hasSuffix("p") ? "#1" : ""
                        let prefix = kind == "nopar" ? "" : #"\protected"#
                        let expected = mode == "n" ? #"\marker"# : "A"
                        let messages = try evaluate(#"""
                        \begingroup
                          \def\marker{A}
                          \#(command)\#(function)\#(explicit){\marker/#1}
                          \def\marker{B}
                          \#(prefix)\def\reference#1{\#(expected)/#1}
                          \typeout{MATCH=\ifx\sample:n\reference Y\else N\fi}
                        \endgroup
                        \typeout{GLOBAL=\cs_if_exist:NTF\sample:n{Y}{N}}
                        """#)
                        XCTAssertEqual(messages, ["MATCH=Y", operation == "set" ? "GLOBAL=N" : "GLOBAL=Y"],
                                       command)
                    }
                }
            }
        }
    }

    func testProtectedDefinitionsRejectParagraphArgumentsAndSurviveExpansion() throws {
        let messages = try evaluate(#"""
        \cs_new_protected_nopar:cn{sample_protected:n}{\typeout{CALL=#1}}
        \edef\saved{\sample_protected:n{ok}}
        \def\expected{\sample_protected:n{ok}}
        \typeout{HELD=\ifx\saved\expected Y\else N\fi}
        \saved
        """#)
        XCTAssertEqual(messages, ["HELD=Y", "CALL=ok"])
        XCTAssertThrowsError(try evaluate(#"""
        \cs_gset_protected_nopar:Npn\sample#1{ignored}
        \sample{A\par B}
        """#)) { error in
            XCTAssertTrue(String(describing: error).contains("Paragraph ended"), String(describing: error))
        }
    }

    func testPendingAssignmentCanReplaceTheProtectedSetter() throws {
        let messages = try evaluate(#"""
        \begingroup
          \def\observe{
            \immediate\write16{BEFORE=\ifdefined\sample_future:n Y\else N\fi}
            \let\cs_set_protected_nopar:Npn\cs_set:Npn}
          \afterassignment\observe
          \cs_set_protected_nopar:Nn\sample_future:n{S#1}
          \long\def\explicitLong#1{S#1}
          \typeout{CURRENT=\ifx\sample_future:n\explicitLong Y\else N\fi}
        \endgroup
        \typeout{LOCAL=\ifdefined\sample_future:n Y\else N\fi}
        """#)
        XCTAssertEqual(messages, ["BEFORE=N", "CURRENT=Y", "LOCAL=N"])
    }

    func testRejectsParagraphArgumentsAndInvalidDefinitions() {
        let cases = [
            (#"\cs_new_nopar:Npn\probeDelimited#1/{ignored}\probeDelimited{A\par B}/"#,
             "Paragraph ended"),
            (#"\cs_new_nopar:Nn\sample:n{ignored}\sample:n{First\par Second}"#,
             "Paragraph ended"),
            (#"\def\sample:n#1{}\cs_new_nopar:Nn\sample:n{changed}"#,
             "already defined"),
            (#"\cs_new_nopar:Nn\sample{oops}"#,
             "contains no ':'."),
            (#"\cs_new_nopar:Nn\sample:o{oops}"#,
             "is not a base function"),
            (#"\cs_new_nopar:Nn\sample:nnnnnnnnnn{oops}"#,
             "cannot be defined with 10 arguments"),
            (#"\cs_new_nopar:Nn\sample:n{#2}"#,
             "Undefined parameter in macro definition"),
            (#"\cs_new_nopar:Nn 7 {oops}"#,
             "contains no ':'."),
        ]
        for (source, expected) in cases {
            XCTAssertThrowsError(try evaluate(source), source) { error in
                XCTAssertTrue(String(describing: error).contains(expected), "\(source): \(error)")
            }
        }
    }
}
