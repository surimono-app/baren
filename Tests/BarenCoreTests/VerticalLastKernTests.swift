import XCTest
@testable import BarenCore

final class VerticalLastKernTests: XCTestCase {
    private func snapshots(_ body: String) throws -> [String] {
        let source = #"""
        \documentclass{probe}\pagestyle{empty}
        \def\observe{\edef\result{\number\lastnodetype/\number\lastkern}\typeout{TAIL:\result}}
        \begin{document}
        \parskip0pt\relax \#(body)\relax\observe
        \noindent Q\par\observe\end{document}
        """#
        let files = ["main.tex": source, "probe.cls": #"\def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize\MakeRobust\normalsize\onecolumn"#]
        let doc = try Baren.compile(entry: "main.tex", files: files, fontProfile: .computerModern)
        return doc.messages.filter { $0.hasPrefix("TAIL:") }
    }

    func testNestedListsDoNotReadOrClearTheOuterKern() throws {
        let body = #"""
        \noindent g\par\kern3pt
        \setbox0=\hbox{\xdef\inside{\number\lastkern}\kern-1pt\xdef\inner{\number\lastkern}}
        \setbox1=\vbox{\xdef\above{\number\lastkern}\kern2pt\xdef\below{\number\lastkern}}
        \typeout{TAIL:\inside/\inner/\above/\below}
        """#
        XCTAssertEqual(try snapshots(body), ["TAIL:0/-65536/0/131072", "TAIL:12/196608", "TAIL:1/0"])
    }

    func testRemovingAnObservedOuterKernIsStillAnExplicitBoundary() throws {
        XCTAssertThrowsError(try snapshots(#"\noindent g\par\kern3pt\unkern"#)) { error in
            XCTAssertTrue(String(describing: error).contains("Removing a kern from the outer vertical page builder"),
                          String(describing: error))
        }
    }

    func testTopDiscardAndHeldKernKeepTheirOriginalValues() throws {
        for prefix in ["", #"\noindent g\par"#, #"\hbox{X}"#, #"\noindent X\par\penalty-10000 "#] {
            for (body, expected) in [
                (#"\kern3pt"#, "12/196608"), (#"\kern-2pt"#, "12/-131072"),
                (#"\kern0pt"#, "12/0"), (#"\kern-2pt\kern4pt"#, "12/262144"),
                (#"\penalty10\kern1sp"#, "12/1"), (#"\begingroup\kern-1pt\endgroup"#, "12/-65536")
            ] {
                XCTAssertEqual(try snapshots(prefix + body), ["TAIL:" + expected, "TAIL:1/0"], prefix + body)
            }
        }
    }

    func testOtherContributionsMaskTheKernAndUnskipCanRevealItAgain() throws {
        for (body, expected) in [
            (#"\vskip4pt"#, "11/0"), (#"\vskip4pt\unskip"#, "12/196608"),
            (#"\penalty10000"#, "13/0"), (#"\mark{M}"#, "5/0"), (#"\hbox{C}"#, "1/0"),
            (#"\hrule height1pt"#, "3/0")
        ] {
            XCTAssertEqual(try snapshots(#"\noindent g\par\kern3pt"# + body),
                           ["TAIL:" + expected, "TAIL:1/0"], body)
        }
    }
}
