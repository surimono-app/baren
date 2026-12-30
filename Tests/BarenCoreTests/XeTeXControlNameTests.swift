import XCTest
@testable import BarenCore

final class XeTeXControlNameTests: XCTestCase {
    private func token(_ name: String, normalization: Int64 = 0, extraLetters: String = "") throws -> TeXToken {
        var cats = TeXCategories()
        for c in (name + extraLetters).unicodeScalars { cats[c] = 11 }
        cats["^"] = 7
        var source = try XeTeXInput(bytes: Array(("\\" + name + "!\n").utf8), fileLimit: 65_536)
        let line = try XCTUnwrap(source.nextLine(limit: 65_536, normalization: normalization, checkpoint: {}))
        let scanner = TeXReader(file: "names.tex", xeLine: line)
        let first = try XCTUnwrap(scanner.next(categories: cats))
        XCTAssertEqual(try scanner.next(categories: cats)?.symbol, .character("!", 12))
        return first
    }

    func testOnlyTheSelectedInputNormalizationCombinesEquivalentSpellings() throws {
        for (left, right) in [("é","e\u{301}"), ("が","か\u{3099}"), ("K","K"),
                              ("Å","Å"), ("각","\u{1100}\u{1161}\u{11A8}"), ("\u{2F800}","\u{4E3D}")] {
            let a = try token(left)
            let b = try token(right)
            XCTAssertEqual(Array(try XCTUnwrap(a.symbol.name).utf8), Array(left.utf8))
            XCTAssertEqual(Array(try XCTUnwrap(b.symbol.name).utf8), Array(right.utf8))
            XCTAssertFalse(a.symbol == b.symbol)
            XCTAssertEqual(Set([a.symbol, b.symbol]).count, 2)
            for mode: Int64 in [1, 2] {
                let x = try token(left, normalization: mode, extraLetters: right + "A\u{30a}")
                let y = try token(right, normalization: mode, extraLetters: left + "A\u{30a}")
                XCTAssertEqual(x.symbol, y.symbol)
            }
        }
    }

    func testDefinitionsSnapshotsAndReplacementUseWholeSpellings() throws {
        let composed = try token("qZéprobe")
        let separate = try token("qZe\u{301}probe")
        var registry = TeXDefinitions()
        registry[composed.symbol] = .characterConstant(17)
        let previous = registry
        XCTAssertNil(previous[separate.symbol])
        registry[separate.symbol] = .characterConstant(23)
        func value(_ table: TeXDefinitions, _ key: TeXToken) -> Int? {
            guard case .characterConstant(let n) = table.lookup(key, skipped: false) else { return nil }
            return n
        }
        XCTAssertEqual(value(registry, composed), 17)
        XCTAssertEqual(value(registry, separate), 23)
        var changed = composed
        changed.symbol = separate.symbol
        XCTAssertEqual(value(registry, changed), 23)
        registry[composed.symbol] = nil
        XCTAssertNil(value(registry, composed))
        XCTAssertEqual(value(registry, separate), 23)
        XCTAssertEqual(value(previous, composed), 17)
        XCTAssertNil(value(previous, separate))
    }

    func testASCIIDefinitionsAndOrdinaryNamesKeepTheirIdentity() throws {
        let word = try token("relax")
        XCTAssertEqual(word.symbol, .control("relax"))
        XCTAssertEqual(word.lookupCode, TeXDefinitions.lookupCode(.control("relax")))
        XCTAssertEqual(TeXSymbol.control("é"), .control("e\u{301}"))
        XCTAssertEqual(TeXSymbol.xeControlSequence(""), .control(""))
        let kelvin = try token("K")
        XCTAssertFalse(kelvin.symbol == .control("K"))
        XCTAssertEqual(try token("K", normalization: 1).symbol, .control("K"))
    }

