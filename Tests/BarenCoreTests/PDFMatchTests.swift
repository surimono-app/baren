import XCTest
@testable import BarenCore

final class PDFMatchTests: XCTestCase {
    private func trace(_ source: String, _ profile: BarenEngineProfile = .pdfTeX) throws -> [String] {
        try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex": source], engineProfile: profile).messages
    }

    func testDimensionAndNumberChecksWithOptionalUnits() throws {
        let source = #"""
        \def\test#1{\typeout{M=\pdfmatch{^([0-9]+([.,][0-9]+)?|[.,][0-9]+)(em|ex|cm|mm|in|pc|pt|dd|cc|bp|sp|nd|nc|px)? *$}{#1}:\pdflastmatch0:\pdflastmatch1:\pdflastmatch2:\pdflastmatch3}}
        \test{.2px}\test{32,5em }\test{7bp}\test{7ptXX}
        \def\value{--12 }
        \typeout{A=\ifcase\pdfmatch{^-*[0-9]+ *$}{\value}zero\or one\else other\fi}
        """#
        for mode in [BarenEngineProfile.standard, .dvi, .pdfTeX] {
            XCTAssertEqual(try trace(source, mode), [
                "M=1:0->.2px:0->.2:-1->:2->px", "M=1:0->32,5em :0->32,5:2->,5:4->em",
                "M=1:0->7bp:0->7:-1->:1->bp", "M=0:-1->:-1->:-1->:-1->", "A=one"
            ])
        }
    }

    func testExpandedParametersCapturesAndJobLifetime() throws {
        let source = #"""
        \let\pm\pdfmatch \let\lm\pdflastmatch
        \typeout{BEFORE=\lm0}
        \def\doit#1{\edef\res{\pm#1}\typeout{M=\res,\lm0,\lm1,\lm2,\lm3}}
        \doit{icase subcount 2 {(a)(b)}{ABC}}
        \doit{subcount 3 {(x)(a)(b)}{xxab}}
        \doit{subcount 0 {(y)}{yy}}
        \doit{subcount -1 {(y)}{yy}}
        \doit{{(a|ab)(b?)}{ab}}
        \doit{{^(a)?$}{}}
        \doit{{(a)?(b)}{b}}
        \doit{{[^a-z]+}{Abc}}
        {\doit{icase {[a-c]+}{xBAC}}}
        \typeout{OUT=\lm0/\lm99999}
        \typeout{IN=\pm{(A)}{z\lm0x},\lm1}
        \typeout{NEST=\pm{a}{\pm{a}{aa}a},\lm0}
        """#
        XCTAssertEqual(try trace(source), [
            "BEFORE=-1->", "M=1,0->AB,0->A,-1->,-1->", "M=1,1->xab,1->x,2->a,-1->",
            "M=1,-1->,-1->,-1->,-1->", "M=1,0->y,0->y,-1->,-1->",
            "M=1,0->ab,0->a,1->b,-1->", "M=1,0->,-1->,-1->,-1->", "M=1,0->b,-1->,0->b,-1->",
            "M=1,0->A,-1->,-1->,-1->", "M=1,1->BAC,-1->,-1->,-1->",
            "OUT=1->BAC/-1->", "IN=1,5->A", "NEST=1,1->a"
        ])
        XCTAssertEqual(try trace(#"\typeout{NEW=\pdflastmatch0}"#), ["NEW=-1->"])
    }

    func testIntervalsAreBytesAndNulTerminatesEachOperand() throws {
        let source = #"""
        \catcode0=12 \catcode255=12
        \typeout{A=\pdfmatch{b}{a^^@b}/\pdfmatch{a.b}{a^^@b}}
        \typeout{B=\pdfmatch{a^^@b}{zzzaz}/\pdflastmatch0}
        \typeout{C=\pdfmatch{a}{^^ffa}/\pdflastmatch0}
        \typeout{D=\pdfmatch{a.b}{a^^ffb}/\pdfstrcmp{\pdflastmatch0}{0->a^^ffb}}
        \typeout{E=\pdfmatch{[[:alpha:]]+[[:space:]][[:digit:]]+}{abc 012}/\pdflastmatch0}
        """#
        XCTAssertEqual(try trace(source), ["A=0/0", "B=1/3->a", "C=1/1->a", "D=1/0", "E=1/0->abc 012"])
    }

    func testLeftmostLongestAndSameLengthBranchOrder() throws {
        let subject = #"""
        \def\match#1#2{\typeout{M=\pdfmatch{#1}{#2},\pdflastmatch0,\pdflastmatch1,\pdflastmatch2}}
        \match{(a|ab)}{zabc}\match{(a|ab)(b?)}{ab}\match{(a?)(a?)}{a}
        \match{(a*)(a+)}{aaaa}\match{(ab|cd)+}{abcdab}\match{(a(b)?)+}{aba}
        \match{a*}{bb}\match{a$}{abca}\match{(a?)*}{}\match{[-.a-c]+}{a-b..c}
        """#
        XCTAssertEqual(try trace(subject), [
            "M=1,1->ab,1->ab,-1->", "M=1,0->ab,0->a,1->b", "M=1,0->a,0->a,1->",
            "M=1,0->aaaa,0->aaa,3->a", "M=1,0->abcdab,4->ab,-1->", "M=1,0->aba,2->a,1->b",
            "M=1,0->,-1->,-1->", "M=1,3->a,-1->,-1->", "M=1,0->,0->,-1->", "M=1,0->a-b..c,-1->,-1->"
        ])
    }

    func testMatchCountAndInvalidExpressionDoNotAllocateByUserIndex() throws {
        let source = #"""
        \def\find#1{\typeout{M=\pdfmatch#1{(a)(b)(c)(d)(e)(f)(g)(h)(i)(j)(k)}{abcdefghijk},\pdflastmatch9,\pdflastmatch10,\pdflastmatch11}}
        \find{}\find{subcount 2147483647 }
        \typeout{X=\pdfmatch{[x}{chr},\pdfmatch{(}{ab},\pdfmatch{[z-f]}{xx},\pdflastmatch11}
        \typeout{Y=\pdfmatch{xyz}{abc},\pdflastmatch0}
        """#
        XCTAssertEqual(try trace(source), [
            "M=1,8->i,-1->,-1->", "M=1,8->i,9->j,10->k", "X=-1,-1,-1,10->k", "Y=0,-1->"
        ])
        XCTAssertThrowsError(try trace(#"\typeout{X=\pdflastmatch-1}"#))
        XCTAssertThrowsError(try trace(#"\typeout{X=\pdfmatch{[[.a.]]}{aa}}"#)) {
            XCTAssertTrue(String(describing: $0).contains("Unsupported pdfmatch"))
        }
        for profile in [BarenEngineProfile.pTeX, .upTeX] {
            XCTAssertEqual(try trace(#"\ifdefined\pdfmatch\bad\fi\ifdefined\pdflastmatch\bad\fi\typeout{ok}"#, profile), ["ok"])
            XCTAssertThrowsError(try trace(#"\edef\x{\pdfmatch{a}{b}}"#, profile))
        }
    }

    func testCountedRepetitionsKeepTheLastParticipatingCapture() throws {
        // pdfTeX observations: byte offsets include the unmatched prefix;
        // repeating an atom is distinct from repeating the capturing group.
        let source = #"""
        \def\probe#1#2{\typeout{M=\pdfmatch{#1}{#2},\pdflastmatch0,\pdflastmatch1,\pdflastmatch2}}
        \probe{(a{2})}{zaaab}
        \probe{(a{1,3})}{zaaaab}
        \probe{(a{2,})}{zaaaaab}
        \probe{^([a-z]{3}(-[a-z]{3}){0,2})?$}{abc-def-ghi}
        \probe{^([a-z]{3}(-[a-z]{3}){0,2})?$}{}
        \probe{(a{0})}{zz}
        \probe{(a){0}}{zz}
        \probe{(ab){1,3}}{zababab}
        \probe{(ab){2,}}{zababab}
        \probe{^([0-9]{02}){0,}$}{2345}
        \probe{(a{1,3})(aa)}{zaaaa}
        \probe{(ab|cd){2,3}b}{abcdb}
        \probe{(a{2}|b{2,4})}{zaabbbb}
        \probe{(x{2,})}{x}
        \typeout{I=\pdfmatch icase subcount 2 {^[a-z]{1,8}(-[a-z0-9]{1,8})*$}{en-Latn-US},\pdflastmatch1}
        """#
        for profile in [BarenEngineProfile.standard, .dvi, .pdfTeX] {
            XCTAssertEqual(try trace(source, profile), [
                "M=1,1->aa,1->aa,-1->", "M=1,1->aaa,1->aaa,-1->", "M=1,1->aaaaa,1->aaaaa,-1->",
                "M=1,0->abc-def-ghi,0->abc-def-ghi,7->-ghi", "M=1,0->,-1->,-1->",
                "M=1,0->,0->,-1->", "M=1,0->,-1->,-1->", "M=1,1->ababab,5->ab,-1->",
                "M=1,1->ababab,5->ab,-1->", "M=1,0->2345,2->45,-1->", "M=1,1->aaaa,1->aa,3->aa",
                "M=1,0->abcdb,2->cd,-1->", "M=1,1->aa,1->aa,-1->", "M=0,-1->,-1->,-1->",
                "I=1,7->-US"
            ])
        }
    }

    func testBadIntervalLeavesThePreviousMatchesAvailable() throws {
        let source = #"""
        \typeout{T=\pdfmatch{(ab){1,3}}{zababab}}
        \def\bad#1{\typeout{B=\pdfmatch{#1}{aaa},\pdflastmatch0,\pdflastmatch1}}
        \bad{a{3,1}}\bad{a{2,b}}\bad{a{2,,}}\bad{{1}}\bad{^{2}}
        \bad{a{999999999999999999999999999999}}
        \typeout{N=\pdfmatch{a{4,}}{aaa},\pdflastmatch0,\pdflastmatch1}
        """#
        XCTAssertEqual(try trace(source), ["T=1"] + Array(repeating: "B=-1,1->ababab,5->ab", count: 6)
            + ["N=0,-1->,-1->"])
        let literal = try PDFMatch(pattern: Array(#"\{[0-9]{2}\}"#.utf8), ignoreCase: false)
        XCTAssertEqual(try literal.ranges(in: Array("a{23}".utf8), count: 1) { _ in }, [1..<5])
    }

    func testNestedIntervalsHaveAFiniteCompilationBudget() throws {
        for pattern in ["((a{90}){90}){90}", "((a{0}){200}){200}"] {
            XCTAssertThrowsError(try trace("\\typeout{M=\\pdfmatch{\(pattern)}{aaa}}")) {
                XCTAssertTrue(String(describing: $0).contains("PDF match limit exceeded"))
            }
        }
        var cost = 0
        let matcher = try PDFMatch(pattern: Array("^(a|aa){1,200}b$".utf8), ignoreCase: false) { cost += $0 }
        XCTAssertGreaterThan(cost, 200)
        // Only request the whole match; the two alternatives differ in width.
        enum Interrupted: Error { case stop }
        XCTAssertThrowsError(try matcher.ranges(in: [UInt8](repeating: 97, count: 250), count: 1) { charge in
            XCTAssertEqual(charge, 256)
            throw Interrupted.stop
        }) { XCTAssertTrue($0 is Interrupted) }
    }

    func testRepeatedCapturesRejectUnstablePartitionsWhenObservable() throws {
        // The same overall bytes can give different final captures: e.g.
        // "aa" as "aa" or "a" + "a". Do not guess a submatch policy.
        for pattern in ["(a?){1,2}", "(aa|a){0,3}", "(a{1,2}){2,}", "((ab){0,1}){2}"] {
            XCTAssertThrowsError(try trace("\\typeout{M=\\pdfmatch{\(pattern)}{aa}}")) {
                XCTAssertTrue(String(describing: $0).contains("Unsupported pdfmatch"))
            }
        }
        let source = #"""
        \typeout{M=\pdfmatch subcount 1 {(aa|a){0,3}}{aa},\pdflastmatch0,\pdflastmatch1}
        \typeout{Z=\pdfmatch{(aa|a){0}}{aa},\pdflastmatch0,\pdflastmatch1}
        \typeout{E=\pdfmatch{(ab|cd){1,3}}{abcd},\pdflastmatch0,\pdflastmatch1}
        \typeout{B=\pdfmatch{(a?){1,2}[}{a},\pdflastmatch0}
        """#
        XCTAssertEqual(try trace(source), ["M=1,0->aa,-1->", "Z=1,0->,-1->", "E=1,0->abcd,2->cd", "B=-1,0->abcd"])
    }

    func testRepetitionAliasesShareTheOrdinaryLoopAndKeepPriorAlternativeMarks() throws {
        // The pinned pdfTeX keeps the last participating arm even when the
        // last copy chose another arm; clearing all nested marks would lose it.
        let source = #"""
        \def\probe#1#2{\typeout{M=\pdfmatch{#1}{#2},\pdflastmatch0,\pdflastmatch1,\pdflastmatch2,\pdflastmatch3}}
        \probe{((a)|(b)){2}}{ba}
        \probe{((a)|(b)){1,3}}{bab}
        \probe{(a{1,2})+}{aaa}
        \probe{(a{1,2}){1,}}{aaa}
        \probe{(a{1,2})*}{aaa}
        \probe{(a{1,2}){0,}}{aaa}
        \typeout{L=\pdfmatch subcount 1 {(a|aa){2}}{aaaa},\pdflastmatch0}
        \typeout{N=\pdfmatch{(a|aa){2}}{zzz},\pdflastmatch0,\pdflastmatch1}
        """#
        XCTAssertEqual(try trace(source), ["M=1,0->ba,1->a,1->a,0->b", "M=1,0->bab,2->b,1->a,2->b"]
            + Array(repeating: "M=1,0->aaa,2->a,-1->,-1->", count: 4)
            + ["L=1,0->aaaa", "N=0,-1->,-1->"])
        for suffix in ["*", "{0,}", "+", "{1,}"] {
            let pattern = "^[a-z]{1,8}(-[a-z0-9]{1,8})" + suffix + "$"
            XCTAssertEqual(try trace("\\typeout{I=\\pdfmatch icase subcount 2 {\(pattern)}{en-Latn-US},\\pdflastmatch1}"),
                           ["I=1,7->-US"])
        }
    }

    func testIntervalsProtectEnclosingGroupsButStillAllowEarlierCaptures() throws {
        // On "aba" the reference's first group is "aba", not "a".
        // Its boundary is observable even with the inner group excluded.
        for (pattern, input) in [("((a|ab){0,2})(.*)", "aba"), ("((a|ab){2})(b*)", "aabb"),
                                 ("((a{2,3}){0,2})(a*)", "aaaa"), ("((|a){0,})(.*)", "a"),
                                 ("(a(b?)?){1,}(a*)", "aa"), ("(a{0,2}|b)*(b*)", "ab"),
                                 ("(a{0}|b)+(.*)", "bb")] {
            XCTAssertThrowsError(try trace("\\typeout{M=\\pdfmatch subcount 2 {\(pattern)}{\(input)}}")) {
                XCTAssertTrue(String(describing: $0).contains("Unsupported pdfmatch expression"), pattern)
            }
        }
        let source = #"""
        \typeout{E=\pdfmatch subcount 2 {(x)((a|ab){0,2})(.*)}{xaba},\pdflastmatch0,\pdflastmatch1}
        \typeout{W=\pdfmatch subcount 1 {((a|ab){0,2})(.*)}{aba},\pdflastmatch0}
        """#
        XCTAssertEqual(try trace(source), ["E=1,0->xaba,0->x", "W=1,0->aba"])
    }

    func testUnboundedTailChecksEmptyCapturesWithoutRejectingOrdinaryAlternatives() throws {
        // The original chooses "a" for these loops, but "aba" for {0,2}.
        for suffix in ["*", "{0,}", "+", "{1,}"] {
            let source = """
            \\typeout{A=\\pdfmatch{((a|ab)\(suffix))(.*)}{aba},\\pdflastmatch1,\\pdflastmatch2}
            \\typeout{B=\\pdfmatch{((ab|a)\(suffix))(.*)}{aba},\\pdflastmatch1,\\pdflastmatch2}
            """
            XCTAssertEqual(try trace(source), ["A=1,0->a,0->a", "B=1,0->aba,2->a"])
        }
        // The original sometimes keeps a nested empty mark which the NFA
        // loses, e.g. group 3 of ((a{0}|())a){2,} on "aa" is "1->".
        for (pattern, count) in [("(a()){2,}(.*)", 3), ("((|)a){2,}(.*)", 3),
                                 ("(a()){3,}(.*)", 3), ("((a{0}|())a){2,}(.*)", 4),
                                 ("((a{0}|())a){2,3}(.*)", 4), ("(a{0}|a)(.*)", 2),
                                 ("(a($)|a){2,}(.*)", 3), ("((^a)|a){2}(.*)", 2)] {
            XCTAssertThrowsError(try trace("\\typeout{M=\\pdfmatch subcount \(count) {\(pattern)}{aaa}}")) {
                XCTAssertTrue(String(describing: $0).contains("Unsupported pdfmatch expression"), pattern)
            }
        }
        let source = #"""
        \typeout{F=\pdfmatch{(a()){2}(.*)}{aaa},\pdflastmatch1,\pdflastmatch2}
        \typeout{T=\pdfmatch subcount 1 {(a()){2,}(.*)}{aaa},\pdflastmatch0}
        \typeout{A=\pdfmatch subcount 1 {((^a)|a){2}(.*)}{aa},\pdflastmatch0}
        \typeout{N=\pdfmatch{(a()){2,}}{b},\pdflastmatch0}
        """#
        XCTAssertEqual(try trace(source), ["F=1,1->a,2->", "T=1,0->aaa", "A=1,0->aa", "N=0,-1->"])
    }

    func testUnsupportedQuantifiersDoNotHideMalformedExpressions() throws {
        for pattern in ["a{,2}", "a{,}", "a{2}{3}", "a{2}?", "a{2}*"] {
            XCTAssertThrowsError(try trace("\\typeout{M=\\pdfmatch{\(pattern)}{aaaaaa}}")) {
                XCTAssertTrue(String(describing: $0).contains("Unsupported pdfmatch expression"), pattern)
            }
        }
        let source = #"""
        \typeout{T=\pdfmatch{(x)}{xy}}
        \def\probe#1{\typeout{M=\pdfmatch{#1}{a},\pdflastmatch0,\pdflastmatch1}}
        \probe{a{,2}[}\probe{a{2}*[}\probe{a{2}{3}(}\probe{a{,x}}\probe{a{32768}}\probe{a{2}{3,1}}
        """#
        XCTAssertEqual(try trace(source), ["T=1"] + Array(repeating: "M=-1,0->x,0->x", count: 6))
        for length in [4097, 32767] {
            XCTAssertThrowsError(try trace("\\typeout{M=\\pdfmatch{a{\(length)}}{a}}")) {
                XCTAssertTrue(String(describing: $0).contains("PDF match limit exceeded"))
            }
        }
    }

    func testUTF8SubjectsUseByteOffsetsAndRecoverTheOriginalOctets() throws {
        let source = #"""
        \typeout{A=\pdfmatch{a}{éa}/\pdflastmatch0}
        \typeout{B=\pdfmatch{a}{猫a}/\pdflastmatch0}
        \typeout{C=\pdfmatch{.+}{猫}/\pdfstrcmp{\pdflastmatch0}{0->猫}}
        \typeout{D=\pdfmatch{.+}{é}/\pdfstrcmp{\pdflastmatch0}{0->é}}
        """#
        XCTAssertEqual(try trace(source), ["A=1/2->a", "B=1/3->a", "C=1/0", "D=1/0"])
    }

    func testAuxiliaryGroupPublishesItsMatchesBeforeAfterAux() throws {
        let source = #"""
        \documentclass{baren}\makeatletter
        \AddToHook{enddocument/afteraux}{\typeout{AUX=\pdflastmatch0/\expandafter\string\the\font}}
        \begin{document}
        \@starttoc{toc}
        \edef\tmp{\pdfmatch{B}{B}}
        \immediate\write\@auxout{\string\edef\string\hello{\string\pdfmatch{X}{zzX}}}
        \immediate\write\@auxout{\string\font\string\newname=cmr10\string\relax}
        X\end{document}
        """#
        let output = try Baren.compileProject(entry: "main.tex", files: ["main.tex": source],
                                              maxPasses: 1, fontProfile: .computerModern)
        XCTAssertEqual(output.document.messages.filter { $0.hasPrefix("AUX=") }, [#"AUX=2->X/\newname"#])
    }

    func testAmbiguousPrefixIsBoundedAndPollsForInterruption() throws {
        let matcher = try PDFMatch(pattern: Array("^(a|aa)*b$".utf8), ignoreCase: false)
        let subject = [UInt8](repeating: 97, count: 4000)
        var cost = 0
        XCTAssertNil(try matcher.ranges(in: subject, count: 10, spend: { cost += $0 }))
        XCTAssertGreaterThan(cost, 1024)
        XCTAssertLessThan(cost, 20 * subject.count)
        enum Interrupted: Error { case stop }
        XCTAssertThrowsError(try matcher.ranges(in: subject, count: 10) { _ in throw Interrupted.stop })
        XCTAssertThrowsError(try PDFMatch(pattern: Array(String(repeating: "(", count: 17).utf8), ignoreCase: false))
        XCTAssertThrowsError(try matcher.ranges(in: [UInt8](repeating: 97, count: 65_537), count: 1) { _ in })
    }
}
