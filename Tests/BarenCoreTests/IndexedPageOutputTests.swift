import Foundation
import XCTest
@testable import BarenCore

final class IndexedPageOutputTests: XCTestCase {
    private let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("Fixtures/indexed-page-output")

    private func compile(append: String = "", normal: String = "10") throws -> PageDocument {
        var cls = try String(contentsOf: fixtures.appendingPathComponent("indexed.cls"), encoding: .utf8)
        cls = cls.replacingOccurrences(of: #"\or{10}{12}"#, with: #"\or{"# + normal + "}{12}")
        let source = try String(contentsOf: fixtures.appendingPathComponent("main.tex"), encoding: .utf8)
        let setup = "\\makeatletter\n" + append + "\n\\makeatother\n"
        return try Baren.compile(entry: "main.tex", files: [
            "indexed.cls": cls,
            "main.tex": append.isEmpty ? source :
                #"\documentclass{indexed}\begin{document}"# + setup + #"\noindent X\end{document}"#
        ], fontProfile: .computerModern)
    }

    func testIndexedSelectionUsesTheNormalSlotForTheFolio() throws {
        for (normal, size) in [("10", Int64(655360)), (#"\@xiipt"#, 786432)] {
            let doc = try compile(normal: normal)
            let runs = doc.pages.flatMap(\.runs)
            let body = runs.filter { $0.role == "body" }
            let folios = runs.filter { $0.role == "footer" }
            XCTAssertEqual(body.map(\.text), ["A", "B", "C"])
            XCTAssertEqual(body.map(\.sizeSP), [size, 786432, size])
            XCTAssertEqual(folios.map(\.text), ["1", "2", "3"])
            XCTAssertEqual(folios.map(\.sizeSP), [size, size, size])
        }
    }

    func testChangedSizeSelectorsAndSpacingCallbacksAreRejected() throws {
        for changed in [
            #"\def\@xsetfontsize#1#2{\typeout{UNEXPECTED}}"#,
            #"\let\baseadjust\@adjustvertspacing\def\@adjustvertspacing{\baseadjust\typeout{CHANGED}}"#,
            #"\let\@xp\relax"#,
            #"\let\@nx\relax"#,
            #"\let\bigskipamount\smallskipamount"#,
            #"\let\jot\headheight"#,
            #"\chardef\tw@=3"#,
            #"\let\@xipt\relax"#,
            #"\def\@typesizes{\or{1}{2}}"#,
            #"\def\@typesizes{\or{5}{6}\or{6}{7}\or{7}{8}\or{8}{10}\or{9}{11}\or{10}{12}\or{\typeout{NO}}{14}\or{15}{16}\or{17}{18}\or{19}{20}\or{21}{22}}"#
        ] {
            XCTAssertThrowsError(try compile(append: changed), changed) { error in
                XCTAssertTrue(String(describing: error).contains("redefined normalsize"), "\(changed): \(error)")
            }
        }
    }
}
