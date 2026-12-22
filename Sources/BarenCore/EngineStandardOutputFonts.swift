// LaTeX-derived patterns retain LPPL-1.3c-or-later; Japanese class patterns
// retain the jsclasses BSD-2-Clause terms. Indexed size patterns derived
// from amsclass.dtx retain LPPL-1.3c-or-later. See Notices/LaTeX-command-format.md.
// The page builder has already selected the physical header/footer fonts.
// Omit the original temporary NFSS work only when its current commands have
// a recognized meaning and still request those same fonts. Checked local
// spacing adjustments run through the scoped page reset.
// A class name or a snapshot of arbitrary class code is not such a proof.
struct StandardOutputFontSnapshot {
    let requestSP: Int64
    let face: BarenFontFace
    let defaults: [String: String]
    let spread: String
    let normalBaselineRegister: Int?
}

private struct StandardOutputSize {
    let requestSP: Int64?
    let baselineSP: Int64?
    let stock: Bool
    let japanese: Bool
    let usesJapaneseLengths: Bool

    init(requestSP: Int64?, baselineSP: Int64?, stock: Bool, japanese: Bool = false, usesJapaneseLengths: Bool = false) {
        self.requestSP = requestSP
        self.baselineSP = baselineSP
        self.stock = stock
        self.japanese = japanese
        self.usesJapaneseLengths = usesJapaneseLengths
    }
}

private struct StandardOutputFontTokens {
    let symbols: [TeXSymbol]
    var index = 0

    mutating func spaces() {
        while index < symbols.count, symbols[index].category == 10 { index += 1 }
    }

    mutating func take(_ expected: TeXSymbol) -> Bool {
        spaces()
        guard index < symbols.count, symbols[index] == expected else { return false }
        index += 1
        return true
    }

    mutating func argument() -> [TeXSymbol]? {
        spaces()
        guard index < symbols.count else { return nil }
        guard symbols[index] == .character("{", 1) else {
            let result = symbols[index]
            index += 1
            return [result]
        }
        index += 1
        let start = index
        while index < symbols.count, symbols[index] != .character("}", 2) {
            guard symbols[index].category != 1 else { return nil }
            index += 1
        }
        guard index < symbols.count else { return nil }
        let result = Array(symbols[start..<index])
        index += 1
        return result
    }

    mutating func bracedArgument() -> [TeXSymbol]? {
        guard index < symbols.count, symbols[index] == .character("{", 1) else { return nil }
        return argument()
    }

    // Restrict numbers to actual decimal tokens. Expanding a register name
    // or folding spaces before validation could hide an assignment or text.
    mutating func decimal() -> String? {
        spaces()
        var result = ""
        var point = false
        var digits = 0
        while index < symbols.count, case .character(let scalar, 12) = symbols[index] {
            if (48...57).contains(scalar.value) { digits += 1 }
            else if scalar == ".", !point { point = true }
            else { break }
            guard digits <= 20 else { return nil }
            result.unicodeScalars.append(scalar)
            index += 1
        }
        return digits > 0 ? result : nil
    }

    enum Unit { case point, zw, em }

    mutating func glueMeasure(unit: Unit) -> Bool {
        if take(.control("z@")) { return true }
        guard let amount = decimal(), let value = texDimension(amount + "pt") else { return false }
        if unit == .point { return take(.control("p@")) }
        // Keep the relative adjustment within one em. The two letters
        // must form one unit without embedded whitespace or active tokens.
        spaces()
        guard value <= 65536, index + 1 < symbols.count,
              symbols[index] == .character(unit == .zw ? "z" : "e", 11),
              symbols[index + 1] == .character(unit == .zw ? "w" : "m", 11) else { return false }
        index += 2
        return true
    }

    mutating func glue(_ name: String, unit: Unit = .point, assignment: Bool = false) -> Bool {
        guard take(.control(name)) else { return false }
        if assignment { _ = take(.character("=", 12)) }
        guard glueMeasure(unit: unit) else { return false }
        for part in ["@plus", "@minus"] where take(.control(part)) {
            guard glueMeasure(unit: unit) else { return false }
        }
        return true
    }

    mutating func keyword(_ word: String) -> Bool {
        spaces()
        var cursor = index
        for scalar in word.unicodeScalars {
            guard cursor < symbols.count, symbols[cursor] == .character(scalar, 11) else { return false }
            cursor += 1
        }
        index = cursor
        return true
    }

    private mutating func literalMeasure() -> Bool {
        guard let amount = decimal() else { return false }
        if keyword("pt") { return texDimension(amount + "pt") != nil }
        return keyword("mm") && texDimension(amount + "mm") != nil
    }

    mutating func literalGlue(_ name: String) -> Bool {
        guard take(.control(name)) else { return false }
        _ = take(.character("=", 12))
        guard literalMeasure() else { return false }
        for part in ["plus", "minus"] where keyword(part) {
            guard literalMeasure() else { return false }
        }
        return true
    }

    mutating func finished() -> Bool {
        spaces()
        return index == symbols.count
    }
}

extension RunningSloppyReset {
    // The live field interpreter still executes the assignments. Record
    // the values so a different reset cannot validate an already packed box.
    static func literalFuzz(_ symbols: [TeXSymbol]) -> Self? {
        var input = StandardOutputFontTokens(symbols: symbols)
        func threshold(_ name: String) -> Int? {
            guard input.take(.control(name)), let digits = input.decimal(),
                  let value = Int(digits), value <= 10_000 else { return nil }
            return value
        }
        func length(_ name: String) -> Int64? {
            guard input.take(.control(name)), let number = input.decimal(),
                  input.take(.control("p@")), let sp = texDimension(number + "pt"),
                  sp <= 1_073_741_823 else { return nil }
            return sp
        }
        guard let tolerance = threshold("tolerance"), let badness = threshold("hbadness"),
              let horizontal = length("hfuzz"), let vertical = length("vfuzz"),
              input.finished() else { return nil }
        return .fuzz(tolerance: tolerance, badness: badness, horizontalSP: horizontal, verticalSP: vertical)
    }
}

extension EngineJob {
    private static let standardOutputDefaultNames = [
        "encodingdefault", "familydefault", "seriesdefault", "shapedefault"
    ]

    // Tokenize trusted declarations independently of the document's catcodes.
    // Spaces inside numbers are not normalized: `1 0` is not the number 10.
    static func standardOutputFontSymbols(_ source: String) throws -> [TeXSymbol] {
        var categories = TeXCategories()
        categories["@"] = 11
        let reader = TeXReader(file: "<standard output font declaration>", text: source)
        var result: [TeXSymbol] = []
        while let token = try reader.next(categories: categories, endLineCharacter: -1) {
            result.append(token.symbol)
        }
        return result
    }

