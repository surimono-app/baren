import XCTest
@testable import BarenCore

final class JapaneseVersionTests: XCTestCase {
    private func messages(_ source: String, _ profile: BarenEngineProfile) throws -> [String] {
        try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex": source], engineProfile: profile).messages
    }

    // Both Unicode upLaTeX and EUC-compatible pLaTeX use e-upTeX p4.1.1-u1.30-230214.
    func testIntegerVersionsAndExpandableRevisions() throws {
        let source = #"""
        \count255=\ptexversion\relax
        \typeout{\the\count255/\the\ptexminorversion/\the\epTeXversion/\the\uptexversion}
        \typeout{\number\ptexversion.\number\ptexminorversion\ptexrevision-u\number\uptexversion\uptexrevision-\number\epTeXversion}
        \typeout{\number\numexpr\ptexversion*100+\ptexminorversion+\uptexversion\relax}
        \edef\p{\ptexrevision/\uptexrevision}\def\q{.1/.30}
        \typeout{\ifx\p\q Y\else N\fi}
        \edef\p{\ptexversion/\noexpand\uptexrevision}\def\q{\ptexversion/\uptexrevision}
        \typeout{\ifx\p\q Y\else N\fi}
        \typeout{\ifx\ptexminorversion\uptexversion Y\else N\fi}
        \typeout{\number\ucs"3000}
        """#
        for profile in [BarenEngineProfile.upTeX, .pTeX] {
            XCTAssertEqual(try messages(source, profile),
                           ["4/1/230214/1", "4.1.1-u1.30-230214", "402", "Y", "Y", "N",
                            profile == .upTeX ? "12288" : "41377"], profile.rawValue)
        }
    }

    func testDynamicNamesAndSavedPrimitives() throws {
        let source = #"""
        \def\probe#1#2{%
          \let\saved#1\relax
          \typeout{\ifdefined#1Y\else N\fi/\ifpdfprimitive#1Y\else N\fi/\ifx#1\saved Y\else N\fi/\ifpdfprimitive\saved Y\else N\fi}%
          {\def#1{shadow}%
           \typeout{\ifpdfprimitive#1Y\else N\fi/\meaning\saved/#2\saved}%
           \let#1\saved\relax
           \typeout{\ifpdfprimitive#1Y\else N\fi}}}
        \def\check#1#2{\ifcsname#1\endcsname\expandafter\probe\csname#1\endcsname{#2}\else\typeout{missing}\fi}
        \def\version{version}\def\revision{revision}
        \check{ptex\version}{\number}
        \check{ptexminor\version}{\number}
        \check{ptex\revision}{}
        \check{epTeX\version}{\number}
        \check{uptex\version}{\number}
        \check{uptex\revision}{}
        """#
        let expected = [#"\ptexversion/4"#, #"\ptexminorversion/1"#, #"\ptexrevision/.1"#,
                        #"\epTeXversion/230214"#, #"\uptexversion/1"#, #"\uptexrevision/.30"#]
        for profile in [BarenEngineProfile.upTeX, .pTeX] {
            XCTAssertEqual(try messages(source, profile), expected.flatMap { ["Y/Y/Y/N", "N/" + $0, "Y"] },
                           profile.rawValue)
        }
        for profile in [BarenEngineProfile.standard, .pdfTeX, .dvi] {
            XCTAssertEqual(try messages(source, profile), Array(repeating: "missing", count: 6), profile.rawValue)
        }
    }

    func testNoexpandDistinguishesRevisionsFromInternalIntegers() throws {
        for profile in [BarenEngineProfile.upTeX, .pTeX] {
            let job = try EngineJob(project: ProjectInputs(files: [:]), fontProfile: .computerModern, engineProfile: profile)
            for name in ["ptexversion", "ptexminorversion", "epTeXversion", "uptexversion", "ptexrevision", "uptexrevision"] {
                var token = job.controlToken(name)
                token.protected = true
                XCTAssertEqual(job.actsAsRelaxAfterNoexpand(token), name.hasSuffix("revision"), name)
            }
        }
    }

    func testNoexpandOnAliasesAndShadowedVersion() throws {
        // The pinned e-upTeX formats compare all three tokens unequal to \relax.
        let source = #"""
        \let\r\uptexrevision \let\v\uptexversion
        \typeout{\expandafter\meaning\noexpand\r}
        \typeout{\expandafter\meaning\noexpand\v}
        {\def\uptexversion{x}\typeout{\expandafter\meaning\noexpand\uptexversion}}
        \typeout{\expandafter\ifx\noexpand\r\relax Y\else N\fi}
        \typeout{\expandafter\ifx\noexpand\v\relax Y\else N\fi}
        {\def\uptexversion{x}\typeout{\expandafter\ifx\noexpand\uptexversion\relax Y\else N\fi}}
        \typeout{\r/\number\v/\number\uptexversion}
        """#
        for profile in [BarenEngineProfile.upTeX, .pTeX] {
            XCTAssertEqual(try messages(source, profile),
                           [#"\relax"#, #"\uptexversion"#, #"\relax"#, "N", "N", "N", ".30/1/1"], profile.rawValue)
        }
    }

    func testIntegerVersionIsDefinedButCannotBeTypesetOrAssigned() throws {
        let unsupported = #"Unsupported control sequence \uptexversion"#
        for profile in [BarenEngineProfile.upTeX, .pTeX] {
            for (body, reason) in [
                (#"Test \uptexversion."#, unsupported),
                (#"\uptexversion=2"#, unsupported),
                (#"\advance\uptexversion by 1"#, "Expected a count or dimension register after advance")
            ] {
                // A missing primitive skips the body and must fail the test.
                let source = #"\ifdefined\uptexversion "# + body + #"\fi\end"#
                XCTAssertThrowsError(try messages(source, profile), body) { error in
                    XCTAssertEqual((error as? EngineDiagnostic)?.reason, reason, body)
                }
            }
        }
    }
}
