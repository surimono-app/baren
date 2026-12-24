import Foundation
import XCTest
@testable import BarenCore

final class LayoutIntegrationTests: XCTestCase {
    private func project<T>(_ files: [String:String], _ action: (URL) throws -> T) throws -> T {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        for (name, content) in files {
            try Data(content.utf8).write(to: root.appendingPathComponent(name))
        }
        return try action(root)
    }

    func testSameProjectClassAndPackageEditsReflowSameWords() throws {
        let text = Array(repeating: "WWWW", count: 10).joined(separator:" ")
        let input = #"\documentclass{field}\begin{document}"# + text + #"\end{document}"#
        let files = [
            "main.tex":input,
            "field.cls":#"\LoadClass{baren}\RequirePackage{heads}"#,
            "heads.sty":#"\barenheader{Wide}"#
        ]
        try project(files) { root in
            let wide = try Baren.compile(entry:"main.tex",root:root)
            // No explicit textwidth in the initial class: use the built-in
            // 300 pt measure. Replacing the same class changes only its width.
            try Data((files["field.cls"]! + #"\setlength{\textwidth}{60pt}"#).utf8)
                .write(to:root.appendingPathComponent("field.cls"))
            try Data(#"\barenheader{Narrow}"#.utf8).write(to:root.appendingPathComponent("heads.sty"))
            let narrow = try Baren.compile(entry:"main.tex",root:root)
            let a = try XCTUnwrap(wide.pages.first)
            let b = try XCTUnwrap(narrow.pages.first)
            XCTAssertEqual(wide.pages.count,1)
            XCTAssertEqual(narrow.pages.count,1)
            XCTAssertEqual(wide.inputs,["main.tex","field.cls","heads.sty"])
            XCTAssertEqual(a.runs.first { $0.role == "header" }?.text,"Wide")
            XCTAssertEqual(b.runs.first { $0.role == "header" }?.text,"Narrow")
            let before = a.runs.filter { $0.role == "body" }
            let after = b.runs.filter { $0.role == "body" }
            XCTAssertEqual(before.map(\.text), Array(repeating:"WWWW",count:10))
            XCTAssertEqual(after.map(\.text),before.map(\.text))
            XCTAssertLessThan(Set(before.map(\.ySP)).count,Set(after.map(\.ySP)).count)
        }
    }

    func testParagraphBreakThenExplicitNewPageAndLocalDestination() throws {
        let input = #"\documentclass{baren}\begin{document}First\par Second\par\href{#dest}{Jump}\newpage\label{dest}Last\end{document}"#
        try project(["main.tex":input]) { root in
            let doc = try Baren.compile(entry:"main.tex",root:root)
            XCTAssertEqual(doc.pages.count,2)
            let first = try XCTUnwrap(doc.pages.first)
            let second = try XCTUnwrap(doc.pages.last)
            let x = try XCTUnwrap(first.runs.first { $0.text == "First" })
            let y = try XCTUnwrap(first.runs.first { $0.text == "Second" })
            let jump = try XCTUnwrap(first.runs.first { $0.text == "Jump" })
            XCTAssertLessThan(x.ySP,y.ySP)
            XCTAssertLessThan(y.ySP,jump.ySP)
            XCTAssertEqual(jump.link,"#dest")
            XCTAssertEqual(second.anchors.map(\.id),["dest"])
            XCTAssertEqual(second.runs.filter { $0.role == "body" }.map(\.text),["Last"])
        }
    }

    func testDisplayFormulaReachesDocumentRulesAndHTML() throws {
        let src = #"\documentclass{baren}\begin{document}Before\[\frac{n}{d}\]After\end{document}"#
        try project(["main.tex":src]) { root in
            let doc = try Baren.compile(entry:"main.tex",root:root)
            let page = try XCTUnwrap(doc.pages.first)
            let top = try XCTUnwrap(page.runs.first { $0.role == "math" && $0.text == "n" })
            let bottom = try XCTUnwrap(page.runs.first { $0.role == "math" && $0.text == "d" })
            let bar = try XCTUnwrap(page.rules.first)
            let before = try XCTUnwrap(page.runs.first { $0.text == "Before" })
            let after = try XCTUnwrap(page.runs.first { $0.text == "After" })
            XCTAssertLessThan(before.ySP,top.ySP)
            XCTAssertLessThan(top.ySP,bar.ySP)
            XCTAssertLessThan(bar.ySP + bar.heightSP,bottom.ySP)
            XCTAssertLessThan(bottom.ySP,after.ySP)
            XCTAssertEqual(top.source?.file,"main.tex")
            XCTAssertEqual(bar.widthSP, max(top.advanceSP, bottom.advanceSP))
            XCTAssertEqual(bar.heightSP, 26213) // cmex10 default_rule_thickness at 10pt
            let html = try Baren.html(doc)
            let start = try XCTUnwrap(html.range(of:#"<script type="application/json" id="baren-document">"#))
            let end = try XCTUnwrap(html.range(of:"</script>",range:start.upperBound..<html.endIndex))
            let payload = Data(html[start.upperBound..<end.lowerBound].utf8)
            let restored = try JSONDecoder().decode(PageDocument.self,from:payload)
            XCTAssertEqual(try Baren.json(restored),try Baren.json(doc))
            XCTAssertTrue(html.contains("data:font/otf;base64,"))
        }
    }

    func testUnsupportedGlyphIdentifiesInputLocation() throws {
        try project(["main.tex":#"\input{bad}"#, "bad.tex":"First line.\n雪"]) { root in
            XCTAssertThrowsError(try Baren.compile(entry:"main.tex",root:root)) { e in
                let message = String(describing:e)
                XCTAssertTrue(message.contains("bad.tex:2"),message)
                XCTAssertTrue(message.contains("U+96EA"),message)
            }
        }
    }

    func testMissingOrDuplicateInternalDestinationIsReported() throws {
        try project(["main.tex":#"\href{#missing}{Jump}"#]) { root in
            let doc = try Baren.compile(entry:"main.tex",root:root)
            XCTAssertEqual(doc.pages.flatMap(\.runs).filter { $0.unresolvedLink == true }.map(\.text).joined(), "Jump")
            XCTAssertEqual(doc.messages.filter { $0.contains("missing destination") },
                           ["Link warning: text link(s) reference 1 missing destination(s). First target: missing"])
        }
        try project(["main.tex":#"\label{x}One\par\label{x}Two"#]) { root in
            XCTAssertThrowsError(try Baren.compile(entry:"main.tex",root:root))
        }
    }

    func testPageJSONStaysInertWhenTextContainsMarkup() throws {
        let text = #"\documentclass{baren}\begin{document}</script><script>broken()</script>\end{document}"#
        try project(["main.tex":text]) { root in
            let doc = try Baren.compile(entry:"main.tex",root:root)
            let html = try Baren.html(doc)
            XCTAssertFalse(html.contains("</script><script>broken()"))
            XCTAssertTrue(html.contains(#"\u003c"#))
        }
    }
}
