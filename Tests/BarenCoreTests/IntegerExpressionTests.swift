import Foundation
import XCTest
@testable import BarenCore

final class IntegerExpressionTests: XCTestCase {
    private func evaluate(_ tex: String) throws -> [String] {
        try TeXEngine.evaluate(entry: "expr.tex", files: ["expr.tex": tex]).messages
    }

    private var fixture: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/conditionals/integer-expressions.tex")
    }

    func testRoundingScaleRangePrecedenceAndExpansion() throws {
        let source = try String(contentsOf: fixture, encoding: .utf8)
        XCTAssertEqual(try evaluate(source), [
            "BAREN:expr-a=14/-33","BAREN:expr-b=-4/-4/4/1/0","BAREN:expr-c=2147483647",
            "BAREN:expr-d=73/11/28","BAREN:expr-e=-3/3.","BAREN:expr-f=5,4/15","BAREN:expr-g=-15","BAREN:expr-h=equal"
        ])
    }

    func testMalformedExpressionsAndIntermediateOverflow() throws {
        let expressions = ["1/0","1*3/0","2147483647+1-1","2147483647*2*0","-2147483647-1",
                           "1+(2*3", "1+()", "-(1+1)", #"(1+2\relax)"#,
                           String(repeating: "(", count: 100) + "1" + String(repeating: ")", count: 100)]
        for value in expressions {
            XCTAssertThrowsError(try evaluate(#"\count0=\numexpr"# + value + #"\relax"#), value) { error in
                XCTAssertEqual((error as? EngineDiagnostic)?.point.file, "expr.tex")
            }
        }
    }

    func testOperandGridAgainstPdfTeX() throws {
        let fm = FileManager.default
        guard fm.isExecutableFile(atPath: "/usr/bin/pdftex") else { throw XCTSkip("pdfTeX unavailable") }
        let directory = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: directory) }
        let probe = try String(contentsOf: fixture, encoding: .utf8)
        var source = String(probe[..<(try XCTUnwrap(probe.range(of: #"\end"#, options: .backwards))).lowerBound])
        for a in [-9,-1,0,1,9] {
            for b in [-17,-2,1,4,11] {
                for c in [-5,-2,1,2,3] {
                    source += "\\immediate\\write16{BAREN:\\value{(\(a)+\(b))*\(b)/\(c)-\(b)/\(c)}}\n"
                }
            }
        }
        source += #"\end"#
        try Data(source.utf8).write(to: directory.appendingPathComponent("expr.tex"))
        let process = Process(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pdftex")
        process.arguments = ["-ini","-etex","-no-shell-escape","-interaction=nonstopmode","-halt-on-error","expr.tex"]
        process.currentDirectoryURL = directory
        process.standardOutput = output
        process.standardError = output
        try process.run()
        let transcript = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, transcript)
        let observed = transcript.split(separator: "\n").map(String.init).filter { $0.hasPrefix("BAREN:") }
        XCTAssertEqual(observed.count, 133)
        XCTAssertEqual(try evaluate(source), observed)
    }
}
