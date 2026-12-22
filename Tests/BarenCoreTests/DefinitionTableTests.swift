import XCTest
@testable import BarenCore

final class DefinitionTableTests: XCTestCase {
    func testTokensPreserveEverySourceCoordinateAndIndependentFlags() {
        let coordinates = [Int.min, -1, 0, 1, 255, 256, 65_535, 65_536, 0x00ab_cdef,
                           0x00ff_ffff, 0x0100_0000, Int.max]
        for row in coordinates {
            for col in coordinates {
                let point = SourcePoint(file: "長い名前のフォルダ/αβ/本文.tex", line: row, column: col)
                let original = TeXToken(symbol: .control("def"), point: point, protected: true,
                                        spelling: .utf8ControlName, alignmentEnd: true, alignmentRead: .max)
                XCTAssertEqual(original.point, point)
                var copy = original.storedToken
                XCTAssertEqual(copy.point, point)
                XCTAssertTrue(copy.storedAfterNoexpand)
                XCTAssertFalse(copy.protected)
                XCTAssertTrue(copy.alignmentEnd)
                XCTAssertEqual(copy.alignmentRead, .max)
                copy.point.column = row
                copy.point.line = col
                copy.point.file = "a"
                XCTAssertEqual(copy.point, SourcePoint(file: "a", line: col, column: row))
                copy.point = SourcePoint(file: "", line: 1, column: 2)
                XCTAssertEqual(copy.point, SourcePoint(file: "", line: 1, column: 2))
                copy.point = point
                for bits in 0..<8 {
                    copy.protected = bits & 1 != 0
                    copy.alignmentEnd = bits & 2 != 0
                    copy.frozenRelax = bits & 4 != 0
                    copy.symbol = bits & 1 != 0 ? .active("@") : .control("PreviousTotalPages")
                    XCTAssertEqual(copy.protected, bits & 1 != 0)
                    XCTAssertEqual(copy.alignmentEnd, bits & 2 != 0)
                    XCTAssertEqual(copy.frozenRelax, bits & 4 != 0)
                    XCTAssertTrue(copy.storedAfterNoexpand)
                    XCTAssertEqual(copy.point, point)
                    XCTAssertEqual(copy.alignmentRead, .max)
                    XCTAssertEqual(copy.spelling, .utf8ControlName)
                    for spelling in [TeXToken.Spelling.single, .utf8Scalar, .utf8ControlName] {
                        copy.spelling = spelling
                        XCTAssertEqual(copy.point, point)
                        copy.point = point
                        XCTAssertEqual(copy.spelling, spelling)
                        XCTAssertEqual(copy.alignmentRead, .max)
                        XCTAssertTrue(copy.storedAfterNoexpand)
                    }
                    XCTAssertEqual(copy.observesLastPage, bits & 1 == 0)
                }
                XCTAssertEqual(original.point, point)
                XCTAssertTrue(original.protected)
                XCTAssertFalse(original.storedAfterNoexpand)
                XCTAssertFalse(original.frozenRelax)
                XCTAssertTrue(original.alignmentEnd)
            }
        }
    }

    func testFrozenTokenDoesNotAcquireStoredNoexpandWhenFlagsChange() {
        let source = SourcePoint(file: "main.tex", line: 4, column: 2)
        let frozen = TeXToken(symbol: .control("relax"), point: source,
                              protected: true, frozenRelax: true)
        var copy = frozen.storedToken
        XCTAssertTrue(copy.frozenRelax)
        XCTAssertTrue(copy.protected)
        XCTAssertFalse(copy.storedAfterNoexpand)
        copy.alignmentEnd = true
        copy.protected = false
        copy.frozenRelax = false
        XCTAssertFalse(copy.storedAfterNoexpand)
        XCTAssertTrue(copy.alignmentEnd)
        XCTAssertEqual(copy.point, source)
        XCTAssertFalse(frozen.alignmentEnd)
        XCTAssertTrue(frozen.frozenRelax)
        XCTAssertTrue(frozen.protected)

        copy.protected = true
        let stored = copy.storedToken
        XCTAssertFalse(stored.protected)
        XCTAssertTrue(stored.storedAfterNoexpand)
        XCTAssertTrue(stored.alignmentEnd)
        XCTAssertFalse(copy.storedAfterNoexpand)
    }

