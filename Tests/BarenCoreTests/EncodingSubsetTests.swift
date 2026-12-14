import XCTest
@testable import BarenCore

final class EncodingSubsetTests: XCTestCase {
    private func compile(_ source: String) throws -> PageDocument {
        try Baren.compile(entry: "main.tex", files: ["main.tex":
            #"\documentclass{baren}\pagestyle{empty}"# + source +
            #"\begin{document}\noindent X\end{document}"#], fontProfile: .computerModern)
    }

    func testPinnedAndPackageSubsetsUseTheCurrentFamilyAndStrictThreshold() throws {
        // Same traces on pLaTeX and upLaTeX (2024-11-01 PL2).
        let doc = try compile(#"""
        \makeatletter
        \def\coverage#1{\typeout{S-#1=\csname TS1:#1\endcsname}}
        \def\yes#1#2{\typeout{S-hit:#1/#2}}
        \def\miss#1{\typeout{S-miss:#1}}
        \def\testlevel#1#2{\begingroup\def\f@family{#1}%
          \CheckEncodingSubset\yes{TS1}\miss{#2}{{#1}}\endgroup}
        \coverage{cmr}\coverage{lmr}\coverage{qtm}\coverage{ptmx}\coverage{?}
        \coverage{NotoSerif-TLF}\coverage{zi4}
        \begingroup\DeclareEncodingSubset{TS1}{demo-*}{3}\endgroup
        \coverage{demo-LF}\coverage{demo-TLF}\coverage{demo-OsF}\coverage{demo-TOsF}
        \testlevel{demo-TLF}{3}\testlevel{demo-TLF}{4}
        \testlevel{uninstalled}{9}\testlevel{uninstalled}{10}
        \def\level{6}
        \DeclareEncodingSubset{TS1}{demo-LF}{\level}
        \def\level{7}\coverage{demo-LF}
        \testlevel{demo-LF}{7}\testlevel{demo-LF}{8}
        \testlevel{cmr}{1}
        \DeclareEncodingSubset{T1}{demo-LF}{1}
        \typeout{S-T1=\csname T1:demo-LF\endcsname}
        \makeatother
        """#)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("S-") }, [
            "S-cmr=0", "S-lmr=1", "S-qtm=0", "S-ptmx=2", "S-?=9", "S-NotoSerif-TLF=7", "S-zi4=9",
            "S-demo-LF=3", "S-demo-TLF=3", "S-demo-OsF=3", "S-demo-TOsF=3",
            "S-miss:demo-TLF", "S-hit:TS1/demo-TLF", "S-miss:uninstalled", "S-hit:TS1/uninstalled",
            "S-demo-LF=7", "S-miss:demo-LF", "S-hit:TS1/demo-LF", "S-hit:TS1/cmr", "S-T1=1"
        ])
    }

    func testChangingSubsetUsesTheCurrentInfoHookAndDoesNotSelectAFont() throws {
        let doc = try compile(#"""
        \makeatletter
        \def\@font@info#1{\typeout{I-#1}}
        \DeclareEncodingSubset{TS1}{absent}{0}
        \DeclareEncodingSubset{TS1}{absent}{4}
        \makeatother
        """#)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("I-") }, [
            "I-Setting absent sub-encoding to TS1/0", "I-Changing absent sub-encoding to TS1/4"
        ])
        XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.texFont), ["cmr10"])
        XCTAssertThrowsError(try compile(#"\DeclareEncodingSubset{TS1}{absent}{0}\usefont{TS1}{absent}{m}{n}"#))
    }
}
