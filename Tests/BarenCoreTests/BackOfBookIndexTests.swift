import XCTest
@testable import BarenCore

final class BackOfBookIndexTests: XCTestCase {
    func testPublicGeneratorOrdersHierarchiesAndGroupsConsecutivePages() throws {
        let input = #"""
        \indexentry{Oak!leaf}{4}
        \indexentry{Oak}{3}
        \indexentry{Oak}{1}
        \indexentry{Oak}{2}
        \indexentry{Oak}{2}
        \indexentry{Ash@Ash tree|textbf}{9}
        \indexentry{Ash@Ash tree|textbf}{8}
        """#
        let expected = #"""
        \begin{theindex}

          \item Ash tree, \textbf{8, 9}

          \indexspace

          \item Oak, 1--3
            \subitem leaf, 4

        \end{theindex}
        """# + "\n"
        XCTAssertEqual(try BackOfBookIndex.generate(input), expected)
        XCTAssertEqual(try BackOfBookIndex.generate(input.replacingOccurrences(of: "\n", with: "\r\n")), expected)
        XCTAssertEqual(try BackOfBookIndex.generate(""), "")
    }

    func testUnrecognizedEntryDoesNotProduceAPartialIndex() {
        let valid = "\\indexentry{Tree}{1}\n"
        for bad in [#"\indexentry{Tree}{iV}"#, #"\indexentry{Tree|(}{2}"#,
                    #"\indexentry{Tree}{02}"#, #"\indexentry{a!b!c!d}{5}"#,
                    #"\indexentry{x@}{9}"#, #"\indexentry{x}{2}junk"#,
                    #"\indexentry{ab}{}"#, #"\indexentry{a!}{4}"#, #"\otherentry{x}{3}"#] {
            XCTAssertThrowsError(try BackOfBookIndex.generate(valid + bad)) {
                XCTAssertTrue(String(describing: $0).contains("line 2"), "\(bad): \($0)")
            }
        }
    }
}