    private func numbers(_ definitions: TeXDefinitions) throws -> [TeXSymbol: Int] {
        var result = [TeXSymbol: Int]()
        for (key, value) in definitions.entries {
            guard case .characterConstant(let number) = value else {
                XCTFail("Unexpected meaning")
                continue
            }
            XCTAssertNil(result.updateValue(number, forKey: key))
        }
        return result
    }

    func testLastPageReadTracksTheControlNameThroughTokenAndMeaningChanges() {
        let job = EngineJob(project: .memory([:]))
        var t = job.controlToken("def")
        let controls = ["PreviousTotalPages", "@abspage@last"]
        let others: [TeXSymbol] = [.control("def"), .control("PreviousTotalPages "),
                                   .control("@abspage@Last"), .control(""), .control("toks@"),
                                   .active("@"), .character("P", 12), .fontIdentifier("PreviousTotalPages", nil)]
        for (index, name) in controls.enumerated() {
            let key = TeXSymbol.control(name)
            t.symbol = key
            job.refs.observedLastPage = false
            XCTAssertNil(job.getMeaning(t))
            XCTAssertTrue(job.refs.observedLastPage)
            job.state.definitions[key] = .characterConstant(index)
            let saved = job.state.definitions
            job.state.definitions[key] = .undefined
            job.refs.observedLastPage = false
            guard case .undefined? = job.getMeaning(t, skipped: true) else { return XCTFail(name) }
            XCTAssertTrue(job.refs.observedLastPage)
            job.state.definitions = saved
            job.refs.observedLastPage = false
            guard case .characterConstant(let value)? = job.getMeaning(t) else { return XCTFail(name) }
            XCTAssertEqual(value, index)
            XCTAssertTrue(job.refs.observedLastPage)
            for symbol in others {
                t.symbol = symbol
                job.refs.observedLastPage = false
                _ = job.getMeaning(t)
                XCTAssertFalse(job.refs.observedLastPage, symbol.notation)
            }
        }
    }

    func testLayoutRegistersUseTheRequestedGroupSnapshotAndKeepExistingKeys() {
        var table = TeXDefinitions()
        let dim = TeXSymbol.control("dimen@"), glue = TeXSymbol.control("leftskip")
        let active = TeXSymbol.active("!"), other = TeXSymbol.control("other")
        table[dim] = .dimensionRegister(1)
        table[glue] = .skipRegister(2)
        table[other] = .muSkipRegister(3)
        table[active] = .countRegister(4)
        let saved = table
        table[dim] = .undefined
        _ = table.removeValue(forKey: glue)
        table[active] = .dimensionRegister(5)
        var keys: Set<TeXSymbol> = [other]
        table.includeLayoutRegisters(in: &keys)
        XCTAssertEqual(keys, [active, other])
        var savedKeys: Set<TeXSymbol> = []
        saved.includeLayoutRegisters(in: &savedKeys)
        XCTAssertEqual(savedKeys, [dim, glue])
    }

