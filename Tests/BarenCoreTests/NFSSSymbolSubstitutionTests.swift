import XCTest
@testable import BarenCore

final class NFSSSymbolSubstitutionTests: XCTestCase {
    private let defaults = #"""
    \DeclareFontFamily{U}{cmr}{\hyphenchar\font45}
    \DeclareFontShape{U}{cmr}{m}{n}{<5><6><7><8><9><10><12>gen*cmr<10.95>cmr10<14.4>cmr12<17.28><20.74><24.88>cmr17}{}
    """#

    private func compile(_ source: String, profile: BarenEngineProfile = .dvi,
                         extra: [String: String] = [:]) throws -> PageDocument {
        var files = extra
        files["main.tex"] = source
        files["ucmr.fd"] = files["ucmr.fd"] ?? defaults
        return try Baren.compile(entry: "main.tex", files: files,
                                 fontProfile: .computerModern, engineProfile: profile)
    }

    func testFirstFallbackChangesTheFontKeyButNotTheFamily() throws {
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            let doc = try compile(#"""
            \documentclass{baren}\makeatletter\pagestyle{empty}
            \def\showface{\typeout{U:\fontname\font,\f@family,\expandafter\string\font@name}}
            \begin{document}
            \noindent{\usefont{U}{bbold}{m}{n}\showface 1}%
            {\usefont{U}{bbold}{m}{n}\showface 2}%
            {\usefont{U}{cmr}{m}{n}\showface 3}%
            {\usefont{U}{example}{m}{n}\showface 4}%
            \typeout{U:back=\fontname\font}
            \end{document}
            """#, profile: profile)
            // LaTeX creates one shape alias per missing family. Only its
            // second selection creates a font selector with the original name.
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("U:") }, [
                #"U:cmr10,bbold,\U/cmr/m/n/10"#, #"U:cmr10,bbold,\U/bbold/m/n/10"#,
                #"U:cmr10,cmr,\U/cmr/m/n/10"#, #"U:cmr10,example,\U/cmr/m/n/10"#, "U:back=cmr10"
            ])
            XCTAssertEqual(doc.messages.filter { $0.contains("using `U/cmr/m/n' instead") }.count, 2)
            XCTAssertEqual(doc.messages.filter { $0.contains("defaults substituted") }.count, 1)
            XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.texFont), Array(repeating: "cmr10", count: 4))
        }
    }

    func testLivePickupSeesTheFallbackAndIndependentSizes() throws {
        let doc = try compile(#"""
        \documentclass{baren}\makeatletter\pagestyle{empty}
        \begin{document}
        % The grouped definition redirects typeout to font info and sets
        % escapechar to -1. Keep a separate observer for the inner pickup.
        \let\savedpickup\pickup@font\let\say\typeout
        \def\pickup@font{\begingroup\escapechar=92\relax
          \say{U:\expandafter\string\font@name}\endgroup\savedpickup}
        \noindent{\usefont{U}{missing}{m}{n}1\fontsize{7}{9}\selectfont 2\fontsize{5}{6}\selectfont 3}
        \let\pickup@font\savedpickup\end{document}
        """#)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("U:") },
                       [#"U:\U/missing/m/n/10"#, #"U:\U/cmr/m/n/10"#, #"U:\U/missing/m/n/7"#, #"U:\U/missing/m/n/5"#])
        XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.texFont), ["cmr10", "cmr7", "cmr5"])
    }

    func testExistingFileAndAlteredShapesCannotBeSilentlyReplaced() throws {
        let source = #"""
        \documentclass{baren}\makeatletter\begin{document}
        \noindent{\usefont{U}{missing}{m}{n}1}\end{document}
        """#
        let supplied = #"""
        \DeclareFontFamily{U}{missing}{}
        \DeclareFontShape{U}{missing}{m}{n}{<->cmti10}{}
        """#
        for name in ["umissing.fd", "Umissing.fd"] {
            XCTAssertThrowsError(try compile(source, extra: [name: supplied])) {
                XCTAssertTrue(String(describing: $0).contains("unavailable font: U/missing/m/n"), "\($0)")
            }
        }
        for files in [["ucmr.fd": defaults.replacingOccurrences(of: "gen*cmr", with: "gen*cmti")], [:]] {
            XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: files.merging(["main.tex": source]) { _, b in b },
                                                   fontProfile: .computerModern, engineProfile: .dvi)) {
                XCTAssertTrue(String(describing: $0).contains("Unverified NFSS symbol font substitution"), "\($0)")
            }
        }
        for (change, reason) in [
            (#"\def\D@U{\def\default@family{cmss}}"#, "Unsupported U-encoded upright font request"),
            (#"\def\wrong@fontshape{\relax}"#, "redefined helper during NFSS body acquisition is unsupported: wrong@fontshape"),
            (#"\def\@font@warning#1{}"#, "redefined helper during NFSS body acquisition is unsupported: @font@warning"),
            (#"\expandafter\let\csname U/cmr/m/n/10\endcsname\font"#, "altered NFSS body acquisition continuation"),
            (#"\expandafter\font\csname U/missing/m/n/10\endcsname=cmti10 "#, "Changed U-encoded roman font selection"),
            (#"\expandafter\font\csname U/cmr/m/n/10\endcsname=cmr10 "#, "redefined NFSS body font cache")
        ] {
            let changed = source.replacingOccurrences(of: #"\noindent"#, with: change + #"\noindent"#)
            XCTAssertThrowsError(try compile(changed)) {
                XCTAssertTrue(String(describing: $0).contains(reason), "\($0)")
            }
        }
        for size in ["10.95", "11"] {
            let changed = source.replacingOccurrences(of: #"\usefont{U}{missing}"#,
                with: #"\fontsize{\#(size)}{12}\selectfont\usefont{U}{cmr}"#)
            XCTAssertThrowsError(try compile(changed)) {
                XCTAssertTrue(String(describing: $0).contains("Unsupported U-encoded upright font request"), "\($0)")
            }
        }
    }
}