    func testReducedAndCopiedControlSequencesFindTheSameDefinition() throws {
        let direct = try token("x漢", extraLetters: "漢")
        let encoded = try token("x^^^^6f22", extraLetters: "漢")
        XCTAssertEqual(direct.symbol, encoded.symbol)
        XCTAssertEqual(try token("x^^^^6f22", extraLetters: "漢").symbol.hashValue, direct.symbol.hashValue)
        XCTAssertEqual(direct.symbol.notation.unicodeScalars.map(\.value), [92,120,28450])
        var protected = encoded
        protected.protected = true
        let stored = protected.storedToken
        XCTAssertEqual(stored.symbol, direct.symbol)
        XCTAssertTrue(stored.storedAfterNoexpand)
        XCTAssertFalse(stored.protected)
    }

    func testStringPoolDistinguishesLongerSpellingsAndSupplementarySymbols() throws {
        let ordinary = TeXCategories()
        let single = try XCTUnwrap(XeControlName(spelling: "\u{ffff}"))
        XCTAssertEqual(single.printed, "")
        XCTAssertFalse(single.needsSeparator(in: ordinary))
        let longer = try XCTUnwrap(XeControlName(spelling: "q\u{ffff}"))
        XCTAssertEqual(longer.printed.unicodeScalars.map(\.value), [113, 65535])
        XCTAssertTrue(longer.needsSeparator(in: ordinary))
        let upper = try XCTUnwrap(XeControlName(spelling: "\u{10000}"))
        XCTAssertTrue(upper.needsSeparator(in: ordinary))
        XCTAssertEqual(upper.printed.unicodeScalars.map(\.value), [65536])
    }

    func testUnicodeSpellingCannotDispatchAnImplicitCommand() throws {
        let job = EngineJob(project: try ProjectInputs(files: ["main.tex": ""]))
        for name in ["SetKeys", "DeclareKeys", "ProcessKeyOptions", "DeclareUnknownKeyHandler"] {
            let spelling = name.split(separator: "K", omittingEmptySubsequences: false).joined(separator: "K")
            let original = try token(name)
            let distinct = try token(spelling)
            XCTAssertTrue(job.isDefined(original.symbol))
            XCTAssertFalse(job.isDefined(distinct.symbol))
            XCTAssertNil(job.primitiveName(distinct))
            let expanded = try job.expandOne(distinct)
            XCTAssertFalse(expanded)
            XCTAssertThrowsError(try job.execute(distinct)) { error in
                let diagnostic = error as? EngineDiagnostic
                XCTAssertEqual(diagnostic?.reason.unicodeScalars.map(\.value),
                               ("Undefined control sequence \\" + spelling).unicodeScalars.map(\.value))
                XCTAssertEqual(diagnostic?.point, distinct.point)
            }
            let normalized = try token(spelling, normalization: 1)
            XCTAssertEqual(normalized.symbol, original.symbol)
            XCTAssertEqual(job.primitiveName(normalized), name)
            job.state.definitions[distinct.symbol] = .alias(.control("relax"))
            XCTAssertEqual(job.primitiveName(distinct), "relax")
            try job.execute(distinct)
            XCTAssertEqual(job.primitiveName(original), name)
        }
    }

    func testMacroExpansionUsesTheExactControlName() throws {
        let job = EngineJob(project: try ProjectInputs(files: ["main.tex": ""]))
        let a = try token("qが")
        let b = try token("qか\u{3099}")
        func define(_ key: TeXToken, _ value: Unicode.Scalar) throws {
            let body: [TeXSymbol] = [.character("{", 1), .character(value, 11), .character("}", 2)]
            try job.push([key] + body.map { TeXToken(symbol: $0, point: key.point) })
            try job.define("def", global: false, prefixes: [])
        }
        try define(a, "A")
        XCTAssertFalse(job.isDefined(b.symbol))
        try define(b, "B")
        XCTAssertFalse(job.sameMeaning(a, b))
        for (token, expected) in [(a, "A"), (b, "B"), (a, "A")] {
            let expanded = try job.expandOne(token)
            XCTAssertTrue(expanded)
            let content = try job.take("replacement")
            XCTAssertEqual(content.symbol.literal, expected)
        }
    }

