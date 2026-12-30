import XCTest
@testable import BarenCore

final class XeTeXLineReaderTests: XCTestCase {
    private func reader(_ text: String, encoding: XeTeXInput.Encoding = .utf8) throws -> TeXReader {
        let bytes = encoding == .utf16le
            ? text.utf16.flatMap { [UInt8(truncatingIfNeeded: $0), UInt8($0 >> 8)] }
            : Array(text.utf8)
        var file = try XeTeXInput(bytes: bytes, encoding: encoding, fileLimit: 4096)
        let line = try XCTUnwrap(file.nextLine(limit: 4096, checkpoint: {}))
        return TeXReader(file: "child.tex", xeLine: line)
    }

    func testLengthsAndOriginalColumns() throws {
        let inputs: [(String, Unicode.Scalar)] = [
            ("^^61", "a"), ("^^^3b1", "α"), ("^^^^6211", "我"),
            ("^^^^^1f4d6", "📖"), ("^^^^^^020000", "\u{20000}"), ("^^^^^^10ffff", "\u{10ffff}")
        ]
        for (input, scalar) in inputs {
            for mode in [XeTeXInput.Encoding.utf8, .utf16le] {
                let scanner = try reader(input + "Z", encoding: mode)
                let result = try XCTUnwrap(scanner.next())
                XCTAssertEqual(result.symbol, .character(scalar, scalar == "a" ? 11 : 12), input)
                XCTAssertEqual(result.point, SourcePoint(file: "child.tex", line: 1, column: 1))
                XCTAssertEqual(try scanner.next()?.point.column, input.utf8.count + 1)
            }
        }
    }

    func testSuperscriptCatcodeIsReadAtTheMarker() throws {
        var categories = TeXCategories()
        categories["~"] = 7
        let scanner = try reader("~~~3b1~~~3b1")
        XCTAssertEqual(try scanner.next(categories: categories)?.symbol, .character("α", 12))
        categories["~"] = 12
        XCTAssertEqual(try scanner.next(categories: categories)?.symbol, .character("~", 12))
    }

    func testRescanReducedMarkerAndNonHexadecimalFallback() throws {
        let scanner = try reader("^^5e^41^^AB")
        XCTAssertEqual(try scanner.next()?.symbol, .character("A", 11))
        // A capital A is not a hex digit here. The single-character
        // form toggles bit 6 and leaves the following B untouched.
        XCTAssertEqual(try scanner.next()?.symbol, .character("\u{1}", 12))
        XCTAssertEqual(try scanner.next()?.symbol, .character("B", 11))
    }

