import XCTest
@testable import BarenCore

final class PackedTokenTests: XCTestCase {
    private func compile(_ body: String, files: [String: String] = [:]) throws -> PageDocument {
        var project = files
        project["main.tex"] = body + #"\bye"#
        return try Baren.compile(entry: "main.tex", files: project, fontProfile: .computerModern, engineProfile: .dvi)
    }

    func testCaseShiftsPreserveMacrosAndReachTheInternalVerticalList() throws {
        let doc = try compile(#"""
        \def\word{Mix}\def\value{outside}\let\cap\uppercase
        \setbox0=\vbox{
          \cap{\edef\value{\number"ab}}\typeout{local-\value}
          \uppercase{\hbox{\word Fg}}\lowercase{\vtop{\hbox{ABC}}}}
        \typeout{restored-\value}\box0
        """#)
        XCTAssertEqual(doc.messages, ["local-171", "restored-outside"])
        let text = doc.pages.flatMap(\.runs).map(\.text).joined().filter { !$0.isWhitespace }
        XCTAssertEqual(text, "MixFGabc")
        XCTAssertThrowsError(try compile(#"\setbox0=\vbox{\uppercase{\bad}}\box0"#)) { error in
            XCTAssertTrue(String(describing: error).contains(#"\bad"#), "\(error)")
        }
    }

    func testConvertedCharactersStartAPackedParagraph() throws {
        let doc = try compile(#"\setbox0=\vbox{\uppercase{ab}\par\hbox{c}}\box0"#)
        let runs = doc.pages.flatMap(\.runs).filter { !$0.text.isEmpty }
        XCTAssertEqual(runs.map(\.text).joined(), "ABc")
        XCTAssertEqual(Set(runs.map(\.ySP)).count, 2)
    }

    func testAtLetterIsScopedAndAffectsOnlySubsequentInput() throws {
        let doc = try compile(#"""
        \makeatother
        \setbox0=\vbox{
          \begingroup\makeatletter\endgroup\typeout{inner-\the\catcode64}
          \makeatletter\def\with@at{yes}\typeout{in-\with@at/\the\catcode64}
          \makeatother\typeout{again-\the\catcode64}
          \makeatletter\hbox{\with@at}}
        \typeout{out-\the\catcode64}\box0
        """#)
        XCTAssertEqual(doc.messages, ["inner-12", "in-yes/11", "again-12", "out-12"])
    }

    func testConditionalInputRunsHooksAndRestoresNestedFileContexts() throws {
        let files = [
            "comb.cfg": #"""
                \typeout{comb-\CurrentFile}
                \InputIfFileExists{part.cfg}{}{\bad}
                \typeout{resume-\CurrentFile}
                """#,
            "part.cfg": #"\typeout{part-\CurrentFile-\value}\def\value{included}\hbox{Z}"#
        ]
        let doc = try compile(#"""
        \baselineskip=12pt
        \def\value{outside}
        \AddToHook{file/part.cfg/before}{\typeout{before-\CurrentFile}}
        \AddToHook{file/part.cfg/after}{\typeout{after-\CurrentFile}}
        \let\readif\InputIfFileExists
        \setbox8=\vbox{
          \readif{comb.cfg}{\typeout{yes-\CurrentFile}}{\bad}
          \hbox{\value}}
        \typeout{restored-\value}
        \typeout{D\number\wd8/\number\ht8/\number\dp8}
        \noindent\box8\par
        """#, files: files)
        XCTAssertEqual(doc.messages, [
            "yes-comb.cfg", "comb-comb.cfg", "before-part.cfg", "part-part.cfg-outside",
            "after-part.cfg", "resume-comb.cfg", "restored-outside", "D2402992/1234260/0"
        ])
        XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.text).joined(), "Zincluded")
    }

    func testEndInputFinishesTheCurrentLineBeforeTheFileHook() throws {
        let doc = try compile(#"""
        \AddToHook{file/part.cfg/after}{\typeout{done-\CurrentFile}}
        \setbox0=\vbox{\InputIfFileExists{part.cfg}{}{\bad}\hbox{R}}
        \box0
        """#, files: ["part.cfg": #"""
        \hbox{Z}\endinput\hbox{Q}
        \bad
        """#])
        XCTAssertEqual(doc.messages, ["done-part.cfg"])
        XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.text).joined(), "ZQR")
    }

    func testPackedFileProbesKeepTheirBranchesInsideTheBox() throws {
        let doc = try compile(#"""
        \setbox8=\vtop{
          \IfFileExists{part.cfg}{\hbox{Y}}{\bad}
          \InputIfFileExists{missing.cfg}{\bad}{\hbox{N}}
          \IfFileExists{missing.cfg}{\bad}{\hbox{M}}}
        \noindent\copy8\box8\par
        """#, files: ["part.cfg": #"\bad"#])
        XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.text).joined(), "YNMYNM")
        XCTAssertThrowsError(try compile(#"\setbox0=\vbox{\InputIfFileExists{part.cfg}{}{}}\box0"#,
                                         files: ["part.cfg": #"\bad"#])) { error in
            XCTAssertTrue(String(describing: error).contains(#"\bad"#), "\(error)")
        }
    }
}
