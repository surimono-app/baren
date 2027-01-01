import XCTest
@testable import BarenCore

final class DocumentCommandTests: XCTestCase {
    func testProtectedArgumentScannerSeparatesFontKernsAndLigatures() throws {
        let dist = try ReferenceTeX.current.distribution()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        // Relative origins and glyph slots from article at 10 pt (cmr10).
        let inputs: [(String, String, [Int], Int64)] = [
            (#"\NewDocumentCommand\grab{m}{#1}"#, #"A\grab{V}"#, [65, 86], 418_702),
            (#"\NewDocumentCommand\grab{O{V}}{#1}"#, #"A\grab"#, [65, 86], 491_521),
            (#"\NewDocumentCommand\grab{o m}{#2}"#, #"A\grab{V}"#, [65, 86], 491_521),
            (#"\NewDocumentCommand\grab{s m}{#2}"#, #"A\grab{V}"#, [65, 86], 491_521),
            (#"\NewExpandableDocumentCommand\grab{O{V}m}{#1#2}"#, #"A\grab{F}"#, [65, 86, 70], 418_702),
            (#"\NewDocumentCommand\grab{O{i}m}{#1#2}"#, #"f\grab{W}"#, [102, 105, 87], 200_250),
            (#"\NewDocumentCommand\grab{m}{#1}"#, #"f\grab{i}"#, [12], 364_090)
        ]
        for (declaration, body, slots, offset) in inputs {
            let source = #"\documentclass{article}\pagestyle{empty}"# + declaration
                + #"\begin{document}\noindent "# + body + #"\relax X\par\end{document}"#
            try source.write(to: directory.appendingPathComponent("main.tex"), atomically: true, encoding: .utf8)
            let out = try Baren.compileProject(entry: "main.tex", root: directory,
                texmf: dist, fontProfile: .computerModern, engineProfile: .dvi)
            let runs = try XCTUnwrap(out.document.pages.first).runs
            XCTAssertEqual(runs.compactMap { $0.texSlot.map(Int.init) }, slots + [88], declaration)
            guard runs.count >= 2 else { continue }
            XCTAssertEqual(runs[1].xSP - runs[0].xSP, offset, declaration)
        }
    }

    private func messages(_ program: String) throws -> [String] {
        let input = #"\documentclass{baren}\begin{document}"# + program + #"\end{document}"#
        return try Baren.compile(entry: "main.tex", files: ["main.tex": input]).messages
    }

    func testProtectedDelimiterPeekLeavesAnOuterMacroForOrdinaryExecution() throws {
        for spec in ["s", "o", "s o", "s t!", "s O{}", "s d<>", "s s s"] {
            let input = #"\outer\def\outside{\typeout{OUTSIDE}}\NewDocumentCommand\peektest{"#
                + spec + #"}{\typeout{CALL}}\peektest\outside"#
            XCTAssertEqual(try messages(input), ["CALL", "OUTSIDE"], spec)
        }
        let input = #"""
        \outer\def\outside{\typeout{OUTSIDE}}
        \def\spacemaker#1{\let\blank= #1}\spacemaker{ }
        \NewDocumentCommand\peektest{s o}{\typeout{CALL}}\peektest\blank\outside
        """#
        XCTAssertEqual(try messages(input), ["CALL", "OUTSIDE"])
    }

    func testProtectedPeekStillRejectsAnOuterMacroWhenItIsConsumed() throws {
        for (spec, input) in [("s m", #"\outside"#), ("s o m", #"\outside"#),
                              ("s o", #"[\outside]"#), ("s r<>", #"<\outside>"#),
                              (#"t\outside"#, #"\outside"#)] {
            let setup = #"\NewDocumentCommand\peektest{"# + spec + #"}{}\outer\def\outside{X}"#
            XCTAssertThrowsError(try messages(setup + #"\peektest"# + input)) {
                XCTAssertTrue(String(describing: $0).contains("Forbidden outer control sequence"), spec)
            }
        }
        let setup = #"\NewDocumentCommand\peektest{t~}{}\outer\def~{X}\let\same=~"#
        XCTAssertThrowsError(try messages(setup + #"\peektest\same"#)) {
            XCTAssertTrue(String(describing: $0).contains("Forbidden outer control sequence"))
        }
    }

    func testProtectedPeekPreservesExistingNoexpandBehavior() throws {
        let result = try messages(#"""
        \NewDocumentCommand\peektest{s o}{\typeout{PEEK}}
        \NewDocumentCommand\named{t\outside}{\typeout{NAMED/\IfBooleanTF{#1}{Y}{N}}}
        \NewDocumentCommand\activepeektest{t~}{\typeout{ACTIVE/\IfBooleanTF{#1}{Y}{N}}}
        \outer\def\outside{\typeout{OUTSIDE}}\outer\def~{X}\let\same=~
        \expandafter\peektest\noexpand\outside
        \expandafter\named\noexpand\outside
        \expandafter\activepeektest\noexpand~
        \expandafter\activepeektest\noexpand\same
        """#)
        XCTAssertEqual(result, ["PEEK", "NAMED/Y", "ACTIVE/Y", "ACTIVE/Y"])
    }

    func testDocumentPeekRespectsEnclosingScansAndPrivateBoundaries() throws {
        let job = EngineJob(project: .memory([:]))
        let point = SourcePoint(file: "input.tex", line: 7, column: 21)
        let token = TeXToken(symbol: .control("outside"), point: point)
        let macro = TeXMacro(prefix: [], delimiters: [], body: [], optionalFirst: nil, isOuter: true)
        job.assign(token.symbol, .macro(macro), global: false)
        job.restrictedScanDepth = 2
        job.frames = [TeXFrame([token])]
        XCTAssertThrowsError(try job.raw(documentPeek: true)) {
            XCTAssertEqual(($0 as? EngineDiagnostic)?.point, point)
            XCTAssertEqual(($0 as? EngineDiagnostic)?.reason, #"Forbidden outer control sequence while scanning: \outside"#)
        }
        var end = job.controlToken("egroup")
        end.alignmentEnd = true
        job.restrictedScanDepth = 1
        job.frames = [TeXFrame([end])]
        XCTAssertThrowsError(try job.raw(documentPeek: true)) {
            XCTAssertEqual(($0 as? EngineDiagnostic)?.reason, "Forbidden alignment template end while scanning")
        }
    }

    func testXparseOptionalGroupPeeksAtAnOuterMacro() throws {
        let source = #"""
        \documentclass{probe}\usepackage{xparse}
        \begin{document}
        \outer\def\outside{\typeout{OUTSIDE}}
        \NewDocumentCommand\smalltest{g}{\typeout{G/\IfNoValueTF{#1}{absent}{#1}}}
        \NewDocumentCommand\bigtest{G{default}}{\typeout{G/#1}}
        \smalltest\outside\bigtest\outside
        \expandafter\smalltest\noexpand\outside
        \end{document}
        """#
        let package = #"\ExplSyntaxOn\def\__cmd_normalize_type_g:w{}\def\__cmd_normalize_type_G:w{}\ExplSyntaxOff"#
        let files = ["main.tex": source, "probe.cls": "", "xparse.sty": package]
        let result = try Baren.compile(entry: "main.tex", files: files)
        XCTAssertEqual(result.messages, ["G/absent", "OUTSIDE", "G/default", "OUTSIDE", "G/absent"])
    }

    func testXparseGroupScannerWithEachRegistrationNamespace() throws {
        // Isolate the scanner from package loading. The public comparison
        // tool exercises the unmodified xparse files and the same inputs.
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/xparse-groups")
        let data = try Data(contentsOf: root.appendingPathComponent("expected.json"))
        struct Reference: Decodable {
            struct Case: Decodable { let exit: Int; let trace: [String] }
            let cases: [String: Case]
        }
        let cases = try JSONDecoder().decode(Reference.self, from: data).cases
        let reasons = [
            "short.tex": "Paragraph ended before a non-long macro argument was complete",
            "expandable.tex": "Optional groups are not allowed in an expandable document command",
            "defaults.tex": "Circular document command argument defaults",
            "legacy-only.tex": "Unsupported document command argument specification: G",
            "missing-package.tex": "Unsupported document command argument specification: g"
        ]
        for namespace in ["__cmd", "__xparse"] {
            let registration = #"""
            \ExplSyntaxOn
            \def\\#(namespace)_normalize_type_g:w{}
            \def\\#(namespace)_normalize_type_G:w{}
            \ExplSyntaxOff
            """#
            for (file, expected) in cases.sorted(by: { $0.key < $1.key }) {
                let source = try String(contentsOf: root.appendingPathComponent(file), encoding: .utf8)
                    .replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{probe}"#)
                let files = ["main.tex": source, "probe.cls": "", "xparse.sty": registration,
                             "xparse-2020-10-01.sty": registration]
                for profile in [BarenEngineProfile.standard, .dvi, .pdfTeX] {
                    if let reason = reasons[file] {
                        XCTAssertNotEqual(expected.exit, 0)
                        XCTAssertThrowsError(try Baren.compileProject(entry: "main.tex", files: files,
                                                                      engineProfile: profile)) {
                            XCTAssertEqual(($0 as? EngineDiagnostic)?.reason, reason, file)
                        }
                    } else {
                        XCTAssertEqual(expected.exit, 0)
                        let result = try Baren.compileProject(entry: "main.tex", files: files, engineProfile: profile)
                        XCTAssertEqual(result.document.messages.filter { $0.hasPrefix("BAREN-OPT:") },
                                       expected.trace, "\(namespace) \(file)")
                    }
                }
            }
        }
    }

    func testOptionalGroupRequiresBothPackageAndRegistration() {
        for preamble in [#"\usepackage{xparse}"#, #"\ExplSyntaxOn\def\__cmd_normalize_type_g:w{}\ExplSyntaxOff"#] {
            let source = #"\documentclass{probe}"# + preamble
                + #"\NewDocumentCommand\Check{g}{}\begin{document}A\end{document}"#
            let files = ["main.tex": source, "probe.cls": "", "xparse.sty": ""]
            XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: files)) {
                XCTAssertEqual(($0 as? EngineDiagnostic)?.reason,
                               "Unsupported document command argument specification: g", preamble)
            }
        }
    }

    func testMixedSignatureAndNestedOptionalArgument() throws {
        let result = try messages(#"""
        \NewDocumentCommand\probe{s O{Default} m +m}{\typeout{A=\IfBooleanTF{#1}{yes}{no}/\detokenize{#2}/#3}}
        \probe{M}{a\par b}\probe * [a[b]c]{N}{x}\probe[{a][b}]{O}{y}\probe[{{a}}]{P}{z}
        """#)
        XCTAssertEqual(result, ["A=no/Default/M", "A=yes/a[b]c/N", "A=no/a][b/O", "A=no/{a}/P"])
    }

    func testProtectedBooleanLookaheadUsesCharacterMeaningAndControlSequenceIdentity() throws {
        let result = try messages(#"""
        \def\spacemaker#1{\let\spacealias= #1}\spacemaker{ }
        \let\asterisk=*\let\bang=!
        \def\trigger{\typeout{PENDING}*}
        \def\marker{\typeout{CONTROL}}\let\markeralias\marker
        \NewDocumentCommand\starprobe{s}{\typeout{STAR-\IfBooleanTF{#1}{YES}{NO}}}
        \NewDocumentCommand\bangprobe{t!}{\typeout{BANG-\IfBooleanTF{#1}{YES}{NO}}}
        \NewDocumentCommand\markerprobe{t\marker}{\typeout{MARKER-\IfBooleanTF{#1}{YES}{NO}}}
        \def\afterstar#1{\typeout{AFTER-\detokenize{#1}}}
        \NewDocumentCommand\missprobe{s}{\afterstar}
        \starprobe\asterisk
        \starprobe\spacealias\asterisk
        \starprobe\trigger
        \starprobe{*}
        \bangprobe\bang
        \markerprobe\spacealias\marker
        \markerprobe\markeralias
        \setbox0=\hbox{A\starprobe\spacealias B}
        \setbox1=\hbox{A B}
        \ifdim\wd0=\wd1\typeout{SPACE-KEPT}\fi
        \missprobe\spacealias{tail}
        """#)
        XCTAssertEqual(result, ["STAR-YES", "STAR-YES", "STAR-NO", "PENDING", "STAR-NO", "BANG-YES",
                                "MARKER-YES", "MARKER-NO", "CONTROL", "STAR-NO", "SPACE-KEPT", "AFTER-tail"])
    }

    func testProtectedTokenTestWithAnImplicitCharacterAsDelimiter() throws {
        let result = try messages(#"""
        \let\bang=!\let\twin=\bang
        \NewDocumentCommand\probe{t\bang m}{\typeout{\IfBooleanTF{#1}{YES}{NO}/\detokenize{#2}.}}
        \probe\bang{tail}
        \probe\twin
        \probe!
        \NewDocumentCommand\many{s t! m}{\typeout{\IfBooleanTF{#1}{1}{0}\IfBooleanTF{#2}{1}{0}/#3}}
        \many\bang{one}
        \begingroup
        \let\asterisk=*\catcode42=13
        \let*=\asterisk
        \many*\twin{two}
        \endgroup
        """#)
        XCTAssertEqual(result, ["YES/tail.", #"NO/\twin ."#, "NO/!.", "01/one", "11/two"])
    }

    func testProtectedActiveDelimiterUsesItsLiveMeaning() throws {
        let result = try messages(#"""
        \begingroup
        \let~=!\let\tildealias=~
        \NewDocumentCommand\probe{t~ m}{\typeout{\IfBooleanTF{#1}{YES}{NO}/\detokenize{#2}.}}
        \probe~{self}
        \probe\tildealias{alias}
        \probe!{literal}
        \def~{A}\let\same~\def\also{A}\def\other{B}
        \probe\same{same}
        \probe\also{equivalent}
        \probe\other
        \endgroup
        """#)
        XCTAssertEqual(result, ["YES/self.", "YES/alias.", "YES/literal.", "YES/same.",
                                "YES/equivalent.", #"NO/\other ."#])
    }

    func testProtectedActiveDelimiterComparesTheStoredMeaning() throws {
        let result = try messages(#"""
        \begingroup
        \def~{\typeout{EXPANDED}}\let\same=~
        \NewDocumentCommand\probe{t~ m}{\typeout{\IfBooleanTF{#1}{YES}{NO}/\detokenize{#2}.}}
        \expandafter\probe\noexpand~{self}
        \expandafter\probe\noexpand\same{alias}
        \endgroup
        """#)
        XCTAssertEqual(result, ["YES/self.", "YES/alias."])
    }

    func testUndefinedActiveDelimiterDoesNotConsumeTheEndOfAnOption() throws {
        let result = try TeXEngine.evaluate(entry: "main.tex", files: [
            "main.tex": #"\documentclass[a,b]{sample}\begin{document}X\end{document}"#,
            "sample.cls": #"""
            \catcode33=13
            \NewDocumentCommand\probe{t!}{\typeout{\IfBooleanTF{#1}{YES}{NO}}}
            \DeclareOption{a}{\probe}
            \DeclareOption{b}{\typeout{B}}
            \ProcessOptions
            \expandafter\probe\noexpand!
            \probe\UndefinedToken
            """#
        ])
        XCTAssertEqual(result.messages, ["NO", "B", "YES", "YES"])
    }

    func testProtectedBooleanSkipsImplicitSpacesBeforeAnOptionalArgument() throws {
        let result = try messages(#"""
        \def\spacemaker#1{\let\blank= #1}\spacemaker{ }
        \let\asterisk=*
        \NewDocumentCommand\probe{s o m}{\typeout{\IfBooleanTF{#1}{S}{P}/#2/#3}}
        \probe\blank[one]{two}
        \probe\blank\asterisk[three]{four}
        \NewDocumentCommand\testblank{t\blank m}{\typeout{\IfBooleanTF{#1}{S}{P}/#2}}
        \testblank\blank{five}
        """#)
        XCTAssertEqual(result, ["P/one/two", "S/three/four", "P/five"])
    }

    func testExpandableBooleanLookaheadKeepsImplicitCharactersAsArguments() throws {
        let result = try messages(#"""
        \def\spacemaker#1{\let\spacealias= #1}\spacemaker{ }
        \let\asterisk=*\let\bang=!
        \def\marker{}\let\markeralias\marker
        \NewExpandableDocumentCommand\starprobe{sm}{\IfBooleanTF{#1}{YES}{NO}/\detokenize{#2}.}
        \NewExpandableDocumentCommand\bangprobe{t!m}{\IfBooleanTF{#1}{YES}{NO}/\detokenize{#2}.}
        \NewExpandableDocumentCommand\markerprobe{t\marker m}{\IfBooleanTF{#1}{YES}{NO}/\detokenize{#2}.}
        \typeout{\starprobe\asterisk}
        \typeout{\starprobe{*}{tail}}
        \typeout{\starprobe\spacealias}
        \typeout{\bangprobe\bang}
        \typeout{\markerprobe\markeralias}
        """#)
        XCTAssertEqual(result, [#"NO/\asterisk ."#, "YES/tail.", #"NO/\spacealias ."#, #"NO/\bang ."#,
                                #"NO/\markeralias ."#])
    }

    func testMissingOptionRestoresSpacesAndUsesLaterArgumentsForDefaults() throws {
        let result = try messages(#"""
        \NewDocumentCommand\widthtest{m O{D}}{(#1:#2)}
        \setbox0=\hbox{\widthtest{A} B}\setbox1=\hbox{(A:D) B}
        \ifdim\wd0=\wd1\message{space kept}\fi
        \NewDocumentCommand\probe{O{#2} O{#3} m}{\message{#1/#2/#3}}
        \probe{ok}\probe[one][two]{three}
        """#)
        XCTAssertEqual(result, ["space kept", "ok/ok/ok", "one/two/three"])
    }

    func testScopedDefinitionsProtectionAliasesAndProvide() throws {
        let result = try messages(#"""
        \NewDocumentCommand\probe{m}{\message{old#1}}
        \let\saved\probe\edef\delayed{\probe{X}}
        \ProvideDocumentCommand\probe{invalid}{ignored}
        {\RenewDocumentCommand\probe{m}{\message{local#1}}\delayed}
        \delayed\DeclareDocumentCommand\probe{m}{\message{new#1}}\saved{Y}
        """#)
        XCTAssertEqual(result, ["localX", "oldX", "newY"])
    }

    func testErrorConditions() {
        for (source, error) in [
            (#"\NewDocumentCommand\probe{+m m}{}\probe{a}{a\par b}"#, "Paragraph"),
            (#"\NewDocumentCommand\probe{m +m}{}\probe{a\par b}{a}"#, "Paragraph"),
            (#"\NewDocumentCommand\probe{Q}{}"#, "Unsupported"),
            (#"\NewDocumentCommand\probe{m+}{}"#, "Missing"),
            (#"\RenewDocumentCommand\missing{m}{}"#, "Undefined"),
            (#"\NewDocumentCommand\probe{}{}\NewDocumentCommand\probe{}{}"#, "already"),
            (#"\NewDocumentCommand\probe{O{x#2} O{#1}}{}\probe"#, "Circular"),
            (#"\NewDocumentCommand\probe{O{#7}}{}"#, "Undefined parameter"),
            (#"\IfBooleanTF{X}{}{}"#, "Boolean")
        ] {
            XCTAssertThrowsError(try messages(source)) {
                XCTAssertTrue(String(describing: $0).contains(error), "\(source) -- \($0)")
            }
        }
    }

    func testExpandableConditionsCompareSpellingAndOnlyDereferenceFirstValue() throws {
        let result = try messages(#"""
        \newif\ifaccept\ExplSyntaxOn
        \def\word{x}\tl_set:Nn\vword{\word}
        \edef\a{\legacy_if:nT{accept}{X}\legacy_if:nF{accept}{A}\str_if_eq:VnTF\vword{\word}{T}{F}\str_if_eq:VnF\vword{x}{B}}
        \accepttrue\newcount\sampleint\sampleint=43\relax
        \edef\b{\legacy_if:nT{accept}{Y}\str_if_eq:VnT\sampleint{43}{N}\str_if_eq:nnF{\word}{x}{V}}
        \typeout{\a/\b}\ExplSyntaxOff
        """#)
        XCTAssertEqual(result, ["ATB/YNV"])
    }
}

extension DocumentCommandTests {
    func testMetadataExpansionAndNamedVariantGenerationMatchKernel() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(contentsOf: root.appendingPathComponent("Fixtures/expandable-document-commands/metadata.tex"), encoding: .utf8)
        XCTAssertEqual(try messages(source), [
            "BAREN:metadata=\\BareWord ", "BAREN:blank=T/F/F/T/F",
            "BAREN:string=abc\\bareword z/ABC", "BAREN:variant=<new>",
            "BAREN:generated=[value/new]"
        ])
        XCTAssertThrowsError(try messages(#"\ExplSyntaxOn\use:x{#1}\ExplSyntaxOff"#))
    }

    func testAliasedOptionalSignatureSurvivesRenewal() throws {
        let result = try messages(#"""
        \NewDocumentCommand\probe{O{old} m}{ignored}\let\saved\probe
        \RenewDocumentCommand\probe{m}{\message{captured=#1}}
        \saved[opt]{tail}
        """#)
        XCTAssertEqual(result, ["captured=opt"])
    }
}

extension DocumentCommandTests {
    func testExpandableDocumentCommandsCaptureAtExpansionTime() throws {
        let result = try messages(#"""
        \def\word{old}
        \NewExpandableDocumentCommand\probe{s O{fallback} m}{\IfBooleanTF{#1}{star}{plain}/#2/#3/\word}
        \edef\captured{\probe*[given]{first}}\def\word{new}
        \typeout{\captured}\typeout{\probe{second}}
        \NewDocumentCommand\protectedprobe{m}{\typeout{old#1}}
        \edef\delayed{\protectedprobe{X}}
        \RenewDocumentCommand\protectedprobe{m}{\typeout{new#1}}\delayed
        """#)
        XCTAssertEqual(result, ["star/given/first/old", "plain/fallback/second/new", "newX"])
    }

    func testExpandableOptionalLookaheadAndDefaultDependencies() throws {
        let result = try messages(#"""
        \NewExpandableDocumentCommand\probe{s O{fallback} m}{\IfBooleanTF{#1}{T}{F}/#2/#3}
        \typeout{\probe{*}[a[b]c]{tail}}\typeout{\probe{[}option]{tail}}
        \NewExpandableDocumentCommand\defaults{O{#2} O{#3} m}{#1/#2/#3}
        \edef\captured{\defaults{answer}}\typeout{\captured}
        \NewExpandableDocumentCommand\none{}{zero}\typeout{\none}
        """#)
        XCTAssertEqual(result, ["T/a[b]c/tail", "F/option/tail", "answer/answer/answer", "zero"])
    }

    func testExpandableDeclarationScopeAndAliasSignature() throws {
        let result = try messages(#"""
        \NewExpandableDocumentCommand\probe{O{old} m}{#1/#2}\let\saved\probe
        \ProvideExpandableDocumentCommand\probe{Q}{ignored}
        {\RenewExpandableDocumentCommand\probe{m}{local#1}\typeout{\saved[opt]{tail}}}
        \typeout{\probe{tail}}\DeclareExpandableDocumentCommand\probe{m}{new#1}\typeout{\saved{tail}}
        \ProvideExpandableDocumentCommand\provided{m}{provided#1}\typeout{\provided{X}}
        """#)
        XCTAssertEqual(result, ["localopt{tail}", "old/tail", "newold{tail}", "providedX"])
    }

    func testDocumentCommandsReadCustomDelimitersAndBooleans() throws {
        let result = try messages(#"""
        \NewExpandableDocumentCommand\probe{t! d() D<>{D} m}{\IfBooleanTF{#1}{T}{F}/\IfNoValueTF{#2}{N}{#2}/#3/#4}
        \typeout{\probe!(a(b)c)<x<y>z>{tail}}\typeout{\probe{tail}}
        \NewExpandableDocumentCommand\required{r()R<>{fallback}}{#1/#2}
        \typeout{\required(one(two))<three>}
        \NewExpandableDocumentCommand\same{d||m}{\IfNoValueTF{#1}{N}{#1}/#2}\typeout{\same|one|{two}}
        \NewDocumentCommand\robust{d()m}{\typeout{\IfNoValueTF{#1}{N}{#1}/#2}}\robust{(}
        """#)
        XCTAssertEqual(result, ["T/a(b)c/x<y>z/tail", "F/N/D/tail", "one(two)/three", "one/two", "N/("])
    }

    func testExpandableLongArgumentsAndLiteralDelimiterIdentity() throws {
        let result = try messages(#"""
        \NewExpandableDocumentCommand\probe{m +m}{\detokenize{#1}/\detokenize{#2}}
        \typeout{\probe{a}{b\par c}}
        \def\start{<}\def\stop{>}
        \NewExpandableDocumentCommand\delimited{d\start\stop m}{\IfNoValueTF{#1}{N}{#1}/#2}
        \typeout{\delimited\start A\start B\stop C\stop{D}}
        \let\another\start\typeout{\delimited{\another}}
        """#)
        XCTAssertEqual(result, ["a/b\\par c", "A<B>C/D", "N/<"])
    }

    func testInvalidExpandableSignaturesAndMissingRequiredArguments() {
        for (source, error) in [
            (#"\NewExpandableDocumentCommand\probe{s}{}"#, "must end"),
            (#"\NewExpandableDocumentCommand\probe{m o}{}"#, "must end"),
            (#"\NewExpandableDocumentCommand\probe{+m m}{}"#, "short argument"),
            (#"\NewExpandableDocumentCommand\probe{v}{}"#, "Unsupported"),
            (#"\NewExpandableDocumentCommand\probe{d{ab})m}{}"#, "one token"),
            (#"\NewExpandableDocumentCommand\probe{r()}{}\probe X"#, "Required"),
            (#"\NewExpandableDocumentCommand\probe{m}{}\probe{a\par b}"#, "Paragraph"),
            (#"\RenewExpandableDocumentCommand\missing{m}{}"#, "Undefined"),
            (#"\NewExpandableDocumentCommand\probe{}{}\NewExpandableDocumentCommand\probe{}{}"#, "already")
        ] {
            XCTAssertThrowsError(try messages(source)) {
                XCTAssertTrue(String(describing: $0).contains(error), "\(source) -- \($0)")
            }
        }
    }
}


extension DocumentCommandTests {
    func testExpandableCircularDefaultsReachTheKernelFixedPoint() throws {
        let result = try messages(#"""
        \NewExpandableDocumentCommand\cyclic{O{#2}O{#1}m}{\IfNoValueTF{#1}{missing}{#1}/\IfNoValueTF{#2}{missing}{#2}/#3}
        \typeout{\cyclic{tail}}
        \NewDocumentCommand\robust{O{#2}O{#1}}{\typeout{\IfNoValueTF{#1}{missing}{#1}/\IfNoValueTF{#2}{missing}{#2}}}
        \robust
        """#)
        XCTAssertEqual(result, ["missing/missing/tail", "missing/missing"])
    }
}