    func testMacroComparisonNormalizesCompactInputInEveryField() throws {
        let job = EngineJob(project: try ProjectInputs(files: ["main.tex": ""]), engineProfile: .pdfTeX)
        let point = SourcePoint(file: "a.tex", line: 2, column: 9)
        let prefix = TeXToken(symbol: .control("item"), point: point)
        let compact = TeXToken(symbol: .character("é", 12), point: point, spelling: .utf8Scalar)
        let bytes = "é".utf8.map { TeXToken(symbol: .character(Unicode.Scalar($0), 12), point: point) }
        func macro(_ sequence: [TeXToken]) -> TeXMacro {
            let tokens = [prefix] + sequence
            return TeXMacro(prefix: tokens, delimiters: [[], tokens], body: tokens, optionalFirst: tokens)
        }
        let original = macro([compact]), expanded = macro(bytes)
        func matches(_ rhs: TeXMacro) -> Bool {
            job.sameMeaning(.macro(original), .macro(rhs), leftSymbol: .control("a"), rightSymbol: .control("b"))
        }
        XCTAssertTrue(matches(expanded))
        var changed = expanded
        changed.delimiters[1].removeLast()
        XCTAssertFalse(matches(changed))
        changed = expanded
        changed.optionalFirst = nil
        XCTAssertFalse(matches(changed))
        changed = expanded
        changed.prefix = []
        XCTAssertFalse(matches(changed))
        changed = expanded
        changed.body = macro(bytes + [prefix]).body
        XCTAssertFalse(matches(changed))
        changed = expanded
        changed.isOuter = true
        XCTAssertFalse(matches(changed))
    }

    func testCopiesRetainTheirOwnBindingsAcrossManyGroups() throws {
        let keys = (0..<1024).map { TeXSymbol.control("a\($0)") }
            + [.active("!"), .character("!", 12), .character("!", 13), .control("!")]
        var table = TeXDefinitions()
        var plain = [TeXSymbol: Int]()
        var stack = [(TeXDefinitions, [TeXSymbol: Int])]()
        for (i, key) in keys.enumerated() {
            table[key] = .characterConstant(i)
            plain[key] = i
        }
        for i in 1...16 {
            stack.append((table, plain))
            for offset in stride(from: i, to: keys.count, by: i + 1) {
                let key = keys[offset]
                if offset % 7 == 0 {
                    table.removeValue(forKey: key)
                    plain.removeValue(forKey: key)
                } else if offset % 5 == 0 {
                    table[key] = nil
                    plain[key] = nil
                } else {
                    table[key] = .characterConstant(i)
                    plain[key] = i
                }
            }
            XCTAssertEqual(try numbers(table), plain)
        }
        for (snapshot, expected) in stack.reversed() {
            XCTAssertEqual(try numbers(snapshot), expected)
            XCTAssertEqual(Set(snapshot.entries.map(\.key)), Set(expected.keys))
            for (key, value) in expected {
                guard case .characterConstant(let number)? = snapshot[key] else {
                    return XCTFail("Lost binding")
                }
                XCTAssertEqual(number, value)
            }
        }
    }

    func testDenseDefaultMergePreservesBothSnapshotsAndLocalBindings() throws {
        let keys = (0..<4096).map { TeXSymbol.control("format@\($0)") }
        var format = TeXDefinitions()
        var local = TeXDefinitions()
        var expected: [TeXSymbol: Int] = [:]
        for (i, key) in keys.enumerated() {
            format[key] = .characterConstant(i)
            if i.isMultiple(of: 3) { local[key] = .characterConstant(i + 8000) }
            expected[key] = i.isMultiple(of: 3) ? i + 8000 : i
        }
        let oldFormat = format
        let oldLocal = local
        local.fillMissing(from: format)
        format[keys[1]] = nil
        local[keys[7]] = nil
        expected[keys[7]] = nil
        XCTAssertEqual(try numbers(local), expected)
        XCTAssertEqual(try numbers(oldFormat).count, keys.count)
        XCTAssertEqual(try numbers(oldLocal).count, (keys.count + 2) / 3)
        XCTAssertNil(oldLocal[keys[1]])
        XCTAssertEqual(try numbers(format)[keys[7]], 7)
        XCTAssertEqual(try numbers(oldLocal)[keys[3]], 8003)
    }

