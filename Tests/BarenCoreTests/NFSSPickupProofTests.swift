import XCTest
@testable import BarenCore

final class NFSSPickupProofTests: XCTestCase {
    private func fixture(_ callback: String, change: String = "", name: String = "MT@setupfont") throws -> EngineJob {
        let input = #"""
        \documentclass{probe}\pagestyle{empty}\makeatletter
        \newcount\cnt \newcount\MT@c \count250=0
        \font\bigfont=cmr10 at 12pt
        \font\smallfont=cmr10 at 10pt
        \def\tick{\global\advance\cnt1\relax}
        \def\MT@step{}\let\MT@original\MT@step
        \let\MT@testfont\smallfont\chardef\MT@num=0
        \begin{document}\parindent=0pt\noindent $x^2$\let\savedpickup\pickup@font
        \def\\#(name){\#(callback)}
        \g@addto@macro\pickup@font{\begingroup\\#(name)\endgroup}
        \def\lineup{\par\noindent {\boldmath $x$} $y$\par}
        \lineup\lineup\lineup\typeout{PFX:a=\the\cnt}
        \begingroup \#(change)\relax\lineup\typeout{PFX:b=\the\cnt}
        \lineup\typeout{PFX:c=\the\cnt}\endgroup
        \lineup\typeout{PFX:d=\the\cnt}
        \let\pickup@font\savedpickup
        \end{document}
        """#
        return EngineJob(project: try ProjectInputs(files: [
            "main.tex": input,
            "probe.cls": #"\def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize"#
        ]), fontProfile: .computerModern, engineProfile: .pdfTeX)
    }

    func testRepeatedLocalSetupUsesFewerStepsWithoutChangingBoundaries() throws {
        let callback = #"\edef\MT@tmp{\expandafter\string\font@name}\ifnum\fontdimen6\font@name>0 \def\MT@local{ok}\fi"#
        let observed = try fixture(callback)
        let ordinary = try fixture(callback, name: "my@setupfont")
        _ = try observed.run("main.tex")
        _ = try ordinary.run("main.tex")
        XCTAssertFalse(observed.pickupProofs.isEmpty)
        XCTAssertTrue(ordinary.pickupProofs.isEmpty)
        XCTAssertLessThan(observed.execution.count, ordinary.execution.count)
        XCTAssertLessThan(observed.expansion.allocated, ordinary.expansion.allocated)
        XCTAssertEqual(observed.messages, ordinary.messages)
        func boundaries(_ job: EngineJob) -> [Int] {
            job.events.indices.filter { if case .textBoundary = job.events[$0] { return true }; return false }
        }
        XCTAssertFalse(boundaries(ordinary).isEmpty)
        XCTAssertEqual(boundaries(observed), boundaries(ordinary))
        XCTAssertNil(observed.state.definitions.pickupProbe)
    }

    func testReadDependenciesAndDynamicOperandsDoNotHideAssignments() throws {
        let examples = [
            (#"\MT@step"#, #"\def\MT@step{\tick}"#),
            (#"\MT@step"#, #"\g@addto@macro\MT@step{\tick}"#),
            (#"\ifcsname MT@new\endcsname\tick\fi"#, #"\def\MT@new{}"#),
            (#"\ifx\MT@step\MT@original\else\tick\fi"#, #"\def\MT@step{1}"#),
            (#"\ifnum\MT@num>0 \tick\fi"#, #"\chardef\MT@num=1"#),
            (#"\ifnum\count250>0 \tick\fi"#, #"\count250=1"#),
            (#"\ifnum\MT@c>0 \tick\fi"#, #"\MT@c=1"#),
            (#"\ifnum\fontdimen6\font>700000 \tick\fi"#, #"\bigfont"#),
            (#"\ifnum\fontdimen6\MT@testfont>700000 \tick\fi"#, #"\let\MT@testfont\bigfont"#),
            (#"\ifcsname MT@local\endcsname\tick\else\def\MT@local{\relax}\fi"#, #"\let\MT@local\relax"#)
        ]
        for (callback, change) in examples {
            let job = try fixture(callback, change: change)
            _ = try job.run("main.tex")
            // g@addto@macro is global even inside the explicit group.
            let last = change.hasPrefix(#"\g@addto@macro"#) ? 72 : 48
            XCTAssertEqual(job.messages.filter { $0.hasPrefix("PFX:") },
                           ["PFX:a=0", "PFX:b=24", "PFX:c=48", "PFX:d=\(last)"], change)
        }
    }

    func testNonlocalEffectsAlwaysRun() throws {
        for callback in [#"\tick"#, #"\aftergroup\tick"#] {
            let job = try fixture(callback)
            _ = try job.run("main.tex")
            XCTAssertTrue(job.pickupProofs.isEmpty, callback)
            XCTAssertEqual(job.messages.filter { $0.hasPrefix("PFX:") },
                           ["PFX:a=72", "PFX:b=96", "PFX:c=120", "PFX:d=144"], callback)
        }
    }

    func testOnlySkippedMacroBodiesMayChangeAndTheBindingIsStillChecked() throws {
        let job = try fixture("")
        let key = TeXSymbol.control("temp")
        func macro(_ name: String, outer: Bool = false) -> TeXMeaning {
            .macro(TeXMacro(prefix: [], delimiters: [], body: [job.controlToken(name)],
                            optionalFirst: nil, isOuter: outer))
        }
        func learn(ordinary: Bool) throws -> MathPickupProof {
            let probe = MathPickupProbe(depth: 0, conditions: 0)
            probe.execute("begingroup", at: 0)
            probe.read(key, skipped: true)
            if ordinary { probe.read(key) }
            probe.read(key, skipped: true)
            probe.execute("endgroup", at: 1)
            return try XCTUnwrap(MathPickupProof(probe, job: job, boundaries: 0))
        }
        job.state.definitions[key] = macro("relax")
        let skipped = try learn(ordinary: false)
        job.lastPickupInputs = skipped.common
        let mixed = try learn(ordinary: true)
        XCTAssertFalse(skipped.common === mixed.common)
        XCTAssertEqual(skipped.common.skippedMacros, [key])
        XCTAssertTrue(mixed.common.skippedMacros.isEmpty)
        XCTAssertEqual(skipped.checksNeeded(job), 1)
        job.state.rememberCheckedPickup(skipped.common)
        XCTAssertEqual(skipped.checksNeeded(job), 0)
        let saved = job.state.definitions
        job.state.definitions[key] = macro("fi")
        XCTAssertEqual(skipped.checksNeeded(job), 1)
        XCTAssertNil(mixed.checksNeeded(job))
        for invalid: TeXMeaning? in [macro("relax", outer: true), .alias(.control("ifx")),
                                    .alias(.control("else")), .alias(.control("fi")), .undefined, nil] {
            job.state.definitions[key] = invalid
            XCTAssertNil(skipped.checksNeeded(job))
        }
        job.state.definitions = saved
        XCTAssertEqual(skipped.checksNeeded(job), 0)
    }

    func testReadAfterASkippedBranchRestoresTheFullDependency() throws {
        for tail in [#"\MT@step"#, #"\ifx\MT@step\MT@original\else\tick\fi"#] {
            let callback = #"\iffalse\relax\relax\relax\MT@step\else\relax\fi"# + tail
            let change = #"\def\MT@step{\tick}"#
            let cached = try fixture(callback, change: change)
            let ordinary = try fixture(callback, change: change, name: "ordinary@setup")
            for job in [cached, ordinary] { _ = try job.run("main.tex") }
            XCTAssertEqual(cached.messages, ordinary.messages)
            XCTAssertFalse(cached.messages.contains("PFX:b=0"))
            XCTAssertTrue(cached.messages.contains("PFX:a=0"))
        }
        let skipped = try fixture(#"\iffalse\relax\relax\relax\MT@step\else\relax\fi"#,
                                  change: #"\def\MT@step{\tick}"#)
        _ = try skipped.run("main.tex")
        XCTAssertTrue(skipped.pickupProofs.values.contains { $0.common.skippedMacros.contains(.control("MT@step")) })
        XCTAssertTrue(skipped.messages.contains("PFX:d=0"))
    }

    func testSkippedMacroMayHaveADefaultOrBeLocallyLetToTheTerminator() throws {
        for (callback, change) in [
            (#"\iftrue\else\MT@step\fi"#, #"\let\MT@step\undefined\newcommand\MT@step[1][x]{\tick}"#),
            (#"\let\MT@step\fi\iftrue\else\MT@step"#, #"\def\MT@step{\tick}"#)
        ] {
            let observed = try fixture(callback, change: change)
            let ordinary = try fixture(callback, change: change, name: "my@setupfont")
            _ = try observed.run("main.tex")
            _ = try ordinary.run("main.tex")
            XCTAssertFalse(observed.pickupProofs.isEmpty)
            XCTAssertEqual(observed.messages, ordinary.messages)
            XCTAssertTrue(observed.messages.contains("PFX:d=0"))
            XCTAssertEqual(observed.events.count, ordinary.events.count)
            XCTAssertLessThan(observed.execution.count, ordinary.execution.count)
        }
    }

    func testChangedBranchMarkerInsideSkippedTextIsRechecked() throws {
        let job = try fixture(#"\iftrue\else\MT@step\fi"#, change: #"\let\MT@step\iftrue"#)
        XCTAssertThrowsError(try job.run("main.tex")) {
            XCTAssertTrue(String(describing: $0).lowercased().contains("conditional"), "\($0)")
        }
        XCTAssertTrue(job.messages.contains("PFX:a=0"))
        XCTAssertFalse(job.messages.contains { $0.hasPrefix("PFX:b=") })
        XCTAssertNil(job.state.definitions.pickupProbe)
    }

    func testCheckedDefinitionsFollowTableCopiesAndMissingKeys() {
        var table = TeXDefinitions()
        let key = TeXSymbol.control("MT@config")
        let missing = TeXSymbol.control("MT@missing")
        table[key] = .countRegister(3)
        let inputs = MathPickupInputs([(key, table[key]), (missing, nil)])
        table.checkedPickupInputs = inputs
        let saved = table

        table[.control("unrelated")] = .characterConstant(0)
        XCTAssertTrue(table.checkedPickupInputs === inputs)
        table[key] = .countRegister(4)
        XCTAssertNil(table.checkedPickupInputs)
        XCTAssertFalse(inputs.matches(table))
        XCTAssertTrue(saved.checkedPickupInputs === inputs)

        table = saved
        table[missing] = .undefined
        XCTAssertNil(table.checkedPickupInputs)
        XCTAssertFalse(inputs.matches(table))
        table = saved
        table.removeValue(forKey: key)
        XCTAssertFalse(inputs.matches(table))
        var defaults = TeXDefinitions()
        defaults[missing] = .characterConstant(1)
        table = saved
        table.fillMissing(from: defaults)
        XCTAssertFalse(inputs.matches(table))
    }

    func testModeSharingRequiresIndependentMatchingObservations() throws {
        let job = try fixture("")
        let shared = TeXSymbol.control("MT@key")
        let font = TeXSymbol.control("OT1/cmr/m/n/10")
        func proof(math: Bool, boundaries: Int = 1, extra: String? = nil,
                   conditions: Int = 0) throws -> MathPickupProof {
            job.inMathMode = math
            let probe = MathPickupProbe(depth: 0, conditions: conditions)
            probe.execute("begingroup", at: 0)
            probe.read(shared)
            probe.read(font)
            if let extra { probe.read(.control(extra)) }
            probe.execute("endgroup", at: 1)
            return try XCTUnwrap(MathPickupProof(probe, job: job, boundaries: boundaries))
        }

        let text = try proof(math: false)
        var repeated = try proof(math: false)
        repeated.includeObservedMode(of: text, after: job)
        job.inMathMode = true
        XCTAssertNil(repeated.checksNeeded(job))

        for var different in [
            try proof(math: true, boundaries: 2), try proof(math: true, extra: "another"),
            try proof(math: true, extra: "OT1/cmr/m/n/12"), try proof(math: true, conditions: 1)
        ] {
            different.includeObservedMode(of: text, after: job)
            XCTAssertFalse(different.observedBothModes)
        }
        for key in [shared, font] {
            job.state.definitions[key] = .characterConstant(1)
            var changed = try proof(math: true)
            changed.includeObservedMode(of: text, after: job)
            XCTAssertFalse(changed.observedBothModes)
            job.state.definitions[key] = nil
        }

        var math = try proof(math: true)
        math.includeObservedMode(of: text, after: job)
        XCTAssertEqual(math.checksNeeded(job), 2)
        job.inMathMode = false
        XCTAssertEqual(math.checksNeeded(job), 2)
        job.state.definitions[shared] = .characterConstant(2)
        XCTAssertNil(math.checksNeeded(job))
        job.inMathMode = true
        XCTAssertNil(math.checksNeeded(job))
    }

    func testLearnPickupRetainsOnlyPreviouslyObservedModesWithMatchingInputs() throws {
        let job = try fixture("")
        let selector = job.controlToken("T1/cmr/m/n/10")
        let key = TeXSymbol.control("MT@temp")
        job.state.definitions[key] = .macro(TeXMacro(
            prefix: [], delimiters: [], body: [job.controlToken("relax")], optionalFirst: nil))
        func learn(math: Bool, skipped: Bool = false) throws -> MathPickupProof {
            job.inMathMode = math
            let probe = MathPickupProbe(depth: 0, conditions: 0)
            probe.execute("begingroup", at: 0)
            probe.read(key, skipped: skipped)
            probe.execute("endgroup", at: 1)
            let start = job.events.count
            job.events.append(.textBoundary)
            job.learnPickup(probe, start: start, selector: selector)
            return try XCTUnwrap(job.pickupProofs[selector.symbol])
        }
        XCTAssertFalse(try learn(math: false, skipped: true).observedBothModes)
        XCTAssertFalse(try learn(math: true).observedBothModes)
        XCTAssertTrue(try learn(math: false).observedBothModes)
        XCTAssertTrue(try learn(math: false).observedBothModes)
        XCTAssertEqual(job.pickupProofs.count, 1)
        job.expansionDepth += 1
        XCTAssertFalse(try learn(math: true).observedBothModes)
        job.assign(.control("outerMacro"), .macro(TeXMacro(
            prefix: [], delimiters: [], body: [], optionalFirst: nil, isOuter: true)), global: false)
        XCTAssertFalse(try learn(math: false).observedBothModes)
    }

    func testSharingSavesOnlyCommonLookupsAndRetainsSelectorChecks() throws {
        let job = try fixture("")
        let key = TeXSymbol.control("MT@shared")
        let selector = TeXSymbol.control("T1/cmr/m/n/10")
        let probe = MathPickupProbe(depth: 0, conditions: 0)
        probe.execute("begingroup", at: 0)
        probe.read(key)
        probe.read(selector)
        probe.execute("endgroup", at: 1)
        let proof = try XCTUnwrap(MathPickupProof(probe, job: job, boundaries: 0))
        XCTAssertEqual(proof.checksNeeded(job), 2)
        job.state.rememberCheckedPickup(proof.common)
        XCTAssertEqual(proof.checksNeeded(job), 1)
        job.state.definitions[selector] = .characterConstant(0)
        XCTAssertNil(proof.checksNeeded(job))
        job.state.definitions[selector] = nil
        XCTAssertEqual(proof.checksNeeded(job), 1)
        job.state.definitions[key] = .characterConstant(1)
        XCTAssertNil(proof.checksNeeded(job))
    }

    func testBoundaryReplayKeepsEveryIndexAndChargesOneBoundedCopy() throws {
        let probe = MathPickupProbe(depth: 0, conditions: 0)
        probe.execute("begingroup", at: 0)
        probe.execute("endgroup", at: 1)
        let limit = MathPickupProof.maximumBoundaries
        for count in [0, 1, limit - 1, limit] {
            let job = try fixture("")
            let proof = try XCTUnwrap(MathPickupProof(probe, job: job, boundaries: count))
            job.events.append(.pageBreak)
            let before = job.steps
            job.cancellationCheckAt = before + 11
            XCTAssertTrue(try job.replayMathPickup(proof, checks: 3))
            XCTAssertEqual(job.steps - before, count == 0 ? 3 : 4)
            XCTAssertEqual(job.execution.untilPoll, count < 8 ? 8 - count : 8 + EngineJob.cancellationInterval - count)
            XCTAssertEqual(job.events.count, count + 1)
            guard case .pageBreak = job.events.first else { return XCTFail("lost the preceding event") }
            for event in job.events.dropFirst() {
                guard case .textBoundary = event else { return XCTFail("changed a text boundary") }
            }
            XCTAssertTrue(job.state.definitions.checkedPickupInputs === proof.common)
        }
        let job = try fixture("")
        XCTAssertNil(MathPickupProof(probe, job: job, boundaries: limit + 1))
        XCTAssertNil(MathPickupProof(probe, job: job, boundaries: -1))
        let proof = try XCTUnwrap(MathPickupProof(probe, job: job, boundaries: limit))
        job.steps = job.inputBudget.stepLimit - 4
        XCTAssertThrowsError(try job.replayMathPickup(proof, checks: 3)) {
            XCTAssertTrue(String(describing: $0).contains("TeX execution limit exceeded"))
        }
        XCTAssertTrue(job.events.isEmpty)
        XCTAssertNil(job.state.definitions.checkedPickupInputs)

        job.steps = 0
        job.pending = "A"
        XCTAssertFalse(try job.replayMathPickup(proof, checks: 3))
        XCTAssertEqual(job.pending, "A")
        job.pending = ""
        let full = job.inputBudget.stepLimit - limit + 1
        job.events = Array(repeating: .textBoundary, count: full)
        XCTAssertFalse(try job.replayMathPickup(proof, checks: 3))
        XCTAssertEqual(job.events.count, full)
        XCTAssertEqual(job.steps, 0)
        XCTAssertNil(job.state.definitions.checkedPickupInputs)
        job.events.removeLast()
        XCTAssertTrue(try job.replayMathPickup(proof, checks: 3))
        XCTAssertEqual(job.events.count, job.inputBudget.stepLimit)
    }

    func testWarmSelectorsShareOnlyVerifiedDefinitions() throws {
        let job = try fixture(#"\MT@step"#)
        _ = try job.run("main.tex")
        let checked = Set(job.pickupProofs.values.map { ObjectIdentifier($0.common) })
        XCTAssertFalse(checked.isEmpty)
        XCTAssertLessThan(checked.count, job.pickupProofs.count)
    }

    func testGlobalWritesDuringOneSelectorReachLaterSelectors() throws {
        let job = try fixture(#"\ifnum\MT@num>0 \tick\fi\MT@step"#,
                              change: #"\def\MT@step{\global\chardef\MT@num=1\global\let\MT@step\relax}"#)
        _ = try job.run("main.tex")
        XCTAssertEqual(job.messages.filter { $0.hasPrefix("PFX:") },
                       ["PFX:a=0", "PFX:b=23", "PFX:c=47", "PFX:d=71"])
    }

    func testCallerConditionsAndRegisterDefaultsAreProtected() throws {
        let probe = MathPickupProbe(depth: 1, conditions: 1)
        probe.primitive("fi", conditions: 1)
        XCTAssertTrue(probe.rejected)
        let job = try fixture("")
        job.document = true
        job.state.escapeCharacter = -1
        job.state.counts[22] = -1
        job.state.numberedDimensions[12] = 0
        let pickup = [TeXSymbol.control("MT@setupfont")]
        XCTAssertTrue(job.canObservePickup(pickup, depth: 1))
        job.state.counts[22] = 0
        XCTAssertFalse(job.canObservePickup(pickup, depth: 1))
        job.state.counts[22] = -1
        job.state.numberedDimensions[12] = 1
        XCTAssertFalse(job.canObservePickup(pickup, depth: 1))
    }
}