    private static let standardOutputSizePatterns: Result<[(symbols: [TeXSymbol], size: Int64, baseline: Int64)], Error> = Result {
        let declarations: [(String, String, String)] = [
            (#"\@setfontsize\normalsize\@xpt\@xiipt\abovedisplayskip 10\p@ \@plus2\p@ \@minus5\p@\abovedisplayshortskip \z@ \@plus3\p@\belowdisplayshortskip 6\p@ \@plus3\p@ \@minus3\p@\belowdisplayskip \abovedisplayskip\let\@listi\@listI"#, "10pt", "12pt"),
            (#"\@setfontsize\normalsize\@xipt{13.6}\abovedisplayskip 11\p@ \@plus3\p@ \@minus6\p@\abovedisplayshortskip \z@ \@plus3\p@\belowdisplayshortskip 6.5\p@ \@plus3.5\p@ \@minus3\p@\belowdisplayskip \abovedisplayskip\let\@listi\@listI"#, "10.95pt", "13.6pt"),
            // A 12pt preprint style copies the full display skip before
            // setting the two short skips. Match the complete token list.
            (#"\@setfontsize\normalsize\@xiipt{14pt}\abovedisplayskip 12\p@ \@plus3\p@ \@minus7\p@\belowdisplayskip\abovedisplayskip\abovedisplayshortskip\z@ plus3\p@\belowdisplayshortskip 6.5\p@ \@plus3.5\p@ \@minus3\p@\let\@listi\@listI"#, "12pt", "14pt"),
            (#"\@setfontsize\normalsize\@xiipt{14.5}\abovedisplayskip 12\p@ \@plus3\p@ \@minus7\p@\abovedisplayshortskip \z@ \@plus3\p@\belowdisplayshortskip 6.5\p@ \@plus3.5\p@ \@minus3\p@\belowdisplayskip \abovedisplayskip\let\@listi\@listI"#, "12pt", "14.5pt")
        ]
        return try declarations.map { (try standardOutputFontSymbols($0.0), texDimension($0.1)!, texDimension($0.2)!) }
    }

    private static let standardOutputSizeUpdate: Result<[TeXSymbol], Error> = Result {
        try standardOutputFontSymbols(#"\baselineskip\f@baselineskip\relax\baselineskip\f@linespread\baselineskip\normalbaselineskip\baselineskip\setbox\strutbox\hbox{\vrule\@height.7\baselineskip\@depth.3\baselineskip\@width\z@}\let\size@update\relax"#)
    }

    // Parse only our fixed declarations in a separate, primitive-only job.
    // This preserves macro flags, argument delimiters and source newlines;
    // no document macro is expanded to decide whether it can be omitted.
    private static let japaneseOutputFontPatterns: Result<TeXDefinitions, Error> = Result {
        try JobDeadline.initializeShared(makeJapaneseOutputFontPatterns)
    }

    private static func makeJapaneseOutputFontPatterns() throws -> TeXDefinitions {
        let parser = EngineJob(project: try ProjectInputs(files: [:]))
        parser.state.categories["@"] = 11
        let declarations = #"""
        \long\def\baren@japanese@normalsize{%
          \ifnarrowbaselines
            \jsc@setfontsize\normalsize\@xpt\@xiipt
          \else
            \jsc@setfontsize\normalsize\@xpt{\n@baseline}%
          \fi
          \abovedisplayskip 11\jsc@mpt \@plus3\jsc@mpt \@minus4\jsc@mpt
          \abovedisplayshortskip \z@ \@plus3\jsc@mpt
          \belowdisplayskip 9\jsc@mpt \@plus3\jsc@mpt \@minus4\jsc@mpt
          \belowdisplayshortskip \belowdisplayskip
          \let\@listi\@listI}
        \def\baren@japanese@setfontsize#1#2#3{%
          \ifx\protect\@typeset@protect
            \let\@currsize#1%
          \fi
          \fontsize{#2}{#3}\selectfont
          \ifdim\parindent>\z@
            \if@english
              \parindent=1em
            \else
              \parindent=1zw
            \fi
          \fi
          \kanjiskip=0zw plus .1zw minus .01zw
          \ifdim\xkanjiskip>\z@
            \if@slide \xkanjiskip=0.1em \else
              \xkanjiskip=0.25em plus 0.15em minus 0.06em
            \fi
          \fi
        }
        \def\baren@japanese@sizewrapper#1#2#3{%
          \@setfontsize#1{#2\jsc@mpt}{#3\jsc@mpt}}
        \def\get@external@font{%
          \jsc@preadjust@extract@font
          \jsc@get@external@font}
        \def\jsc@preadjust@extract@font{%
          \let\jsc@req@size\f@size
          \dimen@\f@size\p@ \jsc@invscale\dimen@\jsc@magscale
          \advance\dimen@.005pt\relax \jsc@fstrunc\dimen@
          \let\jsc@ref@size\jsc@tmpa
          \let\f@size\jsc@ref@size}
        \def\jsc@fstrunc#1{%
          \edef\jsc@tmpa{\strip@pt#1}%
          \expandafter\jsc@fstrunc@a\jsc@tmpa.****\@nil}
        \def\jsc@fstrunc@a#1.#2#3#4#5#6\@nil{%
          \if#5*\else
            \edef\jsc@tmpa{#1%
            \ifnum#2#3>\z@ .#2\ifnum#3>\z@ #3\fi\fi}%
          \fi}
        \def\jsc@invscale#1#2{%
          \begingroup \@tempdima=#1\relax \@tempdimb#2\p@\relax
            \@tempcnta\@tempdima \multiply\@tempcnta\@cclvi
            \divide\@tempcnta\@tempdimb \multiply\@tempcnta\@cclvi
            \@tempcntb\p@ \divide\@tempcntb\@tempdimb
            \advance\@tempcnta-\@tempcntb \advance\@tempcnta-\tw@
            \@tempdimb\@tempcnta\@ne
            \advance\@tempcnta\@tempcntb \advance\@tempcnta\@tempcntb
            \advance\@tempcnta\jsc@csta \@tempdimc\@tempcnta\@ne
            \@whiledim\@tempdimb<\@tempdimc\do{%
              \@tempcntb\@tempdimb \advance\@tempcntb\@tempdimc
              \advance\@tempcntb\@ne \divide\@tempcntb\tw@
              \ifdim #2\@tempcntb>\@tempdima
                \advance\@tempcntb\m@ne \@tempdimc=\@tempcntb\@ne
              \else \@tempdimb=\@tempcntb\@ne \fi}%
            \xdef\jsc@gtmpa{\the\@tempdimb}%
          \endgroup #1=\jsc@gtmpa\relax}
        \def\execute@size@function#1{%
          \let\jsc@cref@size\f@size
          \let\f@size\jsc@req@size
          \csname s@fct@#1\endcsname}
        \def\gen@sfcnt{%
          \edef\mandatory@arg{\mandatory@arg\jsc@cref@size}%
          \empty@sfcnt}
        \def\genb@sfcnt{%
          \edef\mandatory@arg{%
            \mandatory@arg\expandafter\genb@x\jsc@cref@size..\@@}%
          \empty@sfcnt}
        """#
        parser.frames.append(TeXFrame(TeXReader(file: "<Japanese output font declarations>", text: declarations), restoreAt: nil))
        while let token = try parser.raw() {
            if try !parser.expandOne(token) { try parser.execute(token) }
        }
        return parser.state.definitions
    }

    func standardOutputMacroBody(_ meaning: TeXMeaning?) -> TeXMacroBody? {
        guard case .macro(let macro)? = meaning,
              macro.prefix.isEmpty, macro.delimiters.isEmpty, macro.optionalFirst == nil,
              macro.documentArguments == nil, !macro.isOuter,
              macro.body.count <= 512,
              macro.body.allSatisfy({ !$0.protected && !$0.frozenRelax }) else { return nil }
        return macro.body
    }

    func standardOutputMacroSymbols(_ meaning: TeXMeaning?) -> [TeXSymbol]? {
        standardOutputMacroBody(meaning)?.map(\.symbol)
    }

    // This is a bounded inspection, not TeX expansion. Only parameter-free
    // macros and literal characters can contribute, so no assignment, hook,
    // csname creation, conditional, register read or I/O can run here.
    func standardOutputFontLiteral(_ name: String, numeric: Bool = false) -> String? {
        var budget = 1024
        func literal(_ symbol: TeXSymbol, ancestors: Set<TeXSymbol>) -> String? {
            budget -= 1
            guard budget >= 0, ancestors.count < 32 else { return nil }
            if case .character(let scalar, let category) = symbol {
                guard scalar.value < 128, [10, 11, 12].contains(category) else { return nil }
                if numeric {
                    if "0123456789+-.,".unicodeScalars.contains(scalar) {
                        guard category == 12 else { return nil }
                    } else if scalar == " " {
                        guard category == 10 else { return nil }
                    } else {
                        guard (category == 11 || category == 12),
                              (65...90).contains(scalar.value) || (97...122).contains(scalar.value) else { return nil }
                    }
                }
                return String(scalar)
            }
            guard !ancestors.contains(symbol),
                  case .macro(let macro)? = getMeaning(TeXToken(symbol: symbol, point: point)),
                  !macro.isProtected,
                  let body = standardOutputMacroSymbols(.macro(macro)) else { return nil }
            var result = ""
            for token in body {
                guard let text = literal(token, ancestors: ancestors.union([symbol])) else { return nil }
                result += text
                guard result.utf8.count <= 128 else { return nil }
            }
            return result
        }
        return literal(.control(name), ancestors: [])
    }

    func snapshotStandardOutputFont(face: BarenFontFace) {
        var defaults: [String: String] = [:]
        for name in Self.standardOutputDefaultNames {
            guard let value = standardOutputFontLiteral(name) else { standardOutputFontSnapshot = nil; return }
            defaults[name] = value
        }
        guard let spread = standardOutputFontLiteral("baselinestretch", numeric: true) else { standardOutputFontSnapshot = nil; return }
        let baselineRegister: Int?
        if case .skipRegister(let index)? = getMeaning(controlToken("normalbaselineskip")) {
            baselineRegister = index
        } else { baselineRegister = nil }
        standardOutputFontSnapshot = StandardOutputFontSnapshot(
            requestSP: state.font.selectedRequestSP ?? state.font.sizeSP, face: face, defaults: defaults, spread: spread,
            normalBaselineRegister: baselineRegister)
    }

    private func standardOutputSizeArgument(_ symbols: [TeXSymbol]) throws -> Int64? {
        if symbols.count == 1, case .control(let name) = symbols[0],
           ["@vpt", "@vipt", "@viipt", "@viiipt", "@ixpt", "@xpt", "@xipt", "@xiipt",
            "@xivpt", "@xviipt", "@xxpt", "@xxvpt"].contains(name) {
            guard try hasKernelMeaning(controlToken(name), named: name),
                  let value = standardOutputFontLiteral(name, numeric: true) else { return nil }
            return texDimension(value + "pt")
        }
        return standardOutputLiteralDimension(symbols)
    }

    private func standardOutputLiteralDimension(_ symbols: [TeXSymbol]) -> Int64? {
        var characters: [Unicode.Scalar] = []
        for symbol in symbols {
            guard case .character(let scalar, let category) = symbol, scalar.value < 128 else { return nil }
            if scalar == " " { guard category == 10 else { return nil } }
            else if "0123456789+-.,".unicodeScalars.contains(scalar) { guard category == 12 else { return nil } }
            else { guard category == 11 || category == 12 else { return nil } }
            characters.append(scalar)
        }
        guard characters.count <= 64 else { return nil }
        var index = 0
        while index < characters.count, characters[index] == " " { index += 1 }
        let start = index
        if index < characters.count, characters[index] == "+" || characters[index] == "-" { index += 1 }
        var digits = 0
        while index < characters.count, (48...57).contains(characters[index].value) { index += 1; digits += 1 }
        if index < characters.count, characters[index] == "." || characters[index] == "," {
            index += 1
            while index < characters.count, (48...57).contains(characters[index].value) { index += 1; digits += 1 }
        }
        guard digits > 0 else { return nil }
        let end = index
        while index < characters.count, characters[index] == " " { index += 1 }
        // Only literal units can reach the same fixed-point conversion as
        // the live NFSS size reader. Omitted units still mean points.
        var unit = "pt"
        if index < characters.count {
            guard index + 1 < characters.count else { return nil }
            unit = String(String.UnicodeScalarView(characters[index...index + 1]))
            index += 2
            while index < characters.count, characters[index] == " " { index += 1 }
        }
        guard index == characters.count else { return nil }
        return texDimension(String(String.UnicodeScalarView(characters[start..<end])) + unit)
    }

    // Recognize the indexed size selector and local spacing assignments
    // separately from the live size table. Never execute class code to
    // decide whether those temporary assignments can be elided.
    private static let indexedOutputPatterns: Result<TeXDefinitions, Error> = Result {
        try JobDeadline.initializeShared(makeIndexedOutputPatterns)
    }

    private static func makeIndexedOutputPatterns() throws -> TeXDefinitions {
        let parser = EngineJob(project: try ProjectInputs(files: [:]))
        parser.state.categories["@"] = 11
        let patterns = #"""
        \def\normalsize{\@xsetfontsize\normalsize 6\@adjustvertspacing\let\@listi\@listI}
        \def\@xsetfontsize#1#2{%
          \chardef\@currsizeindex#2\relax
          \edef\@tempa{\@nx\@setfontsize\@nx#1%
            \@xp\ifcase\@xp\@currsizeindex\@typesizes\else{99}{99}\fi}%
          \@tempa}
        \def\@adjustvertspacing{%
          \bigskipamount.7\baselineskip plus.7\baselineskip
          \medskipamount\bigskipamount\divide\medskipamount\tw@
          \smallskipamount\medskipamount\divide\smallskipamount\tw@
          \abovedisplayskip\medskipamount
          \belowdisplayskip\abovedisplayskip
          \abovedisplayshortskip\abovedisplayskip
          \advance\abovedisplayshortskip-1\abovedisplayskip
          \belowdisplayshortskip\abovedisplayshortskip
          \advance\belowdisplayshortskip 1\smallskipamount
          \jot\baselineskip\divide\jot 4 \relax}
        """#
        parser.frames.append(TeXFrame(TeXReader(file: "<indexed output size>", text: patterns), restoreAt: nil))
        while let token = try parser.raw() {
            if try !parser.expandOne(token) { try parser.execute(token) }
        }
        return parser.state.definitions
    }

    private func indexedOutputSize(_ symbols: [TeXSymbol], slot selected: Int = 6) throws -> StandardOutputSize? {
        let patterns = try Self.indexedOutputPatterns.get()
        guard symbols == standardOutputMacroSymbols(patterns[.control("normalsize")]),
              state.globalDefinitions == 0, assignmentPrefixes.isEmpty,
              afterAssignmentToken == nil,
              sameMeaning(controlToken("@nx"), controlToken("noexpand")),
              sameMeaning(controlToken("@xp"), controlToken("expandafter")),
              case .characterConstant(2)? = getMeaning(controlToken("tw@")),
              case .skipRegister(24)? = getMeaning(controlToken("smallskipamount")),
              case .skipRegister(25)? = getMeaning(controlToken("medskipamount")),
              case .skipRegister(26)? = getMeaning(controlToken("bigskipamount")),
              case .dimensionRegister(53)? = getMeaning(controlToken("jot")),
              case .macro(let choices)? = getMeaning(controlToken("@typesizes")), !choices.isProtected,
              let table = standardOutputMacroSymbols(.macro(choices)) else { return nil }
        for name in ["@xsetfontsize", "@adjustvertspacing"] {
            let token = controlToken(name)
            guard let expected = patterns[token.symbol],
                  sameMeaning(getMeaning(token), expected, leftSymbol: token.symbol, rightSymbol: token.symbol) else {
                return nil
            }
        }
        for name in ["noexpand", "chardef", "ifcase", "or", "advance", "divide", "abovedisplayskip",
                     "belowdisplayskip", "abovedisplayshortskip", "belowdisplayshortskip"] {
            guard isOriginalPrimitive(controlToken(name)) else { return nil }
        }

        // Check even the skipped branches: a conditional hidden in one
        // of them would change which \or terminates TeX's skip scan.
        var tokens = StandardOutputFontTokens(symbols: table)
        var result: StandardOutputSize?
        for slot in 1...11 {
            guard tokens.take(.control("or")),
                  let sizeTokens = tokens.bracedArgument(), let baselineTokens = tokens.bracedArgument(),
                  let size = try standardOutputSizeArgument(sizeTokens),
                  let baseline = try standardOutputSizeArgument(baselineTokens),
                  (1...(32 * 65536)).contains(size), (1...(40 * 65536)).contains(baseline) else { return nil }
            if slot == selected { result = StandardOutputSize(requestSP: size, baselineSP: baseline, stock: false) }
        }
        return tokens.finished() ? result : nil
    }

    func indexedFolioSize() throws -> Int64? {
        guard standardOutputMacroSymbols(getMeaning(controlToken("scriptsize"))) == [.control("SMALL")],
              standardOutputMacroSymbols(getMeaning(controlToken("SMALL"))) == [.control("protect"), .control("SMALL ")],
              standardOutputMacroSymbols(getMeaning(controlToken("SMALL "))) ==
                [.control("@xsetfontsize"), .control("SMALL"), .character("3", 12)],
              let normal = standardOutputMacroSymbols(getMeaning(controlToken("normalsize"))) else { return nil }
        return try indexedOutputSize(normal, slot: 3)?.requestSP
    }

    // Some Japanese classes use a scaled length register for the type
    // and a physical Q or H measurement for the leading. Verify the whole
    // size command including its glue assignments, then check the computed
    // request against the actual face selected at document entry.
    private func japaneseLength(_ symbols: [TeXSymbol]) -> Int64? {
        if let size = standardOutputLiteralDimension(symbols) { return size }
        var input = StandardOutputFontTokens(symbols: symbols)
        guard let factor = input.decimal() else { return nil }
        input.spaces()
        guard input.index + 1 == symbols.count, let unit = symbols.last else { return nil }
        switch unit {
        case .character("Q", 11), .character("H", 11):
            return texDimension(factor + unit.notation, japaneseUnits: true)
        case .control(let name):
            guard case .dimensionRegister(let index)? = getMeaning(controlToken(name)),
                  index > 140, index <= state.counts[11, default: 0], Self.formatDimensions[index] == nil,
                  let length = state.numberedDimensions[index], (1...1_073_741_823).contains(length),
                  let multiplier = texDimension(factor + "pt") else { return nil }
            return length * multiplier / 65536
        default: return nil
        }
    }

    // A horizontal class can keep the body size in a dimension register
    // and express the leading as a multiple of a full-width Japanese glyph.
    // Only inspect a bounded, literal expression. In particular we must not
    // run arbitrary code to check the output routine.
    private func relativeOutputSize(_ symbols: [TeXSymbol]) throws -> StandardOutputSize? {
        var input = StandardOutputFontTokens(symbols: symbols)
        guard input.take(.control("@setfontsize")), input.argument() == [.control("normalsize")],
              let request = input.bracedArgument(), request.count == 1, case .control(let unit) = request[0],
              case .dimensionRegister(let index)? = getMeaning(controlToken(unit)),
              try isAllocatedOutputDimension(index),
              let size = state.numberedDimensions[index], (1..<(2048 * 65536)).contains(size),
              let leading = input.bracedArgument(), leading.count == 3, leading[0] == .control("dimexpr"),
              case .control(let name) = leading[1], leading[2] == .control("relax"),
              isOriginalPrimitive(controlToken("dimexpr")), isOriginalPrimitive(controlToken("relax")),
              case .macro(let macro)? = getMeaning(controlToken(name)), !macro.isProtected,
              macro.parameterMarkers.isEmpty, let body = standardOutputMacroSymbols(.macro(macro)) else { return nil }
        var length = StandardOutputFontTokens(symbols: body)
        guard let factor = length.decimal(), length.keyword("zw"),
              length.take(.character("/", 12)), let text = length.decimal(), length.finished(),
              let divisor = Int64(text), (1...2_147_483_647).contains(divisor),
              let font = state.japaneseHorizontalFont else { return nil }
        let width = try font.metrics().dimensions(of: 0, at: font.sizeSP).widthSP
        let scaled = try internalUnit(factor, size: width)
        let baseline = try roundedQuotient(scaled, by: divisor)
        guard (1...1_073_741_823).contains(baseline) else { return nil }

        func measure() throws -> Bool {
            if input.take(.control("z@")) { return true }
            guard let amount = input.decimal(), input.take(.control(unit)) else { return false }
            return try (0...1_073_741_823).contains(internalUnit(amount, size: size))
        }
        func skip(_ command: String) throws -> Bool {
            guard input.take(.control(command)), try measure() else { return false }
            for part in ["@plus", "@minus"] where input.take(.control(part)) {
                guard try measure() else { return false }
            }
            return true
        }
        guard try skip("abovedisplayskip"), try skip("abovedisplayshortskip"), try skip("belowdisplayskip"),
              input.take(.control("belowdisplayshortskip")), input.take(.control("belowdisplayskip")),
              input.take(.control("let")), input.take(.control("@listi")), input.take(.control("@listI")),
              input.finished() else { return nil }
        return StandardOutputSize(requestSP: size, baselineSP: baseline, stock: true, usesJapaneseLengths: true)
    }

    private func japaneseLengthSize(_ symbols: [TeXSymbol]) throws -> StandardOutputSize? {
        var input = StandardOutputFontTokens(symbols: symbols)
        guard input.take(.control("@setfontsize")), input.argument() == [.control("normalsize")],
              let request = input.argument(), let baseline = input.bracedArgument(),
              let size = try japaneseLength(request) ?? standardOutputSizeArgument(request), size > 0, size < 2048 * 65536,
              let leading = japaneseLength(baseline), (1...1_073_741_823).contains(leading),
              isOriginalPrimitive(controlToken("kanjiskip")),
              input.glue("kanjiskip", unit: .zw), input.glue("abovedisplayskip"),
              input.glue("abovedisplayshortskip"), input.glue("belowdisplayshortskip"),
              input.take(.control("belowdisplayskip")), input.take(.control("abovedisplayskip")),
              input.take(.control("let")), input.take(.control("@listi")), input.take(.control("@listI")),
              input.finished() else { return nil }
        return StandardOutputSize(requestSP: size, baselineSP: leading, stock: true, usesJapaneseLengths: true)
    }

    // A size selector may extend the ordinary NFSS call by assigning
    // both pTeX spacing glues. Match the whole declaration and its argument
    // signature. No tokens after the glue values may run unobserved.
    private func hasJapaneseSpacingSelector() throws -> Bool {
        guard case .macro(let macro)? = getMeaning(controlToken("@setfontsize")),
              macro.prefix.isEmpty, macro.delimiters.count == 3, macro.delimiters.allSatisfy(\.isEmpty),
              macro.optionalFirst == nil, macro.documentArguments == nil, macro.parameterMarkers.isEmpty,
              !macro.isLong, !macro.isProtected, !macro.isOuter, macro.body.count <= 256,
              macro.body.allSatisfy({ !$0.protected && !$0.frozenRelax }),
              isOriginalPrimitive(controlToken("kanjiskip")), isOriginalPrimitive(controlToken("xkanjiskip"))
        else { return false }
        let prefix = try Self.standardOutputFontSymbols(
            #"\@nomath#1\ifx\protect\@typeset@protect\let\@currsize#1\fi\fontsize{#2}{#3}\selectfont"#)
        let symbols = macro.body.map(\.symbol)
        let compact = try Self.standardOutputFontSymbols(
            #"\ifx\protect\@typeset@protect\let\@currsize#1\fi\fontsize{#2}{#3}\selectfont"#)
        if symbols == compact { return true }
        guard symbols.starts(with: prefix) else { return false }
        var input = StandardOutputFontTokens(symbols: symbols, index: prefix.count)
        return input.glue("kanjiskip", unit: .zw, assignment: true)
            && input.glue("xkanjiskip", unit: .em, assignment: true) && input.finished()
    }

    // A class can choose its normal font and baseline from the live
    // column mode. Validate *both* arms, including nested switches in
    // skipped text. TeX still inspects conditional meanings in those arms.
    private func columnOutputSize(_ symbols: [TeXSymbol]) throws -> StandardOutputSize? {
        guard symbols.first == .control("if@twocolumn"),
              isOriginalPrimitive(controlToken("else")), isOriginalPrimitive(controlToken("fi")),
              isOriginalPrimitive(controlToken("let")) else { return nil }
        var input = StandardOutputFontTokens(symbols: symbols)
        func branch(_ depth: Int) throws -> StandardOutputSize? {
            if input.take(.control("@setfontsize")) {
                guard input.argument() == [.control("normalsize")],
                      let request = input.argument(), let leading = input.argument(),
                      let size = try standardOutputSizeArgument(request),
                      let baseline = try standardOutputSizeArgument(leading),
                      size > 0, size < 2048 * 65536, baseline > 0 else { return nil }
                return StandardOutputSize(requestSP: size, baselineSP: baseline, stock: true)
            }
            guard depth < 2, input.index < symbols.count,
                  case .control(let name) = symbols[input.index],
                  let selected = standardOutputBoolean(name) else { return nil }
            input.index += 1
            guard let yes = try branch(depth + 1), input.take(.control("else")),
                  let no = try branch(depth + 1), input.take(.control("fi")) else { return nil }
            return selected ? yes : no
        }
        guard let size = try branch(0),
              input.literalGlue("abovedisplayskip"), input.literalGlue("belowdisplayskip"),
              input.literalGlue("abovedisplayshortskip"), input.literalGlue("belowdisplayshortskip"),
              input.take(.control("let")), input.take(.control("@listi")),
              input.take(.control("@listI")), input.finished() else { return nil }
        return size
    }

    private func recognizedStandardOutputSize(_ symbols: [TeXSymbol]) throws -> StandardOutputSize? {
        var tokens = StandardOutputFontTokens(symbols: symbols)
        if tokens.finished() { return StandardOutputSize(requestSP: nil, baselineSP: nil, stock: false) }
        for pattern in try Self.standardOutputSizePatterns.get() where symbols == pattern.symbols {
            return StandardOutputSize(requestSP: pattern.size, baselineSP: pattern.baseline, stock: true)
        }
        if symbols.first == .control("if@twocolumn") { return try columnOutputSize(symbols) }
        if symbols.first == .control("@xsetfontsize") {
            guard let size = try indexedOutputSize(symbols) else { return nil }
            standardOutputPageContext?.usesIndexedSize = true
            return size
        }
        if engineProfile.isJapanese,
           let expected = try Self.japaneseOutputFontPatterns.get()[.control("baren@japanese@normalsize")],
           symbols == standardOutputMacroSymbols(expected) {
            return try recognizedJapaneseOutputSize()
        }
        if engineProfile.isJapanese {
            if let size = try japaneseLengthSize(symbols) { return size }
            if let size = try relativeOutputSize(symbols) { return size }
        }
        tokens = StandardOutputFontTokens(symbols: symbols)
        let legacy = tokens.take(.control("@setsize"))
        if legacy { try requireStandardOutputFontControl("@setsize") }
        let setsCurrentSize = legacy || tokens.take(.control("@setfontsize"))
        if setsCurrentSize {
            guard tokens.argument() == [.control("normalsize")] else { return nil }
        } else {
            guard tokens.take(.control("fontsize")) else { return nil }
        }
        // The kernel's \@setsize#1#2#3#4 passes #4 and #2 to \@setfontsize.
        // Consume the old font selector (#3) as one unexpanded argument.
        guard let first = tokens.argument() else { return nil }
        if legacy {
            // The unused argument still passes through a non-long macro scan.
            guard let selector = tokens.argument(), !selector.contains(.control("par")) else { return nil }
            for symbol in selector {
                if case .macro(let macro)? = state.definitions[symbol], macro.isOuter { return nil }
            }
        }
        guard let last = tokens.argument(),
              let size = try standardOutputSizeArgument(legacy ? last : first),
              let baseline = try standardOutputSizeArgument(legacy ? first : last),
              size > 0, size < 2048 * 65536,
              (-1_073_741_823...1_073_741_823).contains(baseline) else { return nil }
        if !setsCurrentSize, !tokens.take(.control("selectfont")) { return nil }
        if setsCurrentSize, !legacy, !tokens.finished() {
            // Some classes replace normalsize without resetting list
            // parameters. The display skips are local to the output vbox.
            // Validate their complete syntax and the live unit bindings
            // before omitting those otherwise unobservable assignments.
            guard tokens.glue("abovedisplayskip"), tokens.glue("abovedisplayshortskip") else { return nil }
            if tokens.take(.control("belowdisplayskip")) {
                guard tokens.take(.control("abovedisplayskip")), tokens.glue("belowdisplayshortskip") else { return nil }
            } else {
                guard tokens.glue("belowdisplayshortskip"), tokens.take(.control("belowdisplayskip")),
                      tokens.take(.control("abovedisplayskip")), tokens.take(.control("let")),
                      tokens.take(.control("@listi")), tokens.take(.control("@listI")),
                      isOriginalPrimitive(controlToken("let")) else { return nil }
            }
            guard tokens.finished() else { return nil }
            return StandardOutputSize(requestSP: size, baselineSP: baseline, stock: true)
        }
        guard tokens.finished() else { return nil }
        return StandardOutputSize(requestSP: size, baselineSP: baseline, stock: false)
    }

    private func standardOutputBoolean(_ name: String) -> Bool? {
        let token = controlToken(name)
        if sameMeaning(getMeaning(token), nil, leftSymbol: token.symbol, rightSymbol: .control("iftrue")) { return true }
        if sameMeaning(getMeaning(token), nil, leftSymbol: token.symbol, rightSymbol: .control("iffalse")) { return false }
        return nil
    }

    private func recognizedJapaneseOutputSize() throws -> StandardOutputSize? {
        let patterns = try Self.japaneseOutputFontPatterns.get()
        for (name, pattern) in [("@setfontsize", "baren@japanese@setfontsize"),
                                ("jsc@setfontsize", "baren@japanese@sizewrapper")] {
            let token = controlToken(name)
            guard isDefined(token.symbol),
                  sameMeaning(getMeaning(token), patterns[.control(pattern)],
                              leftSymbol: token.symbol, rightSymbol: .control(pattern)) else { return nil }
        }
        guard let narrow = standardOutputBoolean("ifnarrowbaselines"),
              standardOutputBoolean("if@english") != nil, standardOutputBoolean("if@slide") != nil,
              case .dimensionRegister(let index)? = getMeaning(controlToken("jsc@mpt")),
              Self.formatDimensions[index] == nil else { return nil }
        let unit = state.numberedDimensions[index, default: 0]
        guard unit > 0, unit < 2048 * 65536 / 10 else { return nil }
        for name in ["@xpt", "@xiipt", "@plus", "@minus"] { try requireStandardOutputFontControl(name) }
        guard ["ifdim", "parindent", "kanjiskip", "xkanjiskip", "abovedisplayskip", "abovedisplayshortskip",
               "belowdisplayshortskip", "belowdisplayskip"].allSatisfy({ isOriginalPrimitive(controlToken($0)) }) else { return nil }
        let baseline: Int64
        if narrow { baseline = 12 * 65536 }
        else {
            guard let value = standardOutputFontLiteral("n@baseline", numeric: true),
                  let parsed = texDimension(value + "pt"), (0...1_073_741_823).contains(parsed) else { return nil }
            baseline = parsed
        }
        let scaledBaseline = baseline * unit / 65536
        guard scaledBaseline <= 1_073_741_823 else { return nil }
        return StandardOutputSize(requestSP: 10 * unit, baselineSP: scaledBaseline, stock: false, japanese: true)
    }

    private func currentStandardOutputSize() throws -> StandardOutputSize {
        let token = controlToken("normalsize")
        let current = getMeaning(token)
        let hidden = getMeaning(controlToken("normalsize "))
        if case .undefined? = current { throw fail("An undefined normalsize during standard page output is unsupported") }
        // The compact native profile has no normalsize command. Its existing
        // fallback, and an explicitly empty class command, do no size work.
        if current == nil, hidden == nil { return StandardOutputSize(requestSP: nil, baselineSP: nil, stock: false) }
        guard var body = standardOutputMacroSymbols(current) else {
            throw fail("A redefined normalsize during standard page output is unsupported")
        }
        if body == [.control("protect"), .control("normalsize ")] {
            guard let implementation = standardOutputMacroSymbols(hidden) else {
                throw fail("A redefined normalsize during standard page output is unsupported")
            }
            body = implementation
        } else if hidden != nil {
            // An installed hidden implementation must itself be recognized;
            // do not bless a class-time replacement by saving it as baseline.
            guard let implementation = standardOutputMacroSymbols(hidden),
                  try recognizedStandardOutputSize(implementation) != nil else {
                throw fail("A redefined normalsize during standard page output is unsupported")
            }
        }
        guard let result = try recognizedStandardOutputSize(body) else {
            throw fail("A redefined normalsize during standard page output is unsupported")
        }
        return result
    }

    // The local reset executes this callback, including its conditionals.
    // Recognize literal, nonpainting adjustments only. Inspect nested length
    // macros without executing them, and check live branch helpers as well.
    private func isOutputSpacingCallback(_ symbol: TeXSymbol) throws -> Bool {
        guard case .control(let name) = symbol, case .macro(let macro)? = getMeaning(controlToken(name)),
              !macro.isProtected, macro.parameterMarkers.isEmpty,
              macro.body.allSatisfy({ !$0.alignmentEnd }),
              let body = standardOutputMacroSymbols(.macro(macro)) else { return false }
        var input = StandardOutputFontTokens(symbols: body)
        func length(glue: Bool) throws -> String? {
            input.spaces()
            guard input.index < body.count, case .control(let register) = body[input.index],
                  let text = standardOutputFontLiteral(register, numeric: true) else { return nil }
            input.index += 1
            if !glue && text.isEmpty { return register }
            var value = StandardOutputFontTokens(symbols: try Self.standardOutputFontSymbols(text))
            func measure() -> Bool {
                guard let n = value.decimal(), let size = texDimension(n + "pt") else { return false }
                return value.keyword("pt") || (size <= 16 * 65536 && value.keyword("zw"))
            }
            guard measure() else { return nil }
            if glue {
                for part in ["plus", "minus"] where value.keyword(part) {
                    guard measure() else { return nil }
                }
            }
            return value.finished() ? register : nil
        }
        let positiveIndent = try Self.standardOutputFontSymbols(#"\parindent>0pt"#)
        if input.take(.control("tl_if_empty:VF")) {
            guard let indent = try length(glue: false), input.take(.character("{", 1)),
                  input.take(.control("dim_compare:nT")), input.bracedArgument() == positiveIndent,
                  input.take(.character("{", 1)), input.take(.control("setlength")),
                  input.bracedArgument() == [.control("parindent")],
                  input.bracedArgument() == [.control(indent)],
                  input.take(.character("}", 2)), input.take(.character("}", 2)) else { return false }
            for command in ["tl_if_empty:VF", "exp_args:NV", "tl_if_empty:nF", "tl_if_empty:nTF",
                            "dim_compare:nT", "dim_compare:nTF", "setlength", "parindent",
                            "if", "else", "relax", "detokenize", "@firstoftwo", "@secondoftwo"] {
                try requireStandardOutputFontControl(command)
            }
        }
        guard input.take(.control("kanjiskip")), input.take(.character("=", 12)),
              try length(glue: true) != nil, input.take(.control("ifdim")),
              input.take(.control("xkanjiskip")), input.take(.character(">", 12)), input.decimal() == "0",
              input.keyword("pt"), input.take(.control("xkanjiskip")), input.take(.character("=", 12)),
              try length(glue: true) != nil, input.take(.control("fi")), input.finished() else { return false }
        return ["expandafter", "def", "kanjiskip", "xkanjiskip", "ifdim", "fi"].allSatisfy {
            isOriginalPrimitive(controlToken($0))
        }
    }

    // A font selector can append a token-list callback to the ordinary
    // size update. Preserve the complete kernel body and argument scanner.
    // Only a zero-argument tail is eligible for a live, scoped reset.
    private func outputSizeCallback() throws -> TeXSymbol? {
        let command = controlToken("set@fontsize")
        guard case .macro(var live)? = getMeaning(command),
              case .macro(let normal)? = try Self.kernelControlMeaning("set@fontsize"),
              live.body.count == normal.body.count + 9,
              live.body.allSatisfy({ !$0.frozenRelax && !$0.protected && !$0.alignmentEnd }) else { return nil }
        let tail = live.body.suffix(9).map(\.symbol)
        let hook = tail[7]
        guard tail == [.control("expandafter"), .control("def"), .control("expandafter"),
                       .control("size@update"), .control("expandafter"), .character("{", 1),
                       .control("size@update"), hook, .character("}", 2)],
              try isOutputSpacingCallback(hook) else { return nil }
        live.body = TeXMacroBody(Array(live.body.prefix(normal.body.count)))
        guard sameMeaning(.macro(live), .macro(normal), leftSymbol: command.symbol, rightSymbol: command.symbol)
        else { return nil }
        return hook
    }

    private func standardOutputFontControlMatches(_ name: String) throws -> Bool {
        let token = controlToken(name)
        let expected = try Self.kernelControlMeaning(name)
        return isDefined(token.symbol)
            && sameMeaning(getMeaning(token), expected, leftSymbol: token.symbol, rightSymbol: token.symbol)
    }

    private func requireStandardOutputFontControl(_ name: String) throws {
        guard try standardOutputFontControlMatches(name) else {
            throw fail("A redefined " + name + " during standard page output is unsupported")
        }
    }

    private func requireUnchangedOmittedFontControl(_ name: String) throws {
        let token = controlToken(name)
        let expected = try Self.kernelControlMeaning(name)
        if expected == nil {
            guard getMeaning(token) == nil else {
                throw fail("A redefined " + name + " during standard page output is unsupported")
            }
        } else {
            try requireStandardOutputFontControl(name)
        }
    }

    func standardOutputRelax(_ name: String) -> Bool {
        let token = controlToken(name)
        return sameMeaning(getMeaning(token), nil, leftSymbol: token.symbol, rightSymbol: .control("relax"))
    }

    private func standardOutputEmptyCommand(_ name: String, absentIsEmpty: Bool = false) -> Bool {
        if standardOutputRelax(name) { return true }
        let value = getMeaning(controlToken(name))
        if absentIsEmpty, value == nil { return true }
        return standardOutputMacroSymbols(value)?.isEmpty == true
    }

    private func validateStandardOutputFontHook(_ name: String, forPageReset: Bool = false,
                                                runningParagraphTarget: RunningParagraphProgram? = nil) throws {
        // A paragraph reset can require a second validation. Clear the
        // previous decision even if the live hook has since become empty.
        if forPageReset, name == "selectfont" { standardOutputPageContext?.localParagraphUpdate = nil }
        let registered = hookRegistry[name] ?? DocumentHook()
        let contributions = registered.contributions(labels: registered.names, reversed: false)
        // Hook rules can diagnose even when every label has an empty body.
        // Do not erase that observable work through the empty-token fast path.
        guard !hookRegistry.ordering.hasApplicableRules(for: name, labels: registered.names) else {
            throw fail("Font hook ordering rules during standard page output are unsupported")
        }
        guard registered.nextContributions.isEmpty else {
            throw fail("A next-use " + name + " hook during standard page output is unsupported")
        }
        if name == "selectfont" {
            let packed = forPageReset ? standardOutputPageContext?.transition.runningParagraphTarget : nil
            if let target = runningParagraphTarget ?? packed {
                guard try runningParagraphProgram(registered) == target else {
                    throw fail("A running-page paragraph update changed before shipout")
                }
                if !forPageReset { return }
            }
        }
        if contributions.allSatisfy({ $0.tokens.isEmpty }) { return }
        if name == "selectfont", contributions.allSatisfy({ item in
            item.tokens.allSatisfy { token in
                guard case .control(let symbol) = token.symbol,
                      !token.protected, !token.frozenRelax, !token.alignmentEnd else { return false }
                return standardOutputRelax(symbol)
            }
        }) { return }
        if name == "normalfont", try canOmitLocalNormalFontHook(registered) { return }
        if forPageReset, name == "selectfont", let context = standardOutputPageContext,
           let target = try localParagraphFontHook(registered) {
            context.localParagraphUpdate = target
            return
        }
        throw fail("A nonempty " + name + " hook during standard page output is unsupported")
    }

    private func validateStandardOutputBaseline(_ baseline: Int64, spread: Int64) throws {
        let limit: Int64 = 1_073_741_823
        // TeX permits a negative baseline. Restrict operands before multiplying
        // so the signed product and its absolute value both fit Int64.
        guard (-limit...limit).contains(baseline), (0...limit).contains(spread),
              abs(baseline * spread / 65536) <= limit else {
            throw fail("An overflowing NFSS baseline during standard page output is unsupported")
        }
    }

    // A class can reset a preloaded OT1 selector to relax before scaling
    // text. Publish it at the real preamble selection, never at shipout.
    // Restrict this path to a literal, unscaled size and a direct shape
    // whose live program agrees with the physical font just selected.
    func checkJapaneseFontSelection(_ font: FontInstance) throws {
        guard standardOutputBoolean("ifjsc@mag@xreal") == true,
              isDefined(.control("jsc@get@external@font")) else { return }
        // A class can acquire other sizes, even locally, then restore the
        // helper before shipout. Check every cold selection before testing
        // whether this particular selector needs to be published.
        guard try hasUnchangedBodyFontLoader(), try hasJapaneseClassExtractionHelpers(),
              try hasKernelMeaning(controlToken("pickup@font"), named: "pickup@font"),
              try japaneseScalingIssue() == nil else {
            throw fail("A changed NFSS helper during Japanese scaled font selection is unsupported")
        }
        guard preamble, !beginningDocument, loader.stack.last?.ext == "cls", saved.isEmpty,
              state.globalDefinitions == 0, assignmentPrefixes.isEmpty, afterAssignmentToken == nil,
              case .computerModern(let face) = state.font.face, face == font.name,
              fontHyphenCharacters[font, default: 45] == 45,
              standardOutputFontLiteral("jsc@magscale", numeric: true) == "1",
              let size = standardOutputFontLiteral("f@size", numeric: true),
              size == nfssSizeString(font.size) else { return }
        let fields = ["OT1", "cmr", "m", "n"]
        let name = fields.joined(separator: "/") + "/" + size
        let symbol = TeXSymbol.control(name)
        guard case .alias(.control("relax"))? = state.definitions[symbol],
              !state.implicitlyCreatedControls.contains(symbol), nfssFonts.body[name] == nil,
              standardOutputRelax(name),
              zip(["f@encoding", "f@family", "f@series", "f@shape"], fields)
                .allSatisfy({ standardOutputFontLiteral($0) == $1 })
        else { return }
        // A failed proof leaves the selector alone. The page path will
        // check it if needed. Do not run the family program a second time.
        let descriptor = fields.joined(separator: "/")
        guard try hasFiniteBodyFontSetup(family: fields[1]),
              let setup = fontDeclarations.familySetup["OT1+cmr"],
              matchesFontMacro("OT1+cmr", body: setup),
              let spec = textShapeSpecification(descriptor), matchesPlainFontShape(descriptor, specification: spec)
        else { return }
        let (nameInShape, sizeInShape) = try nfssSizeRule(spec, at: font.size, descriptor: descriptor)
        guard nameInShape == font.name, sizeInShape == font.size else { return }
        try rememberNativeBodyFontCache(name, font: font)
    }

    private func japaneseScalingIssue() throws -> String? {
        let patterns = try Self.japaneseOutputFontPatterns.get()
        for name in ["get@external@font", "jsc@preadjust@extract@font", "jsc@fstrunc",
                     "jsc@fstrunc@a", "jsc@invscale", "execute@size@function", "gen@sfcnt", "genb@sfcnt"] {
            let token = controlToken(name)
            guard let expected = patterns[token.symbol],
                  sameMeaning(getMeaning(token), expected, leftSymbol: token.symbol, rightSymbol: token.symbol) else {
                return "A redefined " + name + " during standard page output is unsupported"
            }
        }
        // jsclasses saves the getter installed by the format before wrapping
        // it. Its meaning is no longer undefined once NFSS extraction is
        // available; the saved alias must still be that exact kernel getter.
        guard try hasKernelMeaning(controlToken("jsc@get@external@font"), named: "get@external@font"),
              standardOutputBoolean("ifjsc@mag@xreal") == true,
              case .mathCharacterConstant(259)? = getMeaning(controlToken("jsc@csta")),
              case .dimensionRegister(let unitIndex)? = getMeaning(controlToken("jsc@mpt")),
              let scaleText = standardOutputFontLiteral("jsc@magscale", numeric: true),
              texDimension(scaleText + "pt") == state.numberedDimensions[unitIndex] else {
            return "Changed Japanese font-scaling helpers during standard page output are unsupported"
        }
        for name in ["dimen@", "p@", "@tempdima", "@tempdimb", "@tempdimc", "@tempcnta", "@tempcntb",
                     "@cclvi", "tw@", "@ne", "m@ne", "@whiledim", "strip@pt"] {
            guard try standardOutputFontControlMatches(name) else {
                return "A redefined " + name + " during standard page output is unsupported"
            }
        }
        guard ["begingroup", "endgroup", "xdef", "if", "ifnum", "ifdim", "advance", "multiply", "divide", "the"]
                .allSatisfy({ isOriginalPrimitive(controlToken($0)) }) else {
            return "Redefined Japanese font-scaling primitives during standard page output are unsupported"
        }
        return nil
    }

    private func validateJapaneseOutputFontLookup(_ snapshot: StandardOutputFontSnapshot,
                                                 liveSizeText: String) throws {
        if let issue = try japaneseScalingIssue() { throw fail(issue) }
        // nomag* adjusts the requested size only while acquiring a new font.
        // Both output resets may reuse the document-entry instance here. Do
        // not admit a new size, a differently spelled cache key, or an explicit
        // TeX cache override: those can execute the getter and its global work.
        let sizeText = nfssSizeString(snapshot.requestSP)
        let descriptor = Self.standardOutputDefaultNames.map { snapshot.defaults[$0] ?? "" }.joined(separator: "/")
        let key = NFSSSelectionKey(descriptor: descriptor, size: snapshot.requestSP)
        let texKeyName = descriptor + "/" + sizeText
        let texKey = TeXSymbol.control(texKeyName)
        let implicitLookup = state.implicitlyCreatedControls.contains(texKey)
            && standardOutputRelax(texKeyName)
        let selectorMatches: Bool
        if state.nativeNFSSFontCaches.contains(texKey),
           case .textFont(let font)? = getMeaning(controlToken(texKeyName)) {
            selectorMatches = nfssFonts.body[texKeyName] == font && font.size == normalRunningSize &&
                snapshot.face == .computerModern(font.name)
        } else {
            selectorMatches = nfssFonts.body[texKeyName] == nil && (state.definitions[texKey] == nil || implicitLookup)
        }
        guard liveSizeText == sizeText, selectorMatches,
              let cached = selectedLatinFonts[key],
              case .computerModern(let faceName) = snapshot.face,
              cached.name == faceName, cached.sizeSP == normalRunningSize else {
            throw fail("A new Japanese font lookup during standard page output is unsupported")
        }
    }

    private func validateStandardOutputFontCache(_ snapshot: StandardOutputFontSnapshot,
                                                 sizeText: String, requireAcquired: Bool) throws -> String {
        let descriptor = Self.standardOutputDefaultNames.map { snapshot.defaults[$0] ?? "" }.joined(separator: "/")
        let name = descriptor + "/" + sizeText
        let symbol = TeXSymbol.control(name)
        if state.nativeNFSSFontCaches.contains(symbol),
           case .textFont(let font)? = getMeaning(controlToken(name)), nfssFonts.body[name] == font {
            // A completed body acquisition has already run its family setup.
            // Its font selector has no user code. The final normal-size font
            // must still equal the physical face saved for this output page.
            if texDimension(sizeText + "pt") == snapshot.requestSP {
                let expected = try StockTextFace.select(snapshot.face, at: normalRunningSize)
                guard font.name == expected.name, font.size == normalRunningSize else {
                    throw fail("A changed acquired NFSS font during standard page output is unsupported: " + name)
                }
            }
            return name
        }
        // A native face alone does not establish that pickup@font would
        // bypass define@newfont. In particular, a missing or implicit relax
        // selector could invoke an arbitrary package loader here.
        if requireAcquired {
            throw fail("A redefined try@load@fontshape during standard page output is unsupported")
        }
        // Native NFSS keeps loaded instances outside the TeX definition table.
        // A bare csname lookup may therefore have created an inert relax here.
        // Explicit assignments are different: the original selector executes
        // that control, or reacquires the font if it was reset to relax. Neither
        // operation can be replaced by the page builder's saved physical face.
        let implicitLookup = state.implicitlyCreatedControls.contains(symbol) && standardOutputRelax(name)
        guard state.definitions[symbol] == nil || implicitLookup else {
            throw fail("A redefined NFSS font cache during standard page output is unsupported: " + name)
        }
        return name
    }

    private func standardOutputSubstitution(_ name: String) -> Bool {
        guard let body = standardOutputMacroSymbols(getMeaning(controlToken(name))) else { return false }
        var tokens = StandardOutputFontTokens(symbols: body)
        for field in ["default@family", "default@series", "default@shape"] {
            guard tokens.take(.control("def")), tokens.take(.control(field)),
                  let value = tokens.argument(), !value.isEmpty,
                  value.allSatisfy({ symbol in
                      guard case .character(let scalar, let category) = symbol else { return false }
                      return scalar.value < 128 && (category == 11 || category == 12)
                          && ((48...57).contains(scalar.value) || (65...90).contains(scalar.value)
                              || (97...122).contains(scalar.value) || scalar == "-")
                  }) else { return false }
        }
        return tokens.finished()
    }

    // In the kernel's output vbox, reset@font and normalsize precede
    // the separate color groups for the header and footer. A verified
    // driver and empty fields allow those font callbacks to run without
    // weakening restrictions on omitted local selectfont hooks.
    func permitsEmptyPagePickup(_ transition: StandardOutputTransition?) throws -> Bool {
        guard let transition else { return false }
        if transition.standardFontLocalHookStyle == .empty { return true }
        guard transition.standardParagraphResetStyle == .empty else { return false }
        return try hasRunningDriverColor()
    }

    enum StandardOutputFontUse {
        case probe, runningFields, pageReset
    }

    // Validation can also run while probing material. Only the actual page
    // reset may commit a selector returned by this function.
    @discardableResult
    func validateStandardOutputFonts(_ use: StandardOutputFontUse = .probe,
                                     runningParagraphTarget: RunningParagraphProgram? = nil) throws -> String? {
        let forPageReset = use == .pageReset
        for name in ["selectfont", "normalfont", "fontsize", "fontencoding", "UseHook"] {
            try requireStandardOutputFontControl(name)
            guard getMeaning(controlToken(name + " ")) == nil else {
                throw fail("A redefined " + name + " during standard page output is unsupported")
            }
        }
        let size = try currentStandardOutputSize()
        if !size.japanese {
            let spacing = try size.usesJapaneseLengths && hasJapaneseSpacingSelector()
            if !spacing { try requireStandardOutputFontControl("@setfontsize") }
        }
        if forPageReset { standardOutputPageContext?.sizeUpdateCallback = nil }
        if size.usesJapaneseLengths, let callback = try outputSizeCallback() {
            if forPageReset { standardOutputPageContext?.sizeUpdateCallback = callback }
        } else {
            try requireStandardOutputFontControl("set@fontsize")
        }
        for name in ["@nomath", "@@enc@update",
                     "@current@cmd", "@changed@cmd", "@height", "@depth", "@width"] {
            try requireStandardOutputFontControl(name)
        }
        // Only nomag* replaces the getter with the Japanese scaling wrapper.
        // A normal Japanese class keeps the kernel getter even when the
        // format supplies a concrete NFSS extraction implementation.
        let japaneseLookup = try size.japanese
            && !hasKernelMeaning(controlToken("get@external@font"), named: "get@external@font")
        let packedPickup = forPageReset ? standardOutputPageContext?.transition.runningFontPickup : nil
        let livePickup = try scopedFontPickup()
        if let packedPickup, livePickup != packedPickup {
            throw fail("The running-page pickup changed before shipout")
        }
        let executesPickup = try use == .runningFields || packedPickup != nil ||
            (forPageReset && livePickup != nil && permitsEmptyPagePickup(standardOutputPageContext?.transition))
        if livePickup == nil || !executesPickup {
            try requireUnchangedOmittedFontControl("pickup@font")
        }
        for name in ["curr@fontshape", "@forced@seriesfalse", "extract@font",
                     "define@newfont", "baren@fontshapeloader", "wrong@fontshape"] {
            try requireUnchangedOmittedFontControl(name)
        }
        if !japaneseLookup { try requireUnchangedOmittedFontControl("get@external@font") }
        for name in ["let", "def", "edef", "ifx", "else", "fi", "relax", "expandafter", "csname", "endcsname",
                     "baselineskip", "setbox", "hbox", "vrule", "sfcode"] {
            guard isOriginalPrimitive(controlToken(name)) else {
                throw fail("A redefined " + name + " during standard page output is unsupported")
            }
        }
        let protect = controlToken("@typeset@protect")
        let suppressesRobustFonts = sameMeaning(getMeaning(protect), nil,
            leftSymbol: protect.symbol, rightSymbol: .control("noexpand"))
        guard standardOutputRelax("@typeset@protect") || suppressesRobustFonts,
              hasEmptyBoxHook(Self.everyHBoxRegister),
              hasEmptyBoxHook(Self.everyVBoxRegister) else {
            throw fail("Box callbacks or nonstandard font protection during standard page output are unsupported")
        }
        // A class may allocate a private normal baseline. It must already
        // exist at document entry, clear of format skips and insertions.
        guard case .skipRegister(let normalBaseline)? = getMeaning(controlToken("normalbaselineskip")),
              !size.usesJapaneseLengths || normalBaseline == standardOutputFontSnapshot?.normalBaselineRegister,
              normalBaseline == 12 || (size.usesJapaneseLengths && normalBaseline > 48 && normalBaseline <= state.counts[12, default: 0] &&
                  normalBaseline < min(200, state.counts[20, default: 0])),
              case .characterConstant(11)? = getMeaning(controlToken("strutbox")),
              case .dimensionRegister(12)? = getMeaning(controlToken("z@")), state.dimensions["z@"] == 0 else {
            throw fail("Redefined NFSS registers during standard page output are unsupported")
        }
        if size.stock {
            for name in ["@xpt", "@xipt", "@xiipt", "@plus", "@minus"] { try requireStandardOutputFontControl(name) }
            guard case .dimensionRegister(11)? = getMeaning(controlToken("p@")), state.dimensions["p@"] == 65536,
                  ["abovedisplayskip", "abovedisplayshortskip", "belowdisplayshortskip", "belowdisplayskip"].allSatisfy({ isOriginalPrimitive(controlToken($0)) }) else {
                throw fail("Redefined normal-size parameters during standard page output are unsupported")
            }
        }
        guard let snapshot = standardOutputFontSnapshot,
              Self.standardOutputDefaultNames.allSatisfy({ standardOutputFontLiteral($0) == snapshot.defaults[$0] }),
              let spreadText = standardOutputFontLiteral("baselinestretch", numeric: true) else {
            throw fail("Changed or nonliteral font defaults during standard page output are unsupported")
        }
        if spreadText != snapshot.spread, try !canOmitStandardOutputFontAssignments() {
            throw fail("Changed or nonliteral font defaults during standard page output are unsupported")
        }
        let requested: Int64?
        if let selected = size.requestSP { requested = selected }
        else { requested = standardOutputFontLiteral("f@size", numeric: true).flatMap { texDimension($0 + "pt") } }
        guard requested == snapshot.requestSP else {
            throw fail("Changed normal font size during standard page output is unsupported")
        }
        // Known empty/plain running material does not observe the temporary
        // strut or baseline reset. It may use the current literal spread;
        // the packed body is already independent of those local assignments.
        guard let spread = texDimension((spreadText.isEmpty ? "1" : spreadText) + "pt") else {
            throw fail("A nonliteral NFSS size parameter during standard page output is unsupported")
        }
        if let baseline = size.baselineSP { try validateStandardOutputBaseline(baseline, spread: spread) }
        if suppressesRobustFonts {
            let wrapper = standardOutputMacroSymbols(getMeaning(controlToken("normalsize")))
            // With noexpand, a robust no-argument size command is skipped.
            // A direct body would still execute and could expose the arguments
            // of a suppressed fontsize command as text. Do not admit that path.
            guard size.requestSP == nil || wrapper == [.control("protect"), .control("normalsize ")],
                  state.font.face == snapshot.face,
                  state.dimensions["fontsize"] == normalRunningSize,
                  zip(["f@encoding", "f@family", "f@series", "f@shape"], Self.standardOutputDefaultNames)
                    .allSatisfy({ standardOutputFontLiteral($0.0) == snapshot.defaults[$0.1] }) else {
                throw fail("Suppressed font resets with changed font state during standard page output are unsupported")
            }
        }
        guard let liveSizeText = standardOutputFontLiteral("f@size", numeric: true),
              let liveSize = texDimension(liveSizeText + "pt"), liveSize > 0, liveSize < 2048 * 65536 else {
            throw fail("An unsupported live NFSS font size during standard page output is unsupported")
        }
        if japaneseLookup { try validateJapaneseOutputFontLookup(snapshot, liveSizeText: liveSizeText) }
        let sizeUpdate = try Self.standardOutputSizeUpdate.get()
        guard standardOutputRelax("size@update")
                || standardOutputMacroSymbols(getMeaning(controlToken("size@update"))) == sizeUpdate else {
            throw fail("A redefined size@update during standard page output is unsupported")
        }
        // selectfont first compares the two meanings. A differing spread
        // installs a new size@update even if the current update is relax.
        // Conversely, an unchanged spread plus relax never reads the baseline.
        let resetsSpread = !sameMeaning(controlToken("f@linespread"), controlToken("baselinestretch"))
        let changedLoader = try !hasUnchangedBodyFontLoader()
        if changedLoader {
            guard fontProfile == .computerModern, !engineProfile.isJapanese, !size.japanese,
                  !suppressesRobustFonts, size.requestSP != nil,
                  Self.standardOutputDefaultNames.map({ snapshot.defaults[$0] }) == ["OT1", "cmr", "m", "n"],
                  state.font.deferredBodySeries == nil, !state.font.acquisitionAdjustmentPending,
                  isOriginalPrimitive(controlToken("xdef")), try canOmitStandardOutputFontAssignments() else {
                throw fail("A redefined try@load@fontshape during standard page output is unsupported")
            }
        }
        var finalSelector: String?
        if !suppressesRobustFonts && !japaneseLookup {
            // reset@font first selects the defaults at the live body size.
            // A spread update canonicalizes that size through set@fontsize;
            // otherwise even a spelling such as 10.00 is an observable key.
            let firstSizeText = resetsSpread ? nfssSizeString(liveSize) : liveSizeText
            var selector = try validateStandardOutputFontCache(snapshot, sizeText: firstSizeText,
                                                                requireAcquired: changedLoader)
            // normalsize then selects its own canonical size. The plain-page
            // footer may repeat reset@font at this same size.
            if let normalSize = size.requestSP {
                let normalSizeText = nfssSizeString(normalSize)
                if normalSizeText != firstSizeText {
                    selector = try validateStandardOutputFontCache(snapshot, sizeText: normalSizeText,
                                                                   requireAcquired: changedLoader)
                }
            }
            if changedLoader { finalSelector = selector }
        }
        if resetsSpread || !standardOutputRelax("size@update") {
            guard let baselineText = standardOutputFontLiteral("f@baselineskip", numeric: true),
                  let baseline = texDimension(baselineText) else {
                throw fail("A nonliteral NFSS size parameter during standard page output is unsupported")
            }
            let liveSpread: Int64
            if resetsSpread { liveSpread = spread }
            else {
                guard let spreadText = standardOutputFontLiteral("f@linespread", numeric: true),
                      let value = texDimension((spreadText.isEmpty ? "1" : spreadText) + "pt") else {
                    throw fail("A nonliteral NFSS size parameter during standard page output is unsupported")
                }
                liveSpread = value
            }
            try validateStandardOutputBaseline(baseline, spread: liveSpread)
        }
        let encodingUpdate = try hasKernelMeaning(controlToken("enc@update"), named: "@@enc@update")
        guard standardOutputRelax("enc@update") || encodingUpdate,
              standardOutputEmptyCommand("default@T"),
              standardOutputEmptyCommand("@defaultfamilyhook", absentIsEmpty: true),
              let encoding = snapshot.defaults["encodingdefault"],
              standardOutputEmptyCommand("T@" + encoding),
              standardOutputEmptyCommand("D@" + encoding) || standardOutputSubstitution("D@" + encoding) else {
            throw fail("A redefined font-encoding update during standard page output is unsupported")
        }
        try validateStandardOutputFontHook("normalfont")
        try validateStandardOutputFontHook("selectfont", forPageReset: forPageReset,
                                             runningParagraphTarget: runningParagraphTarget)
        return finalSelector
    }
}
