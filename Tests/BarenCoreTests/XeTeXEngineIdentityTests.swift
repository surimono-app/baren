import XCTest
@testable import BarenCore

final class XeTeXEngineIdentityTests: XCTestCase {
    private func run(_ body: String, format: XeCharacterFormat? = .latex,
                     profile: BarenEngineProfile = .standard, files: [String: String] = [:]) throws -> [String] {
        let source = #"""
        \documentclass{baren}
        \endlinechar=-1\relax\newlinechar=-1\relax
        \#(body)
        \begin{document}X\end{document}
        """#
        var inputs = files
        inputs["main.tex"] = source
        let job = EngineJob(project: try ProjectInputs(files: inputs), fontProfile: .computerModern,
                            engineProfile: profile, outputProduct: .events,
                            xeInput: format == nil ? nil : XeTeXInputSession(),
                            xeCharacterFormat: format ?? .latex)
        return try job.run("main.tex").messages
    }

    func testVersionIsAnIntegerAndRevisionExpands() throws {
        let source = #"""
        \edef\version{\the\XeTeXversion\XeTeXrevision}
        \ifnum\XeTeXversion=0 \message{V=\version}\fi
        \message{\meaning\XeTeXversion/\meaning\XeTeXrevision}
        """#
        for format in [XeCharacterFormat.plain, .latex] {
            XCTAssertEqual(try run(source, format: format), ["V=0.999998", #"\XeTeXversion/\XeTeXrevision"#])
        }
    }

    func testPrimitiveTestUsesOriginalNameAndMeaning() throws {
        XCTAssertEqual(try run(#"""
        \let\saved\XeTeXversion
        \ifprimitive\XeTeXversion\message{yes:\the\currentiftype}\fi
        \unless\ifprimitive\saved\message{renamed}\fi
        {\def\XeTeXversion{0}\ifprimitive\XeTeXversion\else\message{macro}\fi}
        \def\XeTeXversion{1}\let\XeTeXversion\saved
        \ifprimitive\XeTeXversion\message{restored}\fi
        \ifprimitive\pdfstrcmp\else\message{format alias}\fi
        """#), ["yes:22", "renamed", "macro", "restored", "format alias"])
    }

    func testStringPoolOrderRespectsSurrogatesAndCanonicalSpelling() throws {
        let input = #"""
        \def\word{co}\edef\same{\strcmp{\word de}{code}}
        \message{\same/\strcmp{𐀀}{\Uchar"E000 }/\strcmp{é}{e\Uchar"301 }}
        \message{\strcmp{a}{a\Uchar0 }/\strcmp{a}{ab}/\strcmp{z}{a}}
        """#
        XCTAssertEqual(try run(input, format: .plain), ["0/-1/1", "-1/-1/1"])
        XCTAssertEqual(try run(input), ["0/-1/1", "-1/-1/1"])
        XCTAssertThrowsError(try run(#"\message{\strcmp{a}b}"#))
    }

    func testSharedCommandsAndLocalDefinitionsDoNotRestorePdfTeX() throws {
        let probe = #"""
        \ifdefined\pdfoutput\message{wrong}\fi
        \ifdefined\pdftexversion\message{wrong}\fi
        \ifdefined\ifpdfprimitive\message{wrong}\fi
        {\def\pdfoutput{replaced}\message{\pdfoutput}}
        \ifdefined\pdfoutput\message{wrong}\fi
        \ifprimitive\pdfsavepos\message{shared}\fi
        \ifdefined\pdfstrcmp\message{alias=\pdfstrcmp{x}{x}}\fi
        """#
        XCTAssertEqual(try run(probe, format: .plain), ["replaced", "shared"])
        XCTAssertEqual(try run(probe), ["replaced", "shared", "alias=0"])
        XCTAssertThrowsError(try run(#"\message{\pdftexbanner}"#))
    }

    func testKernelAliasesRetainTheirOriginalMeaning() throws {
        XCTAssertEqual(try run(#"""
        \ExplSyntaxOn
        \def\strcmp#1#2{wrong}
        \message{\tex_strcmp:D{a}{z}/\pdfstrcmp{a}{b}}
        \message{\meaning\tex_pagewidth:D/\meaning\tex_lastypos:D/\meaning\tex_savepos:D}
        \sys_if_engine_xetex:T{\message{\c_sys_engine_str}}
        \sys_if_engine_pdftex:T{\message{wrong}}
        \ExplSyntaxOff
        """#), ["-1/-1", #"\pdfpagewidth/\pdflastypos/\pdfsavepos"#, "xetex"])
    }

    func testXDVSelectsTheXeTeXDriverAndLoadsTheRequestedFile() throws {
        for (request, driver) in [("", "xetex"), ("xetex", "xetex"), ("xdvipdfmx", "xetex"), ("dvisvgm", "dvisvgm")] {
            let body = #"""
            \ExplSyntaxOn
            \sys_load_backend:n{\#(request)}
            \sys_if_output_dvi:T{\message{\c_sys_engine_str/\c_sys_output_str/\c_sys_backend_str}}
            \sys_load_backend:n{\#(driver)}
            \ExplSyntaxOff
            """#
            let files = ["l3backend-" + driver + ".def": #"\message{loaded}"#]
            XCTAssertEqual(try run(body, files: files), ["loaded", "xetex/dvi/" + driver])
        }
        XCTAssertThrowsError(try run(#"\ExplSyntaxOn\sys_load_backend:n{xetex}"#)) { error in
            XCTAssertTrue(String(describing: error).contains("l3backend-xetex"))
        }
    }

    func testIncompatibleBackendAndProfileFailBeforeLoading() throws {
        for name in ["pdftex", "pdfmode", "dvips", "dvipdfmx"] {
            XCTAssertThrowsError(try run(#"\ExplSyntaxOn\sys_load_backend:n{\#(name)}"#)) { error in
                XCTAssertTrue(String(describing: error).contains("inconsistent with XeTeX"))
            }
        }
        for profile in [BarenEngineProfile.pdfTeX, .pTeX, .upTeX, .dvi] {
            XCTAssertThrowsError(try run("", profile: profile)) { error in
                XCTAssertTrue(String(describing: error).contains("separate engine profile"))
            }
        }
    }

    func testOrdinaryJobsDoNotSeeXeTeXIdentities() throws {
        XCTAssertEqual(try run(#"""
        \message{\meaning\XeTeXversion/\meaning\XeTeXrevision/\meaning\strcmp/\meaning\ifprimitive}
        \ExplSyntaxOn\message{\c_sys_engine_str}\ExplSyntaxOff
        """#, format: nil), ["undefined/undefined/undefined/undefined", "pdftex"])
    }
}