    func testControlNamesExpandBeforeReadingTheNextCategory() throws {
        var categories = TeXCategories()
        categories["α"] = 11
        let scanner = try reader(#"\p^^72obe^^^^03b1\^^^^^^01f4d6"#)
        XCTAssertEqual(try scanner.next(categories: categories)?.symbol, .xeControlSequence("probeα"))
        XCTAssertEqual(try scanner.next(categories: categories)?.symbol, .xeControlSequence("📖"))
    }

    func testReducedLookaheadSurvivesCopyAndNewCategory() throws {
        var categories = TeXCategories()
        let scanner = try reader(#"\word^^^^0023Z"#)
        XCTAssertEqual(try scanner.next(categories: categories)?.symbol, .control("word"))
        let copy = TeXReader(copying: scanner)
        categories["^"] = 12
        categories["#"] = 11
        XCTAssertEqual(try scanner.next(categories: categories)?.symbol, .character("#", 11))
        XCTAssertEqual(try copy.next()?.symbol, .character("#", 6))
        XCTAssertEqual(try scanner.next()?.point.column, 14)
        XCTAssertEqual(try copy.next()?.point.column, 14)
    }

    func testDecodedScalarsAreNotInputBytes() throws {
        var categories = TeXCategories()
        categories["\u{c3}"] = 13
        categories["é"] = 11
        let scanner = try reader("éé")
        XCTAssertEqual(try scanner.next(categories: categories)?.symbol, .character("é", 11))
        let second = try XCTUnwrap(scanner.next(categories: categories))
        XCTAssertEqual(second.symbol, .character("é", 11))
        XCTAssertEqual(second.point.column, 2)
    }

    func testEmptyLineAndRealFilePositions() throws {
        var file = try XeTeXInput(bytes: Array("x\r\n\r\n^^^^03b1".utf8), fileLimit: 128)
        _ = try file.nextLine(limit: 128, checkpoint: {})
        let empty = try XCTUnwrap(file.nextLine(limit: 128, checkpoint: {}))
        let blank = TeXReader(file: "a", xeLine: empty)
        XCTAssertEqual(try blank.next()?.symbol, .control("par"))
        XCTAssertNil(try blank.next())
        let body = try XCTUnwrap(file.nextLine(limit: 128, checkpoint: {}))
        let current = TeXReader(file: "a", xeLine: body)
        XCTAssertEqual(try current.next()?.point, SourcePoint(file: "a", line: 3, column: 1))
        XCTAssertEqual(try current.next()?.symbol, .character(" ", 10))
        XCTAssertNil(try current.next())
    }

    func testControlWordKeepsTheEndlineChosenAtTheStartOfItsLine() throws {
        var categories = TeXCategories()
        categories["ÿ"] = 11
        categories["Ā"] = 11
        categories["あ"] = 11
        // The end-line parameter still has a byte-sized range in XeTeX.
        // A later assignment must not change a line already read.
        for (code, suffix) in [(-1, ""), (65, "A"), (255, "ÿ"), (256, ""), (12354, "")] {
            let scanner = try reader(#"x\probe"#)
            XCTAssertEqual(try scanner.next(categories: categories, endLineCharacter: code)?.symbol,
                           .character("x", 11))
            let name = try XCTUnwrap(scanner.next(categories: categories, endLineCharacter: 66))
            XCTAssertEqual(name.symbol, .xeControlSequence("probe" + suffix))
            XCTAssertEqual(name.point, SourcePoint(file: "child.tex", line: 1, column: 2))
            XCTAssertNil(try scanner.next(categories: categories, endLineCharacter: 66))
        }
    }

    func testEndlineCanSupplyTheLastDigit() throws {
        let scanner = try reader("^^^^006")
        XCTAssertEqual(try scanner.next(endLineCharacter: 49)?.symbol, .character("a", 11))
        XCTAssertNil(try scanner.next())
        let name = try reader(#"\^^^^006"#)
        XCTAssertEqual(try name.next(endLineCharacter: 49)?.symbol, .control("a"))
        XCTAssertNil(try name.next())
        let disabled = try reader("^^")
        XCTAssertEqual(try disabled.next(endLineCharacter: 256)?.symbol, .character("^", 7))
        XCTAssertEqual(try disabled.next()?.symbol, .character("^", 7))
        XCTAssertNil(try disabled.next())
    }

    func testLineBoundaryDoesNotSupplyDigitsFromOtherLines() throws {
        // Without an endline character XeTeX has a space sentinel.
        XCTAssertEqual(try reader(#"\^^6"#).next(endLineCharacter: -1)?.symbol, .control("v"))
        XCTAssertEqual(try reader("^^6").next(endLineCharacter: 256)?.symbol, .character("v", 11))
        for end in "0123456789abcdef".utf8 {
            for prefix in ["", "\\", #"\word"#] {
                let scanner = try reader(prefix + "^^")
                XCTAssertThrowsError(try scanner.next(endLineCharacter: Int(end))) { error in
                    let diagnostic = error as? EngineDiagnostic
                    XCTAssertEqual(diagnostic?.reason, "Incomplete XeTeX hexadecimal escape at end of line")
                    XCTAssertEqual(diagnostic?.point.column, prefix.utf8.count + 1)
                }
            }
        }
    }

    func testIncompleteLongEscapesInTextAndControlSequences() throws {
        for count in 3...6 {
            let markers = String(repeating: "^", count: count)
            for missing in 1...2 {
                let tail = markers + String(repeating: "0", count: count - missing - 1)
                for prefix in ["", "\\", #"\word"#] {
                    let scanner = try reader(prefix + tail)
                    XCTAssertThrowsError(try scanner.next(endLineCharacter: 54)) { error in
                        let diagnostic = error as? EngineDiagnostic
                        XCTAssertEqual(diagnostic?.reason, "Incomplete XeTeX hexadecimal escape at end of line")
                        XCTAssertEqual(diagnostic?.point.column, prefix.utf8.count + 1)
                    }
                }
            }
            // A complete spelling may use the endline as its final digit.
            let valid = markers + String(repeating: "0", count: count - 2) + "6"
            XCTAssertEqual(try reader(valid).next(endLineCharacter: 49)?.symbol, .character("a", 11))
            XCTAssertEqual(try reader("\\" + valid).next(endLineCharacter: 49)?.symbol, .control("a"))
        }
    }

    func testEarlierNameReductionCanDisplaceTheSpaceSentinel() throws {
        var categories = TeXCategories()
        categories["α"] = 11
        // XeTeX can consult the old tail of this same line after
        // shifting a control spelling. Never take a digit from there.
        let bad = try reader(#"\^^^3b1ab^^6"#)
        XCTAssertThrowsError(try bad.next(categories: categories, endLineCharacter: -1)) { error in
            XCTAssertEqual((error as? EngineDiagnostic)?.point.column, 10)
        }
        let good = try reader(#"\αab^^6"#)
        XCTAssertEqual(try good.next(categories: categories, endLineCharacter: -1)?.symbol,
                       .xeControlSequence("αabv"))
        let short = try reader(#"\^^41ab^^6"#)
        XCTAssertEqual(try short.next(categories: categories, endLineCharacter: -1)?.symbol, .control("Aabv"))
        let before = try reader(#"\^^^3b1ab ^^6"#)
        XCTAssertEqual(try before.next(categories: categories, endLineCharacter: -1)?.symbol,
                       .xeControlSequence("αab"))
        let copy = TeXReader(copying: before)
        for scanner in [before, copy] {
            XCTAssertThrowsError(try scanner.next(categories: categories, endLineCharacter: -1)) { error in
                XCTAssertEqual((error as? EngineDiagnostic)?.point.column, 11)
            }
        }
    }

    func testUnrepresentableExpansionReportsItsSource() throws {
        for text in ["^^^^d800", "^^^^dc00", "^^^^^^00dfff"] {
            let scanner = try reader("a" + text)
            _ = try scanner.next()
            XCTAssertThrowsError(try scanner.next()) { error in
                let diagnostic = error as? EngineDiagnostic
                XCTAssertEqual(diagnostic?.point, SourcePoint(file: "child.tex", line: 1, column: 2))
                XCTAssertEqual(diagnostic?.reason, "XeTeX expanded character is not a Unicode scalar")
            }
        }
        let outside = try reader("^^^^^^110000")
        XCTAssertEqual(try outside.next()?.symbol, .character("^", 7))
    }

    func testNoCrossModePrefixReuse() throws {
        let regular = TeXReader(file: "child.tex", text: "abc\nnext")
        let scanner = try reader("abc")
        _ = try regular.next()
        _ = try scanner.next()
        XCTAssertFalse(scanner.resumePrefix(from: regular))
        XCTAssertFalse(regular.resumePrefix(from: scanner))
    }

    func testEscapeWithoutAFollowingCharacterNamesTheNullControlSequence() throws {
        for end in [-1, 256] {
            for text in ["\\", "^^5c"] {
                let scanner = try reader(text)
                let first = try XCTUnwrap(scanner.next(endLineCharacter: end))
                XCTAssertEqual(first.symbol, .control(""), "\(text) \(end)")
                XCTAssertEqual(first.point, SourcePoint(file: "child.tex", line: 1, column: 1))
                XCTAssertNil(try scanner.next())
            }
        }
        let synthetic = try reader("x")
        _ = try synthetic.next(endLineCharacter: 92)
        XCTAssertEqual(try synthetic.next()?.symbol, .control(""))
        XCTAssertNil(try synthetic.next())
        // A real NUL after the escape names a different control symbol.
        XCTAssertEqual(try reader("\\").next(endLineCharacter: 0)?.symbol, .control("\0"))
        XCTAssertEqual(try reader(#"\^^@"#).next(endLineCharacter: -1)?.symbol, .control("\0"))
    }

    func testNonASCIIAndChainedSuperscriptMarkers() throws {
        var categories = TeXCategories()
        categories["λ"] = 7
        categories["漢"] = 11
        let scanner = try reader(#"\aλλλλ6f22!"#)
        XCTAssertEqual(try scanner.next(categories: categories)?.symbol, .xeControlSequence("a漢"))
        XCTAssertEqual(try scanner.next(categories: categories)?.point.column, 11)
        let chain = "^" + String(repeating: "^5e", count: 1_000) + "^41!"
        let repeated = try reader(chain)
        XCTAssertEqual(try repeated.next()?.symbol, .character("A", 11))
        XCTAssertEqual(try repeated.next()?.point.column, 3_005)
    }

    func testBadScalarInAControlNameIsDiagnosedAtItsMarker() throws {
        let scanner = try reader(#"\ab^^^^d800!"#)
        XCTAssertThrowsError(try scanner.next()) { error in
            let diagnostic = error as? EngineDiagnostic
            XCTAssertEqual(diagnostic?.point, SourcePoint(file: "child.tex", line: 1, column: 4))
            XCTAssertEqual(diagnostic?.reason, "XeTeX expanded character is not a Unicode scalar")
        }
        let outside = try reader(#"\ab^^^^^^110000!"#)
        XCTAssertEqual(try outside.next()?.symbol, .control("ab"))
        XCTAssertEqual(try outside.next()?.symbol, .character("^", 7))
    }

    func testBulkReadsStopAtAnEscapeAndKeepPhysicalColumns() throws {
        let categories = TeXCategories()
        let source = try reader("ABC^^44E")
        let first = try XCTUnwrap(source.next())
        var text = ""
        let result = try XCTUnwrap(source.appendLiteralRun(to: &text, after: first.point,
                                                          categories: categories, limit: 16))
        XCTAssertEqual(text, "BC")
        XCTAssertEqual(result.count, 2)
        XCTAssertEqual(result.last.column, 3)
        let copy = TeXReader(copying: source)
        XCTAssertEqual(try source.next()?.symbol, .character("D", 11))
        XCTAssertEqual(try source.next()?.point.column, 8)
        XCTAssertEqual(try copy.next()?.point.column, 4)
        let group = try reader("{abc^^^^0044}")
        XCTAssertEqual(try group.next()?.symbol, .character("{", 1))
        var tokens: [TeXToken] = []
        XCTAssertEqual(group.appendGroupCharacters(to: &tokens, categories: categories, limit: 32), 3)
        XCTAssertEqual(tokens.map(\.point.column), [2, 3, 4])
        XCTAssertEqual(try group.next()?.symbol, .character("D", 11))
        XCTAssertEqual(try group.next()?.point.column, 13)
    }
}
