import XCTest
@testable import BarenCore

final class AMSAlignmentTests: XCTestCase {
    private func compile(_ body: String) throws -> CompilationOutput {
        try Baren.compileProject(entry: "main.tex", files: [
            "main.tex": #"\documentclass{baren}\pagestyle{empty}\begin{document}"# + body + #"\end{document}"#
        ], fontProfile: .computerModern)
    }

    // pdfTeX 1.40.26, original article.cls and cmr10: 2412094sp row,
    // 937531sp right column, 1474563sp left column. See the paired fixture.
    func testAlignmentColumnBoxesCanBeRecoveredLikeAMSMeasure() throws {
        let result = try compile(#"""
        \setbox0=\vbox{\tabskip=0pt
          \halign{#\hfil&#\hfil\cr A&BC\cr XXX&Y\cr\omit&\omit\cr}}
        \setbox2=\vbox{\unvbox0\unpenalty\global\setbox1=\lastbox}
        \typeout{ROW=\number\wd1/\number\ht1/\number\dp1}
        \setbox1=\hbox{\unhbox1\unskip\global\setbox3=\lastbox}
        \typeout{RIGHT=\number\wd3/\number\ht3/\number\dp3}
        \setbox1=\hbox{\unhbox1\unskip\global\setbox4=\lastbox}
        \typeout{LEFT=\number\wd4/\number\ht4/\number\dp4}
        \setbox1=\hbox{\unhbox1\unskip\global\setbox5=\lastbox}
        \ifvoid5\typeout{END=void}\else\typeout{END=box}\fi
        X
        """#)
        XCTAssertEqual(result.document.messages, ["ROW=2412094/0/0", "RIGHT=937531/0/0", "LEFT=1474563/0/0", "END=void"])
    }

    func testNestedLastBoxPreservesPackedWidthAndCanBeUnpacked() throws {
        let result = try compile(#"""
        \setbox0=\hbox{\hbox to30pt{A\hfil B}\hskip2pt\hbox{g}}
        \setbox1=\hbox{\unhcopy0\global\setbox2=\lastbox\unskip\global\setbox3=\lastbox}
        \typeout{BOX=\number\wd3/\number\ht3/\number\dp3}
        \setbox4=\hbox{\unhcopy3}
        \setbox5=\hbox{AB}
        \ifdim\wd4=\wd5\typeout{RAW=natural}\fi
        \noindent\box3\box2\box0
        """#)
        XCTAssertEqual(result.document.messages, ["BOX=1966080/447828/0", "RAW=natural"])
        XCTAssertEqual(result.document.pages.flatMap(\.runs).map(\.text).joined(), "ABgABg")
    }

    func testLastBoxDoesNotSearchPastGlueKernsOrCharacters() throws {
        let result = try compile(#"""
        \setbox0=\hbox{\hbox{A}\hskip1pt\global\setbox1=\lastbox}
        \ifvoid1\typeout{GLUE=void}\fi
        \setbox0=\hbox{\hbox{A}\kern1pt\global\setbox1=\lastbox}
        \ifvoid1\typeout{KERN=void}\fi
        \setbox0=\hbox{\hbox{A}B\global\setbox1=\lastbox}
        \ifvoid1\typeout{TEXT=void}\fi
        X
        """#)
        XCTAssertEqual(result.document.messages, ["GLUE=void", "KERN=void", "TEXT=void"])
    }

    func testDetachingTallBoxRecomputesRemainingHeightAndDepth() throws {
        let result = try compile(#"""
        \setbox0=\hbox{A\hbox{\vrule width1pt height30pt depth9pt}\global\setbox1=\lastbox}
        \setbox2=\hbox{A}
        \ifdim\ht0=\ht2\typeout{HEIGHT=restored}\fi
        \ifdim\dp0=\dp2\typeout{DEPTH=restored}\fi
        \typeout{TAKEN=\number\ht1/\number\dp1}
        X
        """#)
        XCTAssertEqual(result.document.messages, ["HEIGHT=restored", "DEPTH=restored", "TAKEN=1966080/589824"])
    }

    func testEmptyAndShiftedBoxesKeepTheirTypeAndLoseTheirShift() throws {
        let result = try compile(#"""
        \setbox0=\hbox{\hbox{}\global\setbox1=\lastbox}
        \ifhbox1\typeout{EMPTY=hbox}\fi
        \setbox0=\hbox{\raise7pt\hbox{g}\global\setbox1=\lastbox}
        \typeout{RAISED=\number\wd1/\number\ht1/\number\dp1}
        \typeout{REST=\number\wd0/\number\ht0/\number\dp0}
        \noindent\copy1\quad g
        """#)
        XCTAssertEqual(result.document.messages, ["EMPTY=hbox", "RAISED=327681/282168/127431", "REST=0/0/0"])
        let runs = result.document.pages.flatMap(\.runs)
        XCTAssertEqual(runs.count, 2)
        XCTAssertEqual(runs[0].ySP, runs[1].ySP)
    }

    func testDetachedVerticalBoxesKeepOriginalListsAndTopBaseline() throws {
        let result = try compile(#"""
        \baselineskip=12pt
        \setbox0=\hbox{\lower8pt\vbox{\hbox{A}\kern2pt\hbox{g}}\global\setbox1=\lastbox}
        \ifvbox1\typeout{LOWER=vbox}\fi
        \typeout{VERTICAL=\number\wd1/\number\ht1/\number\dp1}
        \setbox2=\vbox{\unvbox1}
        \setbox0=\hbox{\vtop{\hbox{A}\kern2pt\hbox{g}}\global\setbox1=\lastbox}
        \ifvbox1\typeout{TOP=vbox}\fi
        \typeout{TOP-DIM=\number\wd1/\number\ht1/\number\dp1}
        \noindent\box1\quad\box2
        """#)
        XCTAssertEqual(result.document.messages, ["LOWER=vbox", "VERTICAL=491521/1365332/127431", "TOP=vbox", "TOP-DIM=491521/447828/1044935"])
    }

    func testNestedUncopyPreservesDeferredWriteIdentity() throws {
        let result = try compile(#"""
        \newwrite\out\immediate\openout\out=boxes.txt
        \setbox0=\hbox{\hbox{W\write\out{W=\thepage}}}
        \setbox1=\hbox{\unhcopy0\global\setbox2=\lastbox}
        \setbox3=\hbox{\unhcopy2}
        \noindent\copy3\newpage\noindent\box3
        """#)
        XCTAssertEqual(result.auxiliary.files["boxes.txt"], "W=1\nW=2\n")
    }

    func testRepeatedNestedBoxExtractionKeepsLinearMaterial() throws {
        let result = try compile(#"""
        \setbox0=\hbox{A}\count0=0
        \loop\setbox0=\hbox{\box0}\advance\count0 by1\ifnum\count0<80\repeat
        \count0=0
        \loop\setbox1=\hbox{\unhbox0\global\setbox0=\lastbox}\advance\count0 by1\ifnum\count0<80\repeat
        \noindent\box0
        """#)
        XCTAssertEqual(result.document.pages.flatMap(\.runs).map(\.text).joined(), "A")
    }

    func testRowCanCloseItsTemplateMathShiftBeforeEnding() throws {
        let result = try compile(#"""
        \def\endrowmath{$}
        $$\halign{\hbox{$#\endrowmath\hfil}\cr
          a\cr b$\let\endrowmath\relax\cr c\cr}$$
        """#)
        XCTAssertEqual(result.document.pages.flatMap(\.runs).map(\.text).joined(), "abc")
    }

    func testLastKernObservesTheActiveListAndWriteExpansionMode() throws {
        let result = try compile(#"""
        \def\Tail#1{\edef\Value{\number\lastkern}\typeout{#1=\Value}}
        $a\kern-2pt\Tail{KERN}b\Tail{CHAR}$
        $a\mkern-3mu\Tail{MU}b$
        $a\kern4pt\relax\Tail{RELAX}{b}\Tail{GROUP}$
        $a\kern5pt\setbox0=\hbox{$u\kern7pt\Tail{INNER}$}\Tail{OUTER}b$
        \setbox0=\hbox{A\kern3pt\Tail{HBOX}\hbox{B\kern4pt}\Tail{PACKED}}
        \setbox0=\vbox{\kern6pt\Tail{VBOX}\hbox{A}\Tail{VBOX-END}}
        $a\kern2pt\typeout{WRITE=\number\lastkern}b$
        """#)
        XCTAssertEqual(result.document.messages, ["KERN=-131072", "CHAR=0", "MU=-196608", "RELAX=262144", "GROUP=0",
            "INNER=458752", "OUTER=327680", "HBOX=196608", "PACKED=0", "VBOX=393216", "VBOX-END=0", "WRITE=0"])
    }

    func testSequentiallyNestedBoxWritesHaveAnExplicitDepthLimit() throws {
        XCTAssertThrowsError(try compile(#"""
        \setbox0=\hbox{W\write16{W}}\count0=0
        \loop\setbox0=\hbox{\box0}\advance\count0 by1\ifnum\count0<600\repeat
        X
        """#)) {
            XCTAssertTrue(String(describing: $0).contains("box nesting with deferred writes exceeds 64 levels"))
        }
    }

    func testModeratelyNestedBoxWritesStillShipExactlyOnce() throws {
        let result = try compile(#"""
        \setbox0=\hbox{W\write16{NESTED=once}}\count0=0
        \loop\setbox0=\hbox{\box0}\advance\count0 by1\ifnum\count0<32\repeat
        \noindent\box0
        """#)
        XCTAssertEqual(result.document.messages, ["NESTED=once"])
    }

    func testLastSkipObservesMathGlueUnitsAndNestedLists() throws {
        let result = try compile(#"""
        \def\Tail#1{\edef\Value{\the\lastskip}\typeout{#1=\Value}}
        $a\hskip-2pt plus3fil minus1pt\Tail{SKIP}b\Tail{CHAR}$
        $a\mskip-3mu plus4mu minus2mu\Tail{MU}b$
        $a\hskip4pt\relax\Tail{RELAX}{b}\Tail{GROUP}$
        $a\hskip5pt\setbox0=\hbox{$u\hskip7pt\Tail{INNER}$}\Tail{OUTER}b$
        $a\hskip2pt\begingroup\Tail{SIMPLE}\endgroup b$
        $a\hskip2pt\typeout{WRITE=\the\lastskip}b$
        """#)
        XCTAssertEqual(result.document.messages, ["SKIP=-2.0pt plus 3.0fil minus 1.0pt", "CHAR=0.0pt",
            "MU=-3.0mu plus 4.0mu minus 2.0mu", "RELAX=4.0pt", "GROUP=0.0pt", "INNER=7.0pt", "OUTER=5.0pt",
            "SIMPLE=2.0pt", "WRITE=0.0pt"])
    }

    func testParagraphLastBoxCanRequeuePendingWrites() throws {
        let result = try compile(#"""
        \newwrite\out\immediate\openout\out=boxes.txt
        \setbox0=\hbox{C\write\out{C=\thepage}}
        \noindent\box0\setbox1=\lastbox\copy1\box1 D\par
        \setbox0=\hbox{E\write\out{E=\thepage}}
        \noindent\box0\setbox1=\lastbox\unhbox1 F\par
        \setbox0=\hbox{G\write\out{G=\thepage}}
        \noindent\box0\setbox1=\lastbox\setbox2=\hbox{\box1}\copy2 H\par
        \setbox0=\hbox{I\write\out{I=\thepage}}
        \noindent\raise3pt\box0\setbox1=\lastbox\lower2pt\box1 J\par
        \setbox0=\hbox{K\write\out{DROPPED=\thepage}}
        \noindent\box0\setbox1=\lastbox L\par
        \newpage\noindent\box2 M\par
        """#)
        XCTAssertEqual(result.auxiliary.files["boxes.txt"], "C=1\nC=1\nE=1\nG=1\nI=1\nG=2\n")
    }

    func testPendingCustomOutputTailInquiryDoesNotRunThePageBuilder() throws {
        let result = try compile(#"""
        \newtoks\saveout\saveout=\output
        \output{\global\setbox7=\vbox{\unvbox255}}
        \setbox0\vbox{\hbox{A}\penalty-12000}\unvbox0
        \edef\value{\the\lastskip/\the\lastkern/\the\deadcycles}
        \typeout{PENDING=\value}\penalty0\output=\saveout
        \noindent\box7
        """#)
        XCTAssertEqual(result.document.messages, ["PENDING=0.0pt/0.0pt/0"])
        XCTAssertEqual(result.document.pages.flatMap(\.runs).map(\.text).joined(), "A")
    }
}
