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
        XCTAssertThrowsError(try trace(#"\typeout{X=\pdfmatch{a{2}}{aa}}"#)) {
            XCTAssertTrue(String(describing: $0).contains("Unsupported pdfmatch"))
        }
        for profile in [BarenEngineProfile.pTeX, .upTeX] {
            XCTAssertEqual(try trace(#"\ifdefined\pdfmatch\bad\fi\ifdefined\pdflastmatch\bad\fi\typeout{ok}"#, profile), ["ok"])
            XCTAssertThrowsError(try trace(#"\edef\x{\pdfmatch{a}{b}}"#, profile))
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
