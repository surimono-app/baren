import XCTest
@testable import BarenCore

final class PDFPageResourceTests: XCTestCase {
    private func compile(_ preamble: String, _ body: String = "X",
                         profile: BarenEngineProfile = .pdfTeX) throws -> PageDocument {
        let text = "\\documentclass{probe}\n" + preamble + "\n\\begin{document}\n" + body + "\n\\end{document}"
        return try Baren.compileProject(entry: "main.tex", files: ["main.tex": text, "probe.cls": ""],
                                        engineProfile: profile).document
    }

    // Values and resource order checked against pdfTeX 1.40.26 with the
    // ordinary pdflatex format, -no-shell-escape and a second pass.
    func testReservationsAcrossGroupsAndLateDictionaries() throws {
        let result = try compile(#"""
        \typeout{BEFORE=\the\pdflastobj}
        \pdfobj reserveobjnum \edef\idg{\the\pdflastobj}
        {\pdfobj reserveobjnum \xdef\idp{\number\pdflastobj}}
        \let\reserve\pdfobj\let\objno\pdflastobj
        \reserve reserveobjnum \edef\idc{\the\objno}
        \typeout{IDS=\idg/\idp/\idc}
        {\edef\entries{/Pattern \idp\space 0 R /ExtGState \idg\space 0 R /ColorSpace \idc\space 0 R}%
        \expandafter\global\expandafter\pdfpageresources\expandafter{\entries}}
        \typeout{LIST=\the\pdfpageresources}
        """#, #"""
        Hello
        \immediate\pdfobj useobjnum \idg {<<>>}
        \immediate\pdfobj useobjnum \idp {<< >>}
        \def\pattern{/Table [/Pattern /DeviceRGB]}
        \immediate\reserve useobjnum \idc {<<\pattern>>}
        \typeout{FINAL=\the\pdflastobj}
        """#)
        XCTAssertEqual(result.messages.filter { $0.contains("=") }, [
            "BEFORE=0", "IDS=1/2/3", "LIST=/Pattern 2 0 R /ExtGState 1 0 R /ColorSpace 3 0 R", "FINAL=3",
        ])
        XCTAssertEqual(result.pages.count, 1)
    }

    func testLastObjectFollowsImmediateWriteOrder() throws {
        let doc = try compile(#"""
        \pdfobj reserveobjnum \pdfobj reserveobjnum
        \pdfpageresources{/Pattern 1 0 R /ExtGState 2 0 R}
        """#, #"""
        X
        \immediate\pdfobj useobjnum 2 {<<>>}
        \typeout{SECOND=\the\pdflastobj}
        {\immediate\pdfobj useobjnum 1 {<<\ifnum\pdflastobj=2 \else\bad\fi>>}}
        \typeout{FIRST=\the\pdflastobj}
        """#)
        XCTAssertTrue(doc.messages.contains("SECOND=2"))
        XCTAssertTrue(doc.messages.contains("FIRST=1"))
    }

    func testResourceAppendAndProtectedPayloadCannotBypassValidation() {
        let reserve = #"\pdfobj reserveobjnum "#
        let list = #"\pdfpageresources{/Pattern 1 0 R}"#
        let append = #"\pdfpageresources\expandafter{\the\pdfpageresources /Font 5 0 R}"#
        let define = #"\immediate\pdfobj useobjnum 1 {<<>>}"#
        for prefix in ["", list] {
            XCTAssertThrowsError(try compile(reserve + prefix + append, define))
        }
        XCTAssertThrowsError(try compile(reserve + list, #"\protected\def\blank{}\immediate\pdfobj useobjnum 1 {<<\blank>>}"#))
        XCTAssertThrowsError(try compile(reserve + list, #"\def\blank{}\toks3={\blank}\immediate\pdfobj useobjnum 1 {<<\the\toks3>>}"#))
    }

    func testExpansionBeforeNumberingAndRegisterCopy() throws {
        let result = try compile(#"""
        \def\key{reserveobjnum}\def\spaceToken{\ifnum\pdflastobj=0 \space\else\bad\fi}
        \pdfobj \key\spaceToken
        \toks3={/Pattern 1 0 R}
        \def\after{\typeout{AFTER=\the\pdfpageresources}}
        \afterassignment\after\pdfpageresources=\toks3
        \let\late\immediate\def\obj{\pdfobj}
        """#, #"X\late\obj useobjnum 1 {<<>>}"#)
        XCTAssertTrue(result.messages.contains("AFTER=/Pattern 1 0 R"))
    }

    func testPrimitiveAliasesAreConfinedToDirectProfile() throws {
        let src = #"""
        \ExplSyntaxOn
        \ifpdfprimitive\pdfobj\typeout{OBJ-YES}\fi
        \ifx\pdfpageresources\tex_pdfpageresources:D\typeout{LIST-YES}\fi
        \tex_pdfobj:D reserveobjnum~\typeout{ID=\the\tex_pdflastobj:D}
        \pdfpageresources{/Pattern~1~0~R}
        \immediate\tex_pdfobj:D useobjnum~1~{<<>>}
        \ExplSyntaxOff
        """#
        let result = try compile(src)
        for message in ["OBJ-YES", "LIST-YES", "ID=1"] { XCTAssertTrue(result.messages.contains(message), message) }
        XCTAssertThrowsError(try compile(#"\pdfobj reserveobjnum"#, profile: .dvi))
        XCTAssertThrowsError(try compile(#"\pdfpageresources{}"#, profile: .dvi))
    }

    func testRefuseUnresolvedReusedOrMismatchedReferences() throws {
        let reserve = #"\pdfobj reserveobjnum "#
        let list = #"\pdfpageresources{/Pattern 1 0 R}"#
        let define = #"\immediate\pdfobj useobjnum 1 {<<>>}"#
        for (preamble, body) in [
            (reserve, "X"), (reserve + list, "X"), (list, "X"), (reserve, define),
            (reserve + list, define + define), (reserve + list + list, define),
            (reserve + "{" + list + "}", define),
            (reserve + list, #"\immediate\pdfobj useobjnum 1 {<</Shade [/Pattern /DeviceRGB]>>}"#),
            (reserve + list, #"\pdfobj useobjnum 1 {<<>>}"#),
            (reserve + list, #"\immediate\pdfobj useobjnum 2 {<<>>}"#),
            (reserve + list, #"\immediate\pdfobj stream {1 0 0 rg}"#),
            (#"\immediate\pdfobj reserveobjnum"#, "X"), ("", reserve + list + define),
        ] {
            XCTAssertThrowsError(try compile(preamble, body), preamble + " / " + body)
        }
    }

    func testRejectUnrepresentableResourceDictionaries() {
        for key in ["/Font 1 0 R", "/Pattern 1 1 R", "/Pattern 1 0 x", "/Pattern 1 0 R /Pattern 2 0 R",
                    "/Pattern 1 0 R /ExtGState 1 0 R", "/ExtGState 2 0", "/Pattern 1 0 R %"] {
            var table = PDFPageResources(reserved: 2)
            XCTAssertFalse(table.install(key), key)
        }
        var table = PDFPageResources(reserved: 1)
        XCTAssertTrue(table.install("/ColorSpace 1 0 R"))
        for value in ["<</C[/Pattern/DeviceGray]>>", "<< /C 123 >>", "<<>> 0 g", "<< /C#61 [/Pattern /DeviceRGB] >>",
                      "<< /C [/Pattern /DeviceRGB] /S [ ] >>", "<< (x) >>", "<<>>\u{0}"] {
            XCTAssertFalse(table.resolve(1, value), value)
        }
        XCTAssertTrue(table.resolve(1, "<<\r\n/C[/Pattern/DeviceRGB]>>"))
        XCTAssertNil(PDFWords.read(String(repeating: "1", count: 129)))
        XCTAssertNil(PDFWords.read(String(repeating: " ", count: 65_537)))
    }
}
