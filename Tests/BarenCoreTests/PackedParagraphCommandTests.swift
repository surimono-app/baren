import XCTest
import BarenCore

final class PackedParagraphCommandTests: XCTestCase {
    func testVerticalCommandsInsertTheCurrentPar() throws {
        for command in [#"\vskip2pt"#, #"\vfil"#, #"\vss"#, #"\hrule height1pt"#,
                        #"\unvbox4"#, #"\unvcopy4"#, #"\step 3pt"#] {
            try check(#"\def\par{\message{END}\saved}\noindent B"# + command, ["END"])
        }
    }

    func testAlignmentAfterTextEndsTheParagraphBeforeReadingItsPreamble() throws {
        let table = #"\halign{#\cr A\cr}"#
        try check(#"\def\par{\message{END}\saved}{\noindent B"# + table + "}", ["END"])
        try check(#"\def\par{\message{END}\saved}\hbox{\vbox{\noindent B"# + table + "}}", ["END"])
        try check(#"\def\par{\message{END}\saved}\noindent B"# + table, ["END"])
        try check(#"\def\par{\message{END}\saved}\noindent B\par"# + table, ["END"])
        try check(#"\let\grid\halign\def\par#1{\ifx#1\halign\message{READ}\fi\saved#1}\noindent B\grid{#\cr C\cr}"#, ["READ"])
    }

    func testAnInsertedParCanReplaceAnAlignmentBeforeItStarts() throws {
        let setup = #"\let\grid\halign\def\par{\let\grid\kern\message{NEW}\saved}"#
        try check(setup + #"\noindent B\grid2pt"#, ["NEW"])
    }

    func testEmptyParMayConsumeTheCommandButCannotRepeatItWithoutProgress() throws {
        try check(#"\def\par#1{}\noindent B\halign\saved"#, [])
        checkRejected(#"\def\par{}\noindent B\halign{#\cr A\cr}"#, column: 38,
                      reason: #"Unsupported control sequence \halign"#)
        checkRejected(#"\noindent B\setbox2=\hbox{A\halign{#\cr B\cr}}"#, column: 44,
                      reason: #"Unsupported control sequence \halign"#)
        checkRejected(#"\noindent B\discretionary{A\halign{#\cr B\cr}}{}{}"#, column: 44,
                      reason: #"Unsupported control sequence \halign"#)
        try check(#"\noindent\begin{tabular}{l}\vbox{\let\par\saved\noindent C\halign{#\cr B\cr}}\end{tabular}"#, [])
    }

    func testTheInsertedParChangesTabskipBeforeScanningTheAlignment() throws {
        let start = #"\setbox2=\vbox{\def\par{\tabskip=100pt\saved}\noindent B"#
        let end = #"\halign{#\cr A\cr}}\message{W=\number\wd2}"#
        // Two 100pt skips and the natural width of A in cmr10.
        try check(start + end, ["W=13598721"])
        try check(start + #"\par"# + end, ["W=13598721"])
    }

    func testAnAlignmentCannotConsumeAnAssignmentPrefixFromAParagraph() {
        let entry = #"{#\cr \def\leaked{1}A\cr}"#
        checkRejected(#"\noindent B\global\halign"# + entry, column: 35,
                      reason: "Invalid assignment after global prefix")
        checkRejected(#"\let\grid\halign\noindent B\global\grid"# + entry, column: 51,
                      reason: "Invalid assignment after global prefix")
        checkRejected(#"\noindent B\long\halign"# + entry, column: 33,
                      reason: "Expected a macro definition after long prefix")
    }

    func testAnAlignmentCannotEndTheSurroundingParagraphInsideAHorizontalBox() {
        let unsupported = #"Unsupported control sequence \halign"#
        checkRejected(#"\noindent B\hbox{A\halign{#\cr B\cr}}"#, column: 35, reason: unsupported)
        checkRejected(#"\noindent B\settowidth{\dimen0}{A\halign{#\cr B\cr}}"#, column: 50, reason: unsupported)
        checkRejected(#"\noindent\begin{tabular}{l}A\halign{#\cr B\cr}\end{tabular}"#,
                      column: 45, reason: unsupported)
        checkRejected(#"\noindent\begin{tabular}{l}\vbox{\noindent C\halign{#\cr B\cr}}\end{tabular}"#,
                      column: 61, reason: unsupported)
    }

    private func checkRejected(_ material: String, column: Int, reason: String,
                               file: StaticString = #filePath, line: UInt = #line) {
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            XCTAssertThrowsError(try emittedMessages(material, profile: profile), file: file, line: line) { error in
                let diagnostic = error as? EngineDiagnostic
                XCTAssertEqual(diagnostic?.reason, reason, file: file, line: line)
                XCTAssertEqual(diagnostic?.point, SourcePoint(file: "main.tex", line: 6, column: column),
                               file: file, line: line)
            }
        }
    }

    func testProtectedAndLocallyAliasedCommandsAreExecuted() throws {
        try check(#"\protected\def\par{\message{END}\saved}\noindent\hskip2pt\vskip0pt"#, ["END"])
        try check(#"\def\finish{\message{END}\saved}\let\par\finish\noindent B\vfil"#, ["END"])
    }

    func testAnImplicitCharacterAtTheTopOfAListStartsAParagraph() throws {
        for start in [#"\let\lead=A"#, #"\let\lead=!"#, #"\chardef\lead=65\relax"#,
                      #"\chardef\orig=65\relax\let\lead\orig"#] {
            try check(start + #"\everypar{\message{START}}\lead V\par"#, ["START"])
        }
        try check(#"\let\shift=$\everypar{\message{MATH}}\shift x$"#, ["MATH"])
    }

    func testTheEntryHookCanChangeTheMeaningOfTheStartingCharacter() throws {
        let change = #"\everypar{\def\lead{\message{CHANGED}B}}\lead V\par"#
        try check(#"\let\lead=A"# + change, ["CHANGED"])
        try check(#"\chardef\lead=65\relax"# + change, ["CHANGED"])
    }

    func testTheInsertedMacroCanReadTheBackedUpTokenAsAnArgument() throws {
        try check(#"\def\par#1{\ifx#1\vskip\message{READ}\fi\saved\kern}\noindent B\step 2pt"#, ["READ"])
    }

    func testTheVerticalTokenIsReadAgainWithItsNewMeaning() throws {
        let setup = #"\def\par{\let\step\finish\saved}\def\finish{\message{NEW}\kern}"#
        try check(setup + #"\noindent B\step 2pt"#, ["NEW"])
    }

    func testACommandCanRestoreParAndLeaveTheParagraphOpen() throws {
        try check(#"\def\par{\message{ONCE}\let\par\saved}\noindent B\vskip1pt"#, ["ONCE"])
    }

    func testConsecutiveParagraphsAndTheDelimiterDoNotDoubleInvokePar() throws {
        let setup = #"\def\par{\message{END}\saved}"#
        try check(setup + #"\noindent B\vskip1pt\noindent C\hrule height1pt"#, ["END", "END"])
        try check(setup + #"\noindent B\par"#, ["END"])
        try check(setup + #"\noindent B"#, [])
    }

    private func check(_ material: String, _ messages: [String],
                       file: StaticString = #filePath, line: UInt = #line) throws {
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            XCTAssertEqual(try emittedMessages(material, profile: profile), messages, material, file: file, line: line)
        }
    }

    func testTheInsertedCommandUsesTheNormalExpansionBudgetAndDiagnostics() {
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            XCTAssertThrowsError(try emittedMessages(#"\let\par\vskip\noindent B\vskip0pt"#, profile: profile)) {
                XCTAssertTrue(String(describing: $0).contains("TeX expansion limit exceeded"))
            }
            XCTAssertThrowsError(try emittedMessages(#"\def\par{\badEnd}\noindent B\vskip0pt"#, profile: profile)) {
                XCTAssertTrue(String(describing: $0).contains(#"Unsupported control sequence \badEnd"#))
            }
        }
    }

    private func emittedMessages(_ material: String, profile: BarenEngineProfile) throws -> [String] {
        let source = #"""
        \documentclass{probe}\pagestyle{empty}
        \begin{document}
        \font\F=cmr10\F
        \setbox0=\vbox{\hsize=100pt \parindent=0pt \parskip=0pt
        \let\saved\par\let\step\vskip\setbox4=\vbox{\kern1pt}
        \noindent A\par \#(material)}
        \box0
        \end{document}
        """#
        let settings = #"\def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize"#
        return try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": settings],
                                 fontProfile: .computerModern, engineProfile: profile).messages
    }
}