    func testDefaultsRespectExistingUndefinedAliasesAndUnicodeEquality() throws {
        var source = TeXDefinitions()
        var target = TeXDefinitions()
        let composed = TeXSymbol.control("café")
        let decomposed = TeXSymbol.control("cafe\u{301}")
        XCTAssertEqual(composed, decomposed)
        let active = TeXSymbol.active("!")
        let alias = TeXSymbol.control("alias")
        source[composed] = .characterConstant(1)
        source[active] = .characterConstant(2)
        source[alias] = .characterConstant(3)
        target[decomposed] = .characterConstant(7)
        target[active] = .undefined
        target[alias] = .alias(.control("fi"))
        for i in 0..<512 { source[.control("word\(i)")] = .characterConstant(i) }
        let before = target
        target.fillMissing(from: source)
        XCTAssertEqual(target.entries.map(\.key).count, 515)
        XCTAssertEqual(before.entries.map(\.key).count, 3)
        XCTAssertNil(before[.control("word0")])
        guard case .characterConstant(7)? = target[composed],
              case .undefined? = target[active],
              case .alias(.control("fi"))? = target[alias] else {
            return XCTFail("Default replaced an explicit binding")
        }
        source[.control("word1")] = nil
        target[.control("word2")] = nil
        XCTAssertNotNil(target[.control("word1")])
        XCTAssertNotNil(source[.control("word2")])
        XCTAssertNil(source[.control("word1")])
        XCTAssertNil(target[.control("word2")])
    }

    func testNestedLocalDefinitionsRestoreTheGlobalValueInEverySavedGroup() throws {
        let input = #"\def\word{A}\begingroup\def\word{B}\begingroup\def\word{C}\global\def\word{D}\let\saved\word\def\word{E}\word\saved\endgroup\word\def\word{F}\word\endgroup\word\bye"#
        let engine = EngineJob(project: .memory(["main.tex": .text(input)]))
        let result = try engine.run("main.tex")
        let letters = result.events.compactMap { event -> String? in
            if case .text(let text, _) = event { return text }
            return nil
        }.joined()
        XCTAssertEqual(letters, "EDDFD")
    }

    func testSmallBindingsKeepMacroSnapshotsIndependent() throws {
        // A register or a primitive alias must not reserve an entire macro.
        XCTAssertLessThan(MemoryLayout<TeXMeaning>.stride, MemoryLayout<TeXMacro>.stride)

        let point = SourcePoint(file: "defs.tex", line: 3, column: 5)
        let original = TeXToken(symbol: .control("first"), point: point)
        let replacement = TeXToken(symbol: .active("!"), point: point)
        let macro = TeXMacro(prefix: [], delimiters: [[]], body: [original],
                             optionalFirst: nil, isLong: true, isProtected: true)
        let key = TeXSymbol.control("answer")
        var table = TeXDefinitions()
        table[key] = .macro(macro)
        let saved = table
        table[.active("!")] = table[key]
        guard case .macro(var local)? = table[key] else { return XCTFail("Missing macro") }
        local.body = TeXMacroBody([replacement])
        local.isLong = false
        local.delimiters[0].append(replacement)
        table[key] = .macro(local)
        for binding in [saved[key], table[.active("!")]] {
            guard case .macro(let copy)? = binding else { return XCTFail("Lost copy") }
            XCTAssertEqual(copy.body.first?.symbol, original.symbol)
            XCTAssertEqual(copy.body.first?.point, point)
            XCTAssertTrue(copy.delimiters[0].isEmpty)
            XCTAssertTrue(copy.isLong && copy.isProtected)
        }
        guard case .macro(let changed)? = table[key] else { return XCTFail("Lost local macro") }
        XCTAssertEqual(changed.body.first?.symbol, replacement.symbol)
        XCTAssertEqual(changed.delimiters[0].first?.symbol, replacement.symbol)
        XCTAssertFalse(changed.isLong)
        XCTAssertNil(saved[.active("!")])
    }

