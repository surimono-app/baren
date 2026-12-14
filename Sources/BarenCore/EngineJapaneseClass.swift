// pLaTeX-derived definitions retain BSD-3-Clause; see Notices/pLaTeX-footnotes.txt.
// See Notices/LaTeX-command-format.md for the pLaTeX sources and Baren changes.
// upLaTeX preloaded format state used when opening a document class. Standalone
// upTeX jobs can still define their fonts and registers as in INITEX.
extension EngineJob {
    var japaneseFormatRelease: String { engineProfile == .pTeX ? "2023-02-14" : "2023-02-14u04" }

    // The pLaTeX dual-alphabet wrapper calls the two original robust commands.
    // Keep its implementation available in the kernel and expose the public
    // entry point only for an upLaTeX document class.
    static let japaneseMathAlphabetDefinitions = #"""
    \def\baren@jpusefont#1{%
      \ifcsname baren@kanjiencoding@#1\endcsname
        \expandafter\usekanji
      \else
        \expandafter\useroman
      \fi{#1}}
    \protected\def\baren@jpusekanji#1#2#3#4{\kanjiencoding{#1}\kanjifamily{#2}%
      \kanjiseries{#3}\kanjishape{#4}\selectfont\ignorespaces}
    \protected\def\baren@jpuseroman#1#2#3#4{\romanencoding{#1}\fontfamily{#2}%
      \fontseries{#3}\fontshape{#4}\selectfont\ignorespaces}
    \let\math@bgroup\bgroup
    \def\baren@jpreDeclareMathAlphabet#1#2#3{%
      \edef#1{\noexpand\protect\expandafter\noexpand\csname%
        \expandafter\@gobble\string#1\space\space\endcsname}%
      \edef\@tempa{\expandafter\@gobble\string#2}%
      \edef\@tempb{\expandafter\@gobble\string#3}%
      \edef\@tempc{\string @\expandafter\@gobbletwo\string#2}%
      \ifx\@tempc\@tempa%
        \edef\@tempa{\expandafter\@gobbletwo\string#2}%
        \edef\@tempb{\expandafter\@gobbletwo\string#3}%
      \fi
      \expandafter\edef\csname\expandafter\@gobble\string#1\space\space\endcsname%
        {\noexpand\DualLang@mathalph@bet%
          {\expandafter\noexpand\csname\@tempa\space\endcsname}%
          {\expandafter\noexpand\csname\@tempb\space\endcsname}%
      }%
    }
    \def\baren@jpDualLang@mathalph@bet#1#2{%
      \relax\ifmmode
        \ifx\math@bgroup\bgroup%     2e normal style     (\mathrm{...})
          \bgroup\let\DualLang@Mfontsw\DLMfontsw@standard
        \else
          \ifx\math@bgroup\relax%    2e two letter style (\rm->\mathrm)
            \let\DualLang@Mfontsw\DLMfontsw@oldstyle
          \else
            \ifx\math@bgroup\@empty% 2.09 oldlfont style ({\mathrm ...})
              \let\DualLang@Mfontsw\DLMfontsw@oldlfont
            \else%                   panic! assume 2e normal style
              \bgroup\let\DualLang@Mfontsw\DLMfontsw@standard
            \fi
          \fi
        \fi
      \else
        \let\DualLang@Mfontsw\@firstoftwo
      \fi
      \DualLang@Mfontsw{#1}{#2}%
    }
    \def\baren@jpDLMfontsw@standard#1#2#3{#1{#2{#3}}\egroup}
    \def\baren@jpDLMfontsw@oldstyle#1#2{#1\relax\@fontswitch\relax{#2}}
    \def\baren@jpDLMfontsw@oldlfont#1#2{#1\relax#2\relax}
    """#

    // The two Japanese NFSS encodings select separate JFMs even in a horizontal
    // document. jy2mc.fd, jt2mc.fd, jy2gt.fd and jt2gt.fd supply the format
    // defaults. The class can replace any declaration before calling selectfont.
    func installJapaneseClassFormat() throws {
        for (index, name) in ["Cht","cht","Cdp","cdp","Cwd","cwd","Cvs","cvs","Chs","chs","cHT"].enumerated() {
            assign(.control(name), .dimensionRegister(141 + index), global: true)
        }
        for (name, index) in [("@chclass",156),("@lastchclass",157),("@chnum",158),("@multicnt",162),("g__tbl_col_int",186),("g__tbl_row_int",187),("g__tbl_missing_cells_int",188),("@lowpenalty",189),("@medpenalty",190),("@highpenalty",191),("hour",193),("minute",194)] {
            assign(.control(name), .countRegister(index), global: true)
            state.counts[index] = 0
        }
        // Japanese LaTeX allocates the float counters four slots earlier
        // than LaTeX. The PDF format's slots 186–188 hold table state here.
        for (name, index, value) in [("col@number",174,1),("@topnum",175,0),("@dbltopnum",176,0),
                ("@botnum",177,0),("@colnum",178,0),("@currtype",179,0),("@fpstype",180,0),("c@topnumber",181,2),("c@bottomnumber",182,1),
                ("c@totalnumber",183,3),("c@dbltopnumber",184,2)] {
            assign(.control(name), .countRegister(index), global: true)
            state.counts[index] = Int64(value)
        }
        for flag in ["tombow","tombowdate"] {
            assign(.control("if" + flag), .alias(.control("iffalse")), global: true)
            for value in ["true","false"] {
                setTokenMacro(flag + value, [controlToken("let"),controlToken("if" + flag),controlToken("if" + value)], global: true)
            }
        }
        // The Japanese format preloads the OT1 typewriter family. IPSJ
        // redeclares its shapes without a second DeclareFontFamily call.
        setTokenMacro("OT1+cmtt", [controlToken("hyphenchar"), controlToken("font"), controlToken("m@ne")], global: true)
        installJapaneseParagraphDefaults()
        state.counts[10] = 194
        state.counts[11] = 156
        assign(.control("@tombowwidth"), .dimensionRegister(153), global: true)
        setTokenMacro("pfmtname", symbolList("pLaTeX2e", point), global: true)
        setTokenMacro("pfmtversion", symbolList(japaneseFormatRelease, point), global: true)
        for (field, value) in [("k@encoding",engineProfile.yokoEncoding),("ck@encoding",engineProfile.yokoEncoding),("cy@encoding",engineProfile.yokoEncoding),("ct@encoding",engineProfile.tateEncoding),("k@family","mc"),("k@series","m"),("k@shape","n"),("mcdefault","mc"),("gtdefault","gt"),("kanjiencodingdefault",engineProfile.yokoEncoding)] {
            setTokenMacro(field, symbolList(value, point), global: true)
        }
        for (encoding, direction) in [(engineProfile.yokoEncoding,"h"),(engineProfile.tateEncoding,"v")] {
            setTokenMacro("baren@kanjiencoding@" + encoding, [], global: true)
            setTokenMacro("T@" + encoding, [], global: true)
            for (family, metric) in [("mc","upjisr"),("gt","upjisg")] {
                let normal: String
                if engineProfile == .pTeX {
                    let stem = (direction == "v" ? "t" : "") + (family == "mc" ? "min" : "goth")
                    normal = (5...10).map { "<" + String($0) + ">" + stem + String($0) }.joined() + "<->" + stem + "10"
                } else {
                    normal = "<->s*[0.962216]" + metric + "-" + direction
                }
                setTokenMacro(encoding + "+" + family, [], global: true)
                for (series, spec) in [("m",normal),
                                       ("bx","<->ssub*gt/m/n"),("b","<->ssub*" + family + "/bx/n")] {
                    setTokenMacro([encoding,family,series,"n"].joined(separator: "/"), [controlToken(spec)], global: true)
                    setTokenMacro(spec, [], global: true)
                }
            }
        }
        for (command, family) in [("mcfamily","mcdefault"),("gtfamily","gtdefault")] {
            setTokenMacro(command, [controlToken("kanjifamily"),controlToken(family),controlToken("selectfont")], global: true)
        }
        assign(.control("DeclareKanjiFamily"), .alias(.control("DeclareFontFamily")), global: true)
        // Keep the public usefont wrapper robust for writes and moving arguments.
        if let dispatcher = state.definitions[.control("baren@jpusefont")] {
            assign(.control("usefont "), dispatcher, global: true)
        }
        assign(.control("pltx@foot@penalty"), .countRegister(192), global: true)
        preambleOnly.append(.control("reDeclareMathAlphabet"))
        for name in ["reDeclareMathAlphabet", "DualLang@mathalph@bet", "DLMfontsw@standard", "DLMfontsw@oldstyle", "DLMfontsw@oldlfont",
                     "usekanji", "useroman", "footnote", "footnotemark", "footnotetext", "@footnotetext", "@footnotemark", "@makefnmark"] {
            if let meaning = state.definitions[.control("baren@jp" + name)] {
                assign(.control(name), meaning, global: true)
            }
        }
        try selectJapaneseClassFonts()
    }

    func requestKanjiField(_ field: String, value: String) {
        setTokenMacro("k@" + field, symbolList(value, point))
    }

    func selectJapaneseClassFonts() throws {
        let activeEncoding = try textValue([controlToken("k@encoding")])
        guard [engineProfile.yokoEncoding, engineProfile.tateEncoding].contains(activeEncoding) else {
            throw fail("Unsupported Japanese NFSS encoding: " + activeEncoding)
        }
        let fields = try ["k@family","k@series","k@shape"].map { try textValue([controlToken($0)]) }
        state.japaneseHorizontalFont = try japaneseClassFont(encoding: engineProfile.yokoEncoding, fields: fields, at: state.font.sizeSP)
        state.japaneseVerticalFont = try japaneseClassFont(encoding: engineProfile.tateEncoding, fields: fields, at: state.font.sizeSP)
        setTokenMacro("ck@encoding", symbolList(activeEncoding, point))
        setTokenMacro("cy@encoding", symbolList(engineProfile.yokoEncoding, point))
        setTokenMacro("ct@encoding", symbolList(engineProfile.tateEncoding, point))
    }

    func declareFixedJapaneseFont() throws {
        let name = try register(argument())
        let encoding = try textArg()
        let fields = try [textArg(), textArg(), textArg()]
        let size = try sizeDimension(argument())
        guard [engineProfile.yokoEncoding, engineProfile.tateEncoding].contains(encoding) else {
            throw fail("Fixed font selection is unavailable for encoding " + encoding)
        }
        let font = try japaneseClassFont(encoding: encoding, fields: fields, at: size)
        assign(.control(name), .japaneseFont(font), global: true)
    }

    /// NFSS silent substitutions are relative to their encoding. A job can replace
    /// the target with DeclareFontShape, including an invalid or cyclic definition.
    private func japaneseClassFont(encoding: String, fields: [String], at size: Int64) throws -> JapaneseFontSelection {
        var face = ([encoding] + fields).joined(separator: "/")
        var seen: Set<String> = []
        var requestedSize = size
        while seen.insert(face).inserted {
            guard case .macro(let macro)? = state.definitions[.control(face)],
                  let spec = macro.body.first?.symbol.name else { throw fail("Unknown Japanese font shape " + face) }
            let (rule, size) = try nfssSizeRule(spec, at: requestedSize, descriptor: face)
            let substitution = "ssub*"
            if rule.hasPrefix(substitution) {
                face = encoding + "/" + rule.dropFirst(substitution.count)
                requestedSize = size
                continue
            }
            if case .macro(let adjustment)? = state.definitions[.control(spec)], !adjustment.body.isEmpty {
                throw fail("Japanese font shape adjustment code is unavailable for " + face)
            }
            var specification = rule
            var scale = "1"
            if specification.hasPrefix("s*") {
                specification = specification.dropFirst(2)
                if specification.first == "[" {
                    guard let close = specification.firstIndex(of: "]") else { throw fail("Unclosed Japanese font scale in " + spec) }
                    scale = String(specification[specification.index(after: specification.startIndex)..<close])
                    specification = specification[specification.index(after: close)...]
                }
            }
            let font = String(specification)
            guard JapaneseFontSelection.supports(font, in: engineProfile) else {
                throw fail("Unsupported Japanese metric file " + font)
            }
            let physicalSize = try internalUnit(scale, size: size)
            guard (1..<(1 << 27)).contains(physicalSize) else { throw fail("Japanese font size is outside the supported range") }
            let selection = JapaneseFontSelection(name: font, sizeSP: physicalSize)
            guard selection.vertical == (encoding == engineProfile.tateEncoding) else { throw fail("Japanese font direction differs from " + encoding + ": " + font) }
            return selection
        }
        throw fail("Cyclic Japanese font substitution for " + face)
    }
}
