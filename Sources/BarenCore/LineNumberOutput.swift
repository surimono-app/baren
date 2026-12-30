// TeX patterns adapted under LPPL-1.3c-or-later. See Notices/Line-number-output.md.
// Structural checks for the output protocol of lineno 5.4 (2025-01-29).
// Match the dispatch and the parts we lower, never a package or file name.
// Formatting, labels, counters and adjustments still run as TeX programs.
enum LineNumberOutput {
    static func adjustment(_ penalty: Int64) -> Bool { penalty == -11_111 || penalty == -11_112 }

    static func handles(_ penalty: Int64) -> Bool {
        adjustment(penalty) || (penalty > -188_000 && penalty <= -32_000)
    }

    static let dispatch = pattern(#"{\LineNoTest\if@tempswa\ifnum\outputpenalty=-\@Mllbcodepen\WriteLineNo\else\ifnum\outputpenalty=-\@Mppvacodepen\PassVadjustList\else\LineNoLaTeXOutput\fi\fi\else\MakeLineNo\fi}"#)
    static let test = pattern(#"\let\@@par\@@@par\ifnum\interlinepenalty<-\linenopenaltypar\advance\interlinepenalty-\linenopenalty\@LN@nobreaktrue\fi\@tempswatrue\ifnum\outputpenalty>-\linenopenaltypar\else\ifnum\outputpenalty>-188000\relax\@tempswafalse\fi\fi"#)
    static let delegate = pattern(#"\ifnum\holdinginserts=\thr@@\global\holdinginserts-\thr@@\unvbox\@cclv\ifnum\outputpenalty=\@M\else\penalty\outputpenalty\fi\else\if@twocolumn\let\@makecol\@LN@makecol\fi\the\@LN@output\ifnum\holdinginserts=-\thr@@\global\holdinginserts\thr@@\fi\fi"#)
    static let makeColumn = pattern(#"\@LN@orig@makecol\setbox\@outputbox\vbox{\boxmaxdepth\@maxdepth\protected@write\@auxout{}{\string\@LN@col{\if@firstcolumn1\else2\fi}}\box\@outputbox}"#)
    static let noBreak = pattern(#"\let\if@nobreak\iftrue"#)
    static let unpack = pattern(#"\unvbox\@cclv"#)
    static let measure = pattern(#"\@LN@maybe@normalLineNumber\boxmaxdepth\maxdimen\setbox\z@\vbox{\unvbox\@cclv}\@tempdima\dp\z@\unvbox\z@"#)

    private static func pattern(_ text: String) -> Result<[TeXSymbol], Error> {
        Result { try EngineJob.standardOutputFontSymbols(text) }
    }

    static func matches(_ tokens: [TeXToken]) throws -> Bool {
        guard tokens.dropFirst().first?.symbol == .control("LineNoTest") else { return false }
        return tokens.elementsEqual(try dispatch.get()) { $0.symbol == $1 && !$0.protected && !$0.frozenRelax }
    }
}

extension EngineJob {
    // The saved output register remains writable through \output. Recheck
    // its *contents* and the live tests even after a successful line pass.
    func validateLineNumberOutput(at source: SourcePoint) throws {
        func matches(_ name: String, _ pattern: Result<[TeXSymbol], Error>) throws -> Bool {
            try standardOutputMacroSymbols(getMeaning(controlToken(name))) == pattern.get()
        }
        func kernel(_ names: [String]) throws -> Bool {
            try names.allSatisfy { try hasKernelMeaning(controlToken($0), named: $0) }
        }
        guard state.lineNumberOutputAt == source, state.customOutputAt == nil,
              try LineNumberOutput.matches(state.tokenLists[Self.outputRegister] ?? []),
              case .tokenRegister(let index)? = getMeaning(controlToken("@LN@output")),
              index >= 0, let savedProgram = state.tokenLists[index],
              savedProgram.elementsEqual(try Self.formatOutputRoutine.get(), by: { $0.symbol == $1.symbol }),
              try matches("LineNoTest", LineNumberOutput.test),
              try matches("LineNoLaTeXOutput", LineNumberOutput.delegate),
              try matches("@LN@nobreaktrue", LineNumberOutput.noBreak),
              case .mathCharacterConstant(11_111)? = getMeaning(controlToken("@Mllbcodepen")),
              case .mathCharacterConstant(11_112)? = getMeaning(controlToken("@Mppvacodepen")),
              case .mathCharacterConstant(32_000)? = getMeaning(controlToken("linenopenaltypar")),
              case .countRegister(let count)? = getMeaning(controlToken("linenopenalty")),
              state.counts[count] == -100_000,
              try hasKernelMeaning(controlToken("@@@par"), named: "par"),
              sameMeaning(controlToken("if@twocolumn"), controlToken(inTwoColumns ? "iftrue" : "iffalse")),
              try kernel(["@tempswatrue", "@tempswafalse", "thr@@", "@cclv", "@M"]),
              ["ifnum", "else", "fi", "iftrue", "iffalse", "relax", "let", "outputpenalty",
               "advance", "interlinepenalty", "holdinginserts", "global", "penalty", "unvbox", "the"]
                .allSatisfy({ isOriginalPrimitive(controlToken($0)) }) else {
            throw fail("Modified line-number output dispatch or saved page routine is unsupported", at: source)
        }
        if inTwoColumns {
            guard try matches("@LN@makecol", LineNumberOutput.makeColumn),
                  sameMeaning(controlToken("@LN@orig@makecol"), controlToken("@makecol")),
                  try kernel(["@outputbox", "@maxdepth", "@auxout"]),
                  try !refs.writeEnabled || kernel(["protected@write"]),
                  ["setbox", "vbox", "boxmaxdepth", "string", "box"].allSatisfy({ isOriginalPrimitive(controlToken($0)) }),
                  state.tokenLists[Self.everyVBoxRegister]?.isEmpty != false else {
                throw fail("Modified two-column line-number output is unsupported", at: source)
            }
        }
    }

    // Keep the selected material in its original builder. The verified
    // prefix returns it verbatim, so run only the continuation that adds
    // to it. In particular no stand-in box or copy of its I/O is needed.
    func lineNumberProgram(_ program: [TeXToken], penalty: Int64, depth: Int64,
                           at source: SourcePoint) throws -> [TeXToken] {
        try validateLineNumberOutput(at: source)
        let action = penalty == -11_111 ? "WriteLineNo" : penalty == -11_112 ? "PassVadjustList" : "MakeLineNo"
        let adjusts = LineNumberOutput.adjustment(penalty)
        let prefix = try (adjusts ? LineNumberOutput.unpack : LineNumberOutput.measure).get()
        let meaning = getMeaning(controlToken(action))
        guard case .macro(let macro)? = meaning, let body = standardOutputMacroSymbols(meaning),
              body.starts(with: prefix), let position = program.firstIndex(where: { $0.symbol == .control(action) }),
              afterAssignmentToken == nil else {
            throw fail("Modified line-number column prefix is unsupported", at: source)
        }
        var continuation: [TeXToken] = []
        if !adjusts {
            guard primitiveName(controlToken("@LN@maybe@normalLineNumber")) == "relax",
                  try ["z@", "maxdimen", "@tempdima"].allSatisfy({ try hasKernelMeaning(controlToken($0), named: $0) }),
                  case .dimensionRegister(let zero)? = getMeaning(controlToken("z@")),
                  case .dimensionRegister(let maximum)? = getMeaning(controlToken("maxdimen")),
                  state.numberedDimensions[zero, default: 0] == 0,
                  state.numberedDimensions[maximum] == 1_073_741_823,
                  state.tokenLists[Self.everyVBoxRegister]?.isEmpty != false,
                  ["setbox", "box", "vbox", "boxmaxdepth", "dp"].allSatisfy({ isOriginalPrimitive(controlToken($0)) }) else {
                throw fail("Modified line-number depth measurement is unsupported", at: source)
            }
            // The measured depth is from the unboxed natural list. After
            // it is returned box zero and box 255 are both void locally.
            continuation = ["boxmaxdepth", "maxdimen", "setbox", "z@", "box", "@cclv", "@tempdima"].map { controlToken($0) }
            continuation += symbolList(String(depth) + "sp ", source)
        }
        continuation.append(contentsOf: macro.body.dropFirst(prefix.count))
        var result = program
        result.replaceSubrange(position...position, with: continuation)
        return result
    }

    // A custom tail may inspect or remove nodes it contributed itself.
    // Crossing into the still-owned page requires a full material transfer.
    func requireAccessibleVerticalTail() throws {
        if appendingToHeldColumn, verticalBoxLevels.count == 1, verticalBoxLevels[0].nodes.isEmpty {
            throw fail("Direct access to the held line-number column is unsupported")
        }
    }
}