    func testNoexpandKeepsCanonicalLookalikesSeparateFromImplicitCommands() throws {
        let job = EngineJob(project: try ProjectInputs(files: ["main.tex": ""]))
        for name in ["SetKeys", "DeclareKeys", "ProcessKeyOptions", "DeclareUnknownKeyHandler"] {
            let spelling = name.split(separator: "K", omittingEmptySubsequences: false).joined(separator: "K")
            var distinct = try token(spelling)
            distinct.protected = true
            XCTAssertEqual(distinct.lookupCode, 0)
            XCTAssertTrue(job.actsAsRelaxAfterNoexpand(distinct), name)
            XCTAssertNoThrow(try job.execute(distinct), name)
            // An explicit alias to the built-in still has that meaning.
            job.state.definitions[distinct.symbol] = .alias(.control(name))
            XCTAssertFalse(job.actsAsRelaxAfterNoexpand(distinct), name)
        }
    }

    func testOnlyNonASCIIControlNamesUseUnicodeIdentity() throws {
        for spelling in ["", "A", "relax", "\0"] {
            XCTAssertNil(XeControlName(spelling: spelling))
            XCTAssertEqual(TeXSymbol.xeControlSequence(spelling), .control(spelling))
        }
        XCTAssertNotNil(XeControlName(spelling: "K"))
    }

    func testStringMeaningAndTokenListsPreserveScalarsAndSeparators() throws {
        let spellings = [("é", 11, "é", " "), ("é", 12, "é", ""),
                         ("e\u{301}", 11, "e\u{301}", " "), ("\u{10000}", 12, "\u{10000}", " "),
                         ("\u{ffff}", 12, "", ""), ("X\u{ffff}", 11, "X\u{ffff}", " ")]
        for (name, category, printed, separator) in spellings {
            let job = EngineJob(project: try ProjectInputs(files: ["main.tex": ""]))
            let operand = try token(name)
            for scalar in name.unicodeScalars { job.state.categories[scalar] = category }
            func item(_ symbol: TeXSymbol) -> TeXToken { TeXToken(symbol: symbol, point: operand.point) }
            let key = item(.control("entry"))
            let bang = item(.character("!", 12))
            try job.push([key, item(.character("{", 1)), operand, bang, item(.character("}", 2))])
            try job.define("def", global: false, prefixes: [])
            for (code, escape) in [(92, "\\"), (42, "*"), (-1, ""), (233, "é"), (945, "α")] {
                job.state.escapeCharacter = code
                let plain = escape + printed
                let listed = plain + separator + "!"
                let expanded = try job.expandList([item(.control("string")), operand])
                XCTAssertEqual(Array(try job.spellTokens(expanded).utf8), Array(plain.utf8))
                XCTAssertEqual(Array(try job.spellTokens([operand, bang]).utf8), Array(listed.utf8))
                XCTAssertEqual(Array(try job.meaning(of: key).utf8), Array(("macro:->" + listed).utf8))
            }
        }
    }

    func testCharacterConstantsRequireADirectControlSymbol() throws {
        for (name, expected) in [("é", 233), ("\u{ffff}", 65535), ("e\u{301}", nil),
                                 ("\u{10000}", nil), ("🐒", nil)] as [(String, Int?)] {
            let job = EngineJob(project: try ProjectInputs(files: ["main.tex": ""]))
            let operand = try token(name)
            try job.push([TeXToken(symbol: .character("`", 12), point: operand.point), operand,
                          TeXToken(symbol: .character(" ", 10), point: operand.point)])
            if let expected {
                XCTAssertEqual(try job.scannedInteger().value, expected)
            } else {
                XCTAssertThrowsError(try job.scannedInteger()) { error in
                    XCTAssertEqual((error as? EngineDiagnostic)?.reason, "Improper alphabetic constant")
                }
            }
        }
    }
}
