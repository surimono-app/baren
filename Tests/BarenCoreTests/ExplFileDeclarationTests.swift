import Foundation
import XCTest
@testable import BarenCore

final class ExplFileDeclarationTests: XCTestCase {
    func testIdInfoPreservesOrdinarySpacesAndRestoresExplSyntax() throws {
        let result = try TeXEngine.evaluate(entry: "main.tex", files: [
            "main.tex": #"""
            \documentclass{baren}
            \GetIdInfo$Id: sample.dtx 0.3b 2025-04-17 15:35:06Z Author ${A short description}
            \def\report{\typeout{ID=\ExplFileName|\ExplFileExtension|\ExplFileVersion|\ExplFileDate|\ExplFileDescription|\the\catcode32}}
            \report
            \begingroup
              \ExplSyntaxOn
              \GetIdInfo$Id: other.test.sty 31 2026-01-03 Author ${Other file}
              \report
              \ExplSyntaxOff
            \endgroup
            \report
            \GetIdInfo$Id${Archive}
            \report
            \GetIdInfo$Id: archive.dtx 23 2025 ${Year only}
            \report
            \GetIdInfo$Id: archive.dtx 23 2025-01-02-x ${Suffix}
            \report
            \GetIdInfo$Id: archive.dtx -1 not-a-date ${Local}
            \report
            \begin{document}X\end{document}
            """#
        ])
        XCTAssertEqual(result.messages.filter { $0.hasPrefix("ID=") }, [
            "ID=sample|dtx|0.3b|2025/04/17|A short description|10",
            "ID=other|test.sty|31|2026/01/03|Other file|9",
            "ID=sample|dtx|0.3b|2025/04/17|A short description|10",
            "ID=[unknown]|[unknown extension]|-1|0000/00/00|Archive|10",
            "ID=archive|dtx|23|2025/0/0|Year only|10",
            "ID=archive|dtx|23|2025/01/02|Suffix|10",
            "ID=archive|dtx|-1|0000/00/00|Local|10"
        ])
    }

    func testPackageCanUseIdMetadataForItsDeclaration() throws {
        let result = try TeXEngine.evaluate(entry: "main.tex", files: [
            "main.tex": #"""
            \documentclass{baren}
            \usepackage{card}
            \makeatletter
            \@ifpackagelater{card}{2025/02/03}{\typeout{ID=after}}{\typeout{ID=before}}
            \typeout{ID=space-\the\catcode32}
            \begin{document}X\end{document}
            """#,
            "card.sty": #"""
            \GetIdInfo$Id: card.dtx 1.2 2025-02-04 Author ${Package with metadata}
            \ProvidesExplPackage{\ExplFileName}{\ExplFileDate}{\ExplFileVersion}{\ExplFileDescription}
            """#
        ])
        XCTAssertEqual(result.messages.filter { $0.hasPrefix("ID=") }, ["ID=after", "ID=space-10"])
    }

    func testIncompleteIdDoesNotConsumeTheDocumentAsAValidDeclaration() {
        XCTAssertThrowsError(try TeXEngine.evaluate(entry: "main.tex", files: [
            "main.tex": #"\documentclass{baren}\GetIdInfo$Id: fail.dtx 12\begin{document}X\end{document}"#
        ])) { error in
            XCTAssertTrue(String(describing: error).contains("delimited macro argument"), "\(error)")
        }
    }

    func testPublicDeclarationsPreserveMetadataSyntaxAndProtection() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/expl-file-declarations")
        var files: [String: String] = [:]
        for name in ["metadata.tex", "declared.cls", "numbered.sty", "leadingv.sty", "emptyversion.sty", "declaredfile.ltx"] {
            files[name] = try String(contentsOf: root.appendingPathComponent(name), encoding: .utf8)
        }
        files["declared.cls"] = files["declared.cls"]?.replacingOccurrences(of: "{article}", with: "{baren}")
        let result = try TeXEngine.evaluate(entry: "metadata.tex", files: files)
        XCTAssertEqual(result.messages.filter { $0.hasPrefix("BAREN-") }, [
            "BAREN-CLASS-CATCODES=11,11,9", "BAREN-CLASS-RETURN=11,11",
            "BAREN-PACKAGE-CATCODES=11,11,9", "BAREN-FILE-CATCODES=11,11,9",
            "BAREN-CLASS=2025-01-02 v2.1 Metadata class",
            "BAREN-PACKAGE=2025-01-03 v1.2 Metadata package",
            "BAREN-LEADING-V=2025-01-04 v2.0 Leading v package",
            "BAREN-EMPTY=2025-01-05 Empty version package",
            "BAREN-FILE=2025-01-06 v3.0 Metadata file",
            "BAREN-CALLER-CATCODES=8,12,10", "BAREN-PROTECTED=macro:->\\ProvidesExplPackage "
        ])
    }
}
