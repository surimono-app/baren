import XCTest
@testable import BarenCore

final class PDFTeXIdentityTests: XCTestCase {
    private func messages(_ source: String, _ profile: BarenEngineProfile) throws -> [String] {
        try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex": source], engineProfile: profile).messages
    }

    func testEngineIdentityInDocumentAndDVIModes() throws {
        // pdfTeX 1.40.26, both latex and pdflatex, including local redefinitions.
        let source = #"""
        \makeatletter
        \let\ver\pdftexversion\let\rev\pdftexrevision
        \edef\full{\the\ver.\rev}
        \typeout{V=\the\pdftexversion:\number\ver:\pdftexrevision:\full}
        \ifnum\ver>139 \typeout{NEW}\else\typeout{OLD}\fi
        \typeout{P=\ifpdfprimitive\pdftexversion Y\else N\fi/\ifpdfprimitive\pdftexrevision Y\else N\fi/\ifpdfprimitive\rev Y\else N\fi}
        \typeout{M=\meaning\ver/\meaning\rev}
        \typeout{META=\IfDocumentMetadataTF{Y}{N}/\IfPDFManagementActiveTF{Y}{N}/\ifx\IfPDFManagementActiveTF\@secondoftwo Y\else N\fi}
        {\def\pdftexversion{3}\def\pdftexrevision{BAD}
         \typeout{SAVED=\the\ver:\rev/\pdftexversion:\pdftexrevision}}
        \typeout{BACK=\the\ver:\rev}
        """#
        for profile in [BarenEngineProfile.standard, .dvi, .pdfTeX] {
            XCTAssertEqual(try messages(source, profile), [
                "V=140:140:26:140.26", "NEW", "P=Y/Y/N", #"M=\pdftexversion/\pdftexrevision"#,
                "META=N/N/Y", "SAVED=140:26/3:BAD", "BACK=140:26"
            ], profile.rawValue)
        }
    }

    func testBannerExpansionAndRetokenizationMatchTheFormat() throws {
        // Captured with latex and pdflatex in the pinned TeX Live profile.
        let banner = "This is pdfTeX, Version 3.141592653-2.6-1.40.26 (TeX Live 2025/dev/Debian) kpathsea version 6.4.0/dev"
        let source = #"""
        \let\B\pdftexbanner
        \edef\versiontext{\B}
        \typeout{\versiontext}
        \typeout{\meaning\B}
        {\def\pdftexbanner{Other}\typeout{\pdftexbanner}\typeout{\B}}
        \typeout{\ifpdfprimitive\pdftexbanner Y\else N\fi/\ifpdfprimitive\B Y\else N\fi}
        \def\first#1#2\relax{\ifcat#1a\bad\else\typeout{other}\fi}
        \expandafter\first\pdftexbanner\relax
        \def\splitword#1 #2\relax{\typeout{[#1]}}
        \expandafter\splitword\pdftexbanner\relax
        \def\publisher#1{\scantokens{\makeatletter\striphead#1\relax}}
        \def\striphead This is #1\relax{\gdef\publishername{#1}}
        \expandafter\publisher\expandafter{\pdftexbanner}
        \typeout{\publishername}
        """#
        for profile in [BarenEngineProfile.standard, .dvi, .pdfTeX] {
            XCTAssertEqual(try messages(source, profile),
                           [banner, #"\pdftexbanner"#, "Other", banner, "Y/N", "other", "[This]",
                            String(banner.dropFirst("This is ".count))])
        }
    }

    func testNumericOperandAndExpandableRevisionAreDistinct() throws {
        let source = #"""
        \ifdefined\pdftexversion\else\bad\fi
        \ifdefined\pdftexrevision\else\bad\fi
        \ifx\noexpand\pdftexversion\bad\fi
        \ifnum\pdftexrevision=26 \typeout{number}\fi
        \edef\keep{\noexpand\pdftexrevision}
        {\def\pdftexrevision{X}\typeout{saved=\keep}}
        \count243=\pdftexversion\relax\typeout{count=\the\count243}
        """#
        XCTAssertEqual(try messages(source, .pdfTeX), ["number", "saved=X", "count=140"])
        XCTAssertThrowsError(try messages(#"\pdftexversion=139"#, .pdfTeX))
    }

    func testJapaneseEnginesDoNotAdvertisePDFTeXIdentity() throws {
        for profile in [BarenEngineProfile.pTeX, .upTeX] {
            XCTAssertEqual(try messages(#"""
            \ifdefined\pdftexversion\bad\fi
            \ifdefined\pdftexbanner\bad\fi
            \ifcsname pdftexrevision\endcsname\bad\fi
            \typeout{OTHER}
            """#, profile), ["OTHER"])
        }
    }

    func testInactivePDFManagementDoesNotActivateOrSkipMetadataRequests() throws {
        let source = #"""
        \makeatletter
        \let\saved\IfPDFManagementActiveTF
        {\let\IfPDFManagementActiveTF\@firstoftwo
         \typeout{local=\IfPDFManagementActiveTF{yes}{\bad}/\saved{\bad}{no}}}
        \typeout{restored=\IfPDFManagementActiveTF{\bad}{no}}
        """#
        XCTAssertEqual(try messages(source, .dvi), ["local=yes/no", "restored=no"])
        XCTAssertThrowsError(try messages(#"\DocumentMetadata{}"#, .pdfTeX))
    }
}
