import Foundation
import XCTest
@testable import BarenCore

final class VirtualProjectTests: XCTestCase {
    func testVirtualProjectAndDirectoryGiveTheSamePageDocument() throws {
        let files = [
            "main.tex": #"\documentclass{field}\begin{document}\input{body}\end{document}"#,
            "field.cls": #"\LoadClass{baren}\RequirePackage{style}"#,
            "style.sty": #"\newcommand{\status}{In memory}\barenheader{FIELD}"#,
            "body.tex": #"\status. \[x_1^2=\frac{a}{b}\]"#
        ]
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        for (path, source) in files {
            try Data(source.utf8).write(to: root.appendingPathComponent(path))
        }
        let disk = try Baren.compile(entry: "main.tex", root: root)
        let memory = try Baren.compile(entry: "./main.tex", files: files)
        XCTAssertEqual(try Baren.json(memory), try Baren.json(disk))
        XCTAssertEqual(memory.inputs, ["main.tex", "field.cls", "style.sty", "body.tex"])
    }

    func testVirtualProjectRejectsAmbiguousAndMissingInputs() throws {
        XCTAssertThrowsError(try Baren.compile(entry: "main.tex",
            files: ["main.tex":"A", "./main.tex":"B"]))
        XCTAssertThrowsError(try Baren.compile(entry: "main.tex",
            files: ["main.tex":#"\input{../outside}"#])) { error in
            XCTAssertTrue(String(describing: error).contains("main.tex:1"))
        }
        XCTAssertThrowsError(try Baren.compile(entry: "main.tex",
            files: ["main.tex":#"\input{unknown}"#])) { error in
            XCTAssertTrue(String(describing: error).contains("Cannot read input: unknown.tex"))
        }
    }

    func testOverflowingIntegerReportsAnErrorOn32And64BitHosts() throws {
        XCTAssertThrowsError(try Baren.compile(entry: "main.tex",
            files: ["main.tex":#"\ifnum2147483648=1 A\fi"#])) { error in
            XCTAssertTrue(String(describing: error).contains("Integer outside supported range"))
        }
    }
}