    func testIndexedCommandsFollowTheMeaningInEachScope() throws {
        let point = SourcePoint(file: "use.tex", line: 15, column: 42)
        let token = TeXToken(symbol: .control("def"), point: point)
        XCTAssertNotEqual(token.commandID, 0)
        var live = TeXDefinitions()
        XCTAssertNil(live.lookup(token, skipped: false))
        live[token.symbol] = .alias(.control("relax"))
        let outer = live
        live[token.symbol] = .undefined
        guard case .undefined? = live.lookup(token, skipped: false),
              case .alias(.control("relax"))? = outer.lookup(token, skipped: false) else {
            return XCTFail("Rebinding changed the wrong table")
        }
        live.fillMissing(from: outer)
        guard case .undefined? = live.lookup(token, skipped: false) else {
            return XCTFail("Merged over an explicit undefined binding")
        }
        live.removeValue(forKey: token.symbol)
        XCTAssertNil(live.lookup(token, skipped: true))
        live.fillMissing(from: outer)
        guard case .alias(.control("relax"))? = live.lookup(token, skipped: false) else {
            return XCTFail("Lost a default binding")
        }
        live[token.symbol] = nil
        XCTAssertNil(live.lookup(token, skipped: false))
        XCTAssertTrue(Array(live.entries).isEmpty)
        let probe = MathPickupProbe(depth: 0, conditions: 0)
        live.pickupProbe = probe
        _ = live.lookup(token, skipped: true)
        XCTAssertEqual(probe.controls, [token.symbol])
        XCTAssertTrue(probe.ordinaryReads.isEmpty)
        _ = live.lookup(token, skipped: false)
        XCTAssertEqual(probe.ordinaryReads, [token.symbol])
        XCTAssertFalse(probe.rejected)
    }

    func testUnindexedNamesUseTheFullSymbolAcrossCollisionsAndSnapshots() {
        let point = SourcePoint(file: "collision.tex", line: 1, column: 1)
        var seen = [UInt16: TeXToken]()
        // More controls than buckets. Never assume a particular hash seed.
        for n in 0...1024 {
            let b = TeXToken(symbol: .control("untagged@\(n)"), point: point)
            XCTAssertEqual(b.commandID, 0)
            guard let a = seen.updateValue(b, forKey: b.lookupCode) else { continue }
            var table = TeXDefinitions()
            table[a.symbol] = .characterConstant(1)
            XCTAssertNil(table.lookup(b, skipped: false))
            let saved = table
            table[b.symbol] = .characterConstant(2)
            table.removeValue(forKey: a.symbol)
            XCTAssertNil(saved.lookup(b, skipped: false))
            XCTAssertNil(table.lookup(a, skipped: true))
            guard case .characterConstant(1)? = saved.lookup(a, skipped: false),
                  case .characterConstant(2)? = table.lookup(b, skipped: false) else {
                return XCTFail("Bindings were confused across a saved group")
            }
            return
        }
        XCTFail("The test needs more names than the table has buckets")
    }

