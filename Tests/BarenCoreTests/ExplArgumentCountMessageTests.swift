import XCTest
@testable import BarenCore

final class ExplArgumentCountMessageTests: XCTestCase {
    private func checkError(_ input: String, contains expected: String) {
        let source = "\\ExplSyntaxOn\n" + input + "\n\\ExplSyntaxOff"
        for profile in [BarenEngineProfile.standard, .dvi] {
            XCTAssertThrowsError(try Baren.compileProject(entry: "main.tex", files: ["main.tex": source],
                                                         engineProfile: profile), input) { error in
                let reason = (error as? EngineDiagnostic)?.reason ?? String(describing: error)
                XCTAssertTrue(reason.contains(expected), "\(input): \(reason)")
            }
        }
    }

    func testInvalidCountNamesTheFunctionAndEvaluatesTheExpression() {
        let cases = [
            (#"\cs_generate_from_arg_count:NNnn \probe_bad: \cs_set:Npn { -1 }"#, -1),
            (#"\cs_generate_from_arg_count:NNnn \probe_bad: \cs_set:Npn { 8+2 }"#, 10),
            (#"\cs_generate_from_arg_count:cNnn {probe_bad:} \cs_set:Npn { 2*6 }"#, 12),
            (#"\cs_generate_from_arg_count:Ncnn \probe_bad: {cs_set:Npn} { 11 }"#, 11),
        ]
        for (call, count) in cases {
            checkError(call + " { unused }",
                       contains: #"Function '\probe_bad:' cannot be defined with \#(count) arguments."#)
        }
    }

    func testKernelMessageExistsAndCanBeReplaced() {
        checkError(#"""
        \msg_if_exist:nnTF {kernel}{bad-number-of-arguments} { } { \errmessage{Missing~kernel~message} }
        \msg_set:nnn {kernel}{bad-number-of-arguments} {Custom~name=#1~count=#2}
        \cs_generate_from_arg_count:NNnn \probe_bad: \cs_set:Npn { 8+2 } { unused }
        """#, contains: #"Custom name=\probe_bad: count=10"#)
    }
}
