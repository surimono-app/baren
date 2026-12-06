import Foundation
import XCTest
@testable import BarenCore

final class RegisterTests: XCTestCase {
    private let program = #"""
    \count0=3 \count1=5 \countdef\first=0 \countdef\second=1
    \let\alias\first \def\operand{\second}
    \advance\first by \operand \multiply\first by -3 \divide\first by 5
    \immediate\write16{BAREN:A=\the\count0,\number\alias}
    {\countdef\alias=1 \global\advance\alias 2 \first=9
     \immediate\write16{BAREN:B=\number\first,\the\alias}}
    \immediate\write16{BAREN:C=\the\alias,\the\second}
    \edef\frozen{\the\first}\second=\first \advance\first by 1
    \immediate\write16{BAREN:D=\frozen,\number\first,\the\second}
    \count32767="7F \advance\count32767 by '17
    \immediate\write16{BAREN:E=\the\count32767,\number`A}
    \countdef\other=0 \ifx\other\first\immediate\write16{BAREN:F=same}\fi
    \ifnum\count32767>\other \immediate\write16{BAREN:G=greater}\fi
    \ifnum1=\number1\else\immediate\write16{BAREN:wrong branch H}\fi
    \immediate\write16{BAREN:H=done}
    \count2=1 \ifnum1=\the\count2\else\immediate\write16{BAREN:wrong branch I}\fi
    \immediate\write16{BAREN:I=done}
    \let\otherwise\else \ifnum1=\number\number2\otherwise\immediate\write16{BAREN:J=false}\fi
    \iftrue\ifnum0=\number0\fi\immediate\write16{BAREN:K=outer}\fi
    \measure=2pt\relax\let\aliaslength\measure\advance\measure by\aliaslength
    \immediate\write16{BAREN:L=\the\measure}
    \advance\measure by -\aliaslength\immediate\write16{BAREN:M=\the\measure}
    \end
    """#

    private let expected = ["BAREN:A=-4,-4", "BAREN:B=9,7", "BAREN:C=-4,7",
                            "BAREN:D=-4,-3,-4", "BAREN:E=142,65", "BAREN:F=same", "BAREN:G=greater",
                            "BAREN:H=done","BAREN:I=done","BAREN:J=false","BAREN:K=outer",
                            "BAREN:L=4.0pt","BAREN:M=0.0pt"]

    private func evaluate(_ tex: String) throws -> [String] {
        try TeXEngine.evaluate(entry:"main.tex", files:["main.tex":tex]).messages
    }

    func testIntegerArithmeticAliasesScopeAndLiteralBases() throws {
        XCTAssertEqual(try evaluate(#"\newdimen\measure"# + "\n" + program), expected)
        let aliases = #"\let\rc\count \rc3=42 \let\set\countdef \set\r=3 \typeout{\number\rc3/\the\r}\bye"#
        XCTAssertEqual(try evaluate(aliases), ["42/42"])
    }

    func testOverflowZeroDivisionAndIndicesHaveSourceDiagnostics() throws {
        let inputs = [#"\count-1=2"#, #"\count32768=2"#, #"\countdef\r=32768"#,
                      #"\count0=2147483647 \advance\count0 1"#, #"\count0=-2147483647 \multiply\count0 2"#,
                      #"\count4=0 \divide\count4 by 0"#, #"\count5=9999999999999999"#]
        for tex in inputs {
            XCTAssertThrowsError(try evaluate(tex)) { error in
                let diagnostic = error as? EngineDiagnostic
                XCTAssertEqual(diagnostic?.point.file,"main.tex",tex)
            }
        }
        let recursive = #"\the"# + String(repeating:#"\count"#, count:1000) + "0"
        XCTAssertThrowsError(try evaluate(recursive))
    }

    func testConditionalLookaheadKeepsOuterDelimitersAndResolvesDimensionAliases() throws {
        let conditional = #"\ifnum1=\number1\else\typeout{wrong}\fi \typeout{OK}"#
        XCTAssertEqual(try evaluate(conditional), ["OK"])
        let length = #"\newdimen\len\len=2pt\let\alias\len\advance\len by\alias\typeout{\the\len}\setlength{\alias}{-\len}\typeout{\the\len}"#
        XCTAssertEqual(try evaluate(length), ["4.0pt","-4.0pt"])
    }

    func testPhysicalDimensionRegisterArithmetic() throws {
        let tex = #"\newdimen\length \length=1.5pt \advance\length by .5pt \multiply\length -3 \divide\length 4 \typeout{\the\length/\number\length}\bye"#
        XCTAssertEqual(try evaluate(tex), ["-1.5pt/-98304"])
    }

    func testRegisterProgramAgainstPdfTeX() throws {
        let executable = URL(fileURLWithPath:"/usr/bin/pdftex")
        guard FileManager.default.isExecutableFile(atPath:executable.path) else { throw XCTSkip("pdfTeX unavailable") }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:root) }
        let input = #"\catcode123=1 \catcode125=2 \catcode35=6 \dimendef\measure=0 "# + "\n" + program
        try Data(input.utf8).write(to:root.appendingPathComponent("main.tex"))
        let process = Process(), pipe = Pipe()
        process.executableURL = executable
        process.arguments = ["-ini","-etex","-no-shell-escape","-interaction=nonstopmode","-halt-on-error","main.tex"]
        process.currentDirectoryURL = root
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let output = String(decoding:pipe.fileHandleForReading.readDataToEndOfFile(),as:UTF8.self)
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus,0,output)
        let lines = output.split(separator:"\n").map(String.init).filter { $0.hasPrefix("BAREN:") }
        XCTAssertEqual(lines,expected)
        XCTAssertEqual(try evaluate(#"\newdimen\measure"# + "\n" + program),lines)
    }
}