    func testGlobalAssignmentsCompareRolesAndInvalidateOnlyTheirOwnInputs() throws {
        let job = EngineJob(project: try ProjectInputs(files: ["main.tex": ""]))
        let target = TeXSymbol.control("ifMT@custom")
        let token = TeXToken(symbol: target, point: .init(file: "test.tex", line: 2, column: 3))
        let parent = BranchMeanings(), child = BranchMeanings()
        let input = MathPickupInputs([(target, .alias(.control("iftrue")))])
        let unrelated = MathPickupInputs([(.control("untouched"), nil)])
        job.assign(target, .alias(.control("iftrue")), global: false)
        job.state.definitions.checkedPickupInputs = input
        job.state.branchMeanings = parent
        job.saved.append(job.state)
        job.assign(target, .alias(.control("fi")), global: false)
        job.state.definitions.checkedPickupInputs = unrelated
        job.state.branchMeanings = child
        let saved = job.state
        let probe = MathPickupProbe(depth: 0, conditions: 0)
        job.state.definitions.pickupProbe = probe
        job.state.branchMeanings = child
        _ = job.state.definitions.lookup(token, skipped: true)
        XCTAssertEqual(probe.controls, [target])
        XCTAssertTrue(probe.ordinaryReads.isEmpty)
        var local = job.state
        let localProbe = MathPickupProbe(depth: 0, conditions: 0)
        local.definitions.pickupProbe = localProbe
        local.branchMeanings = child
        localProbe.approve(target, global: false, depth: 1)
        local.defineSymbol(.init(target), as: .alias(.control("fi")), conditionalCode: job.conditionalCode)
        XCTAssertFalse(localProbe.rejected)
        XCTAssertEqual(localProbe.ordinaryReads, [target])
        XCTAssertTrue(local.branchMeanings === child)

        job.assign(target, .alias(.control("iffalse")), global: true)
        XCTAssertTrue(probe.rejected)
        XCTAssertTrue(probe.ordinaryReads.isEmpty)
        XCTAssertNil(job.state.branchMeanings)
        XCTAssertTrue(job.state.definitions.checkedPickupInputs === unrelated)
        let restored = try XCTUnwrap(job.saved.popLast())
        XCTAssertTrue(restored.branchMeanings === parent)
        XCTAssertNil(restored.definitions.checkedPickupInputs)
        guard case .alias(.control("iffalse"))? = restored.definitions.lookup(token, skipped: false),
              case .alias(.control("iffalse"))? = job.state.definitions.lookup(token, skipped: false),
              case .alias(.control("fi"))? = saved.definitions.lookup(token, skipped: false) else {
            return XCTFail("Global assignment updated the wrong snapshot")
        }
    }

    func testChangingTheTokenRecomputesItsIndexWithoutChangingItsSpelling() {
        let point = SourcePoint(file: "case.tex", line: 2, column: 7)
        var table = TeXDefinitions()
        let initial = TeXToken(symbol: .control("ifx"), point: point, spelling: .utf8ControlName)
        var token = initial
        for (i, key) in [initial.symbol, .control("let"), .active("!"), .control("!"),
                         .control("café"), .character("!", 12), .control("the")].enumerated() {
            table[key] = .characterConstant(i)
            token.symbol = key
            guard case .characterConstant(let found)? = table.lookup(token, skipped: false), found == i else {
                return XCTFail("Token retained another command's meaning")
            }
            XCTAssertEqual(token.point, point)
            XCTAssertEqual(token.spelling, .utf8ControlName)
            if i == 1 { XCTAssertNotEqual(initial.commandID, token.commandID) }
            if (2...5).contains(i) { XCTAssertEqual(token.commandID, 0) }
        }
        XCTAssertNotEqual(token.commandID, 0)
        token.symbol = .control("cafe\u{301}")
        guard case .characterConstant(4)? = table.lookup(token, skipped: true),
              case .characterConstant(0)? = table.lookup(initial, skipped: false) else {
            return XCTFail("Lost Unicode equality or an original command")
        }
    }

    func testDirectChangesInvalidateOnlyTheEditedState() {
        let original = BranchMeanings()
        var base = TeXState()
        base.definitions[.control("end")] = .alias(.control("fi"))
        base.branchMeanings = original
        var child = base
        child.definitions.removeValue(forKey: .control("end"))
        XCTAssertNil(child.branchMeanings)
        XCTAssertTrue(base.branchMeanings === original)
        XCTAssertNotNil(base.definitions[.control("end")])
        XCTAssertNil(child.definitions[.control("end")])
        child.branchMeanings = original
        child.definitions.fillMissing(from: base.definitions)
        XCTAssertNil(child.branchMeanings)
        child.branchMeanings = original
        child.definitions[.control("end")] = .alias(.control("else"))
        XCTAssertNil(child.branchMeanings)
        XCTAssertTrue(base.branchMeanings === original)
    }
}
