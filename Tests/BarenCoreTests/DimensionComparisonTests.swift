import XCTest
@testable import BarenCore

final class DimensionComparisonTests: XCTestCase {
    func testDimensionAssignmentsAndChainedComparisonsMatchTeX() throws {
        let source = #"""
        \ExplSyntaxOn
        \dim_new:N \l_baren_probe_dim
        \dim_set:Nn \l_baren_probe_dim {2pt+3sp}
        \typeout{P=\number\l_baren_probe_dim}
        {\dim_add:Nn \l_baren_probe_dim {1sp}\dim_gsub:Nn \l_baren_probe_dim {1pt}\typeout{Q=\number\l_baren_probe_dim}}
        \typeout{R=\number\l_baren_probe_dim}
        \cs_new:Npn\test:n#1{\dim_compare:nTF{#1}{yes}{no}}
        \typeout{A=\test:n{1pt<2pt<=2pt!=4pt}}
        \typeout{B=\test:n{2pt<1pt<\MissingHere}}
        \typeout{C=\test:n{2pt==65536sp*2}}
        \typeout{D=\test:n{(10pt-5pt)/2>=2.5pt}}
        \typeout{E=\dim_compare:nNnTF{2pt+1sp}>{2pt}{yes}{no}}
        \typeout{F=\bool_if:nTF{\dim_compare_p:n{2.55pt>2pt}&&\dim_compare_p:n{1pt!=3pt}}{yes}{no}}
        \end
        """#
        let doc = try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex": source])
        XCTAssertEqual(doc.messages, ["P=131075", "Q=65540", "R=65540", "A=yes", "B=no", "C=yes", "D=yes", "E=yes", "F=yes"])
    }

    func testLegacyConditionalExpandedInsideABooleanExpression() throws {
        let source = #"""
        \newif\ifvisible \newif\ifselected \visibletrue
        \ExplSyntaxOn
        \typeout{\bool_if:nTF{\legacy_if_p:n{visible}&&!\legacy_if_p:n{selected}}{yes}{no}}
        {\selectedtrue\typeout{\legacy_if:nTF{selected}{local}{off}}}
        \typeout{\legacy_if:nTF{selected}{on}{restored}}
        \end
        """#
        let doc = try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex": source])
        XCTAssertEqual(doc.messages, ["yes", "local", "restored"])
    }

    func testDriverDimensionsAreLocalAndIndependentOfClassPaper() throws {
        let source = #"""
        \typeout{\number\pdfpagewidth/\number\pdfpageheight}
        \pdfpagewidth=23pt {\pdfpagewidth=4pt \global\pdfpageheight=5pt}
        \typeout{\number\pdfpagewidth/\number\pdfpageheight}
        \end
        """#
        let doc = try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex": source], engineProfile: .upTeX)
        XCTAssertEqual(doc.messages, ["0/0", "1507328/327680"])
    }
}
