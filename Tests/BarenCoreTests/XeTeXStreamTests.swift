import Foundation
import XCTest
@testable import BarenCore

final class XeTeXStreamTests: XCTestCase {
    private let header = #"\documentclass{baren}\endlinechar=-1\relax\newlinechar=-1\relax"#
    private let trailer = #"\begin{document}X\end{document}"#
    private let letters = #"\catcode"0301=11\relax\catcode"E9=11\relax"#

    private func source(_ lines: [String]) -> Data {
        Data((([header] + lines + [trailer]).joined(separator: "\n") + "\n").utf8)
    }

    private func compile(_ data: Data, input: XeTeXInputSession? = XeTeXInputSession(),
                         files: [String: Data] = [:]) throws -> EngineResult {
        var bytes = files
        bytes["main.tex"] = data
        let project = try ProjectInputs(files: [:], byteFiles: bytes)
        let job = EngineJob(project: project, fontProfile: .computerModern, outputProduct: .events, xeInput: input)
        return try job.run("main.tex")
    }

    private func run(_ lines: [String], _ bytes: Data,
                     session: XeTeXInputSession = XeTeXInputSession()) throws -> [String] {
        let result = try compile(source(lines), input: session, files: ["child.tex": bytes])
        XCTAssertEqual(result.inputs, ["main.tex", "child.tex"])
        return result.messages
    }

    func testEachStreamKeepsTheEncodingUsedToOpenIt() throws {
        let messages = try run([
            #"\XeTeXdefaultencoding "bytes"\relax\openin3=child.tex\relax"#,
            #"\XeTeXdefaultencoding "utf8"\relax\openin4=child.tex\relax"#,
            #"\read4 to\sample \message{utf8:\sample}"#,
            #"\read3 to\sample \message{bytes:\sample}"#,
            #"\closein3\closein4"#
        ], Data("é\n".utf8))
        XCTAssertEqual(messages, ["utf8:é", "bytes:Ã©"])
    }

    func testReadAndReadlineUseTheSameCursor() throws {
        let session = XeTeXInputSession()
        let messages = try run([
            #"\openin3=child.tex\relax"#,
            #"\read3 to\sample \message{one:\sample:\the\inputlineno}"#,
            #"\readline3 to\sample \message{two:\sample:\the\inputlineno}"#,
            #"\ifeof3\message{early}\else\message{open}\fi"#,
            #"\readline3 to\sample \message{eof:\sample}\ifeof3\message{closed}\fi"#
        ], Data([0xfe, 0xff, 0x6f, 0x22, 0, 13, 0, 10, 0xd8, 0x3d, 0xde, 0, 0, 10]), session: session)
        XCTAssertEqual(messages, ["one:漢:3", "two:😀:4", "open", "eof:", "closed"])
        XCTAssertEqual(session.lines, 9)
    }

    func testReadlineDoesNotTokenizeSuperscriptsOrComments() throws {
        let raw = #"a^^^^03b1c%#\z{}"#
        let messages = try run([
            #"\openin3=child.tex\relax"#,
            #"\read3 to\sample \message{read:\sample}"#,
            #"\readline3 to\sample \message{line:\sample}"#,
            #"\closein3"#
        ], Data((raw + "\n" + raw + "\n").utf8))
        XCTAssertEqual(messages, ["read:aαc", "line:" + raw])
    }

    func testReadJoinsBalancedGroupsAcrossPhysicalLines() throws {
        let messages = try run([
            #"\openin3=child.tex\relax"#,
            #"\read3 to\sample \message{got:\sample}"#,
            #"\read3 to\sample \message{last:\sample}"#,
            #"\closein3"#
        ], Data("{a\r\nb}\r\nc".utf8))
        XCTAssertEqual(messages, ["got:{ab}", "last:c"])
    }

    func testInputNormalizationIsConsultedWhenEachLineIsRead() throws {
        for command in ["read", "readline"] {
            let messages = try run([
                #"\openin3=child.tex\relax"#,
                #"\XeTeXinputnormalization=2\relax\"# + command + #"3 to\sample \message{\sample}"#,
                #"\XeTeXinputnormalization=1\relax\"# + command + #"3 to\sample \message{\sample}"#,
                #"\XeTeXinputnormalization=0\relax\"# + command + #"3 to\sample \message{\sample}"#,
                #"\closein3"#
            ], Data("Aé\nAe\u{301}\nAe\u{301}\n".utf8))
            XCTAssertEqual(messages.map { Array($0.utf8) },
                           ["Ae\u{301}", "Aé", "Ae\u{301}"].map { Array($0.utf8) }, command)
        }
    }

    func testReadPreservesDistinctCommandNames() throws {
        let line = "\\Qé:\\Qe\u{301}"
        let messages = try run([
            letters + "\\def\\Qé{one}\\def\\Qe\u{301}{two}",
            #"\openin3=child.tex\relax"#,
            #"\read3 to\sample \message{got:\sample}"#,
            #"\closein3"#
        ], Data((line + "\n").utf8))
        XCTAssertEqual(messages, ["got:one:two"])
    }

    func testClosingAStreamDoesNotDecodeUnusedLines() throws {
        let session = XeTeXInputSession()
        let messages = try run([
            #"\XeTeXdefaultencoding "utf8"\relax\openin3=child.tex\relax"#,
            #"\read3 to\sample \message{\sample}\closein3"#
        ], Data([65, 10, 0xff, 10]), session: session)
        XCTAssertEqual(messages, ["A"])
        XCTAssertEqual(session.lines, 5)
        XCTAssertTrue(session.warnings.isEmpty)
    }
}
