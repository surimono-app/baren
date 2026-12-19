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
}
