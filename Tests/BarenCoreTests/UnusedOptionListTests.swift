import XCTest
@testable import BarenCore

final class UnusedOptionListTests: XCTestCase {
    func testPackageCanConsumeClassOptionsAndScopeListEdits() throws {
        let files = [
            "x.tex": #"\documentclass[keep,used=abc,last=]{test}\usepackage{consumer}\begin{document}X\end{document}"#,
            "test.cls": #"\DeclareOption*{\OptionNotUsed}\ProcessOptions"#,
            "consumer.sty": #"\typeout{before=\@unusedoptionlist}\@expandtwoargs\@removeelement{\@remove@eq@value used=a=b\@nil}{\@unusedoptionlist}\@unusedoptionlist{\def\@unusedoptionlist{local}\typeout{inner=\@unusedoptionlist}}\typeout{after=\@unusedoptionlist}"#
        ]
        let result = try TeXEngine.evaluate(entry: "x.tex", files: files)
        XCTAssertEqual(result.messages, [
            "before=keep,used,last", "inner=local", "after=keep,last", "Unused global option(s): [keep,last]"
        ])
    }
}
