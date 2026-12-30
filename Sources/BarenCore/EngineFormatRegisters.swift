extension XeCharacterFormat {
    // Plain XeTeX plus expl3-generic and the preloaded XeLaTeX format
    // reserve different counts. In particular, 27 and 31 change roles.
    var integerRegisters: (characterClasses: Int, firstScratch: Int, mapping: Int) {
        switch self {
        case .plain: (27, 29, 35)
        case .latex: (257, 25, 31)
        }
    }
}

// Numbered aliases from the pinned pdfLaTeX format. The compiler profile
// supplies its page defaults separately so existing standalone layouts retain
// their chosen geometry. Both spellings address the same underlying register.
extension EngineJob {
    static let formatDimensions: [Int: String] = [
        118: "columnwidth", 60: "linewidth", 134: "@colht", 135: "@colroom",
        55: "rightmargin", 56: "listparindent", 57: "itemindent", 61: "@totalleftmargin",
        13: "normallineskiplimit", 53: "jot", 68: "fboxrule", 69: "fboxsep", 58: "labelwidth", 59: "labelsep",
        91: "unitlength", 84: "tabbingsep", 85: "arraycolsep", 86: "tabcolsep", 87: "arrayrulewidth", 88: "doublerulesep",
        89: "@wholewidth", 90: "@halfwidth", 92: "@picht", 99: "@xdim", 100: "@ydim",
        93: "@ovxx", 94: "@ovyy", 95: "@ovdx", 96: "@ovdy", 97: "@ovro", 98: "@ovri",
        101: "@linelen", 104: "@dashdim",
        11: "p@", 12: "z@", 47: "@tempdima", 48: "@tempdimb",
        49: "@tempdimc", 51: "lower@bound", 52: "upper@bound", 113: "headheight", 114: "headsep", 115: "footskip",
        122: "marginparsep", 123: "marginparpush", 111: "oddsidemargin", 112: "evensidemargin",
        121: "marginparwidth", 110: "topmargin", 126: "paperwidth", 125: "paperheight",
        117: "textwidth", 116: "textheight", 54: "leftmargin", 62: "leftmargini",
        63: "leftmarginii", 64: "leftmarginiii", 65: "leftmarginiv", 66: "leftmarginv",
        67: "leftmarginvi", 105: "footnotesep", 119: "columnsep", 120: "columnseprule",
        124: "@maxdepth", 127: "stockheight", 128: "stockwidth",
        129: "@toproom", 130: "@dbltoproom", 131: "@botroom", 132: "@textmin",
        133: "@fpmin", 136: "@pageht", 137: "@pagedp", 138: "@mparbottom",
        139: "@reqcolroom", 140: "@textfloatsheight",
    ]

    // These expl3 aliases follow l3int and l3skip under LPPL-1.3c-or-later.
    // See Notices/LaTeX-command-format.md for sources and maintenance.
    func installExplScratchRegisters() {
        // The built-in output routine does not use these slots. Install
        // their names after loading the kernel so a local normalfont hook
        // can still use a countdef alias for the same number. Neither
        // allocator nor the current values should change.
        let registers = (xeCharacterFormat ?? .latex).integerRegisters
        if xeCharacterFormat == .plain {
            // The shared kernel initially puts the mapping depth at 31.
            // In plain this count belongs to g_tmpa_int.
            assign(.control("g__kernel_prg_map_int"), .countRegister(registers.mapping), global: true)
        }
        for (offset, prefix) in ["l_tmpa", "l_tmpb", "g_tmpa", "g_tmpb"].enumerated() {
            assign(.control(prefix + "_int"), .countRegister(registers.firstScratch + offset), global: true)
            assign(.control(prefix + "_dim"), .dimensionRegister(16 + offset), global: true)
        }
    }

    func installFormatRegisters() {
        // This profile already supplies English patterns as language 0 and
        // Italian as language 1. Match the corresponding original format:
        // language 2 has no patterns, and the next newlanguage receives 3.
        // Keep the pointer in its ordinary count register so local/global
        // assignments and afterassignment are handled by the TeX evaluator.
        state.counts[19] = 2
        state.definitions[.control("g__kernel_target_int")] = .countRegister(133)
        state.counts[133] = 0
        // Tab-stop registers allocated by the pinned format. Array
        // preamble callbacks can also address them by number.
        for (offset, name) in ["@nxttabmar", "@curtabmar", "@curtab", "@hightab", "@tabpush"].enumerated() {
            state.definitions[.control(name)] = .countRegister(155 + offset)
        }
        state.definitions[.control("l@nohyphenation")] = .characterConstant(2)
        state.definitions[.control("@raw@classoptionslist")] = .alias(.control("relax"))
        state.definitions[.control("l_keys_choice_int")] = .countRegister(39)
        for symbol in FormatKeyContext.variables { setTokenMacro(symbol, []) }
        setTokenMacro("fmtversion", symbolList(LaTeXLoader.referenceRelease, point))
        for encoding in Self.formatEncodings { setTokenMacro("T@" + encoding, [], global: true) }
        for (index,name) in Self.formatDimensions {
            if state.dimensions[name] == nil { state.dimensions[name] = 0 }
            state.definitions[.control(name)] = .dimensionRegister(index)
        }
        state.dimensions["displayindent"] = 0
        state.dimensions["displaywidth"] = 0
        state.dimensions["hfuzz"] = 6554
        state.dimensions["vfuzz"] = 6554
        state.dimensions["unitlength"] = 65536
        // The format initializes these from line10's fontdimen 8. Its
        // quantized metric is 26213sp, one sp less than the literal .4pt.
        state.dimensions["@wholewidth"] = 26213
        state.dimensions["@halfwidth"] = 13106
        state.definitions[.control("@picbox")] = .characterConstant(39)
        state.dimensions["jot"] = 3 * 65536
        state.dimensions["fboxrule"] = 26214
        state.dimensions["fboxsep"] = 3 * 65536
        state.dimensions["@maxdepth"] = state.dimensions["maxdepth"]
        state.definitions[.control("@mpfootins")] = .characterConstant(254)
        state.definitions[.control("@temptokena")] = .tokenRegister(11)
        let skips: [(String,Int,TeXGlue)] = [
            ("@tempskipa", 21, .init()), ("@tempskipb", 22, .init()),
            ("z@skip", 11, .init()),
            ("@centering", 30, .init(stretch: .init(amountSP: 1000 * 65536))),
            ("@flushglue", 23, .init(stretch: .init(amountSP: 65536, order: 1))),
            ("fill", 28, .init(stretch: .init(amountSP: 65536, order: 2))),
            ("normalbaselineskip", 12, .init(widthSP: 12 * 65536)),
            ("smallskipamount", 24, .init(widthSP: 196608, stretch: .init(amountSP: 65536, order: 0), shrink: .init(amountSP: 65536, order: 0))),
            ("medskipamount", 25, .init(widthSP: 393216, stretch: .init(amountSP: 131072, order: 0), shrink: .init(amountSP: 131072, order: 0))),
            ("bigskipamount", 26, .init(widthSP: 786432, stretch: .init(amountSP: 262144, order: 0), shrink: .init(amountSP: 262144, order: 0))),
            ("floatsep", 38, .init(widthSP: 786432, stretch: .init(amountSP: 131072, order: 0), shrink: .init(amountSP: 131072, order: 0))),
            ("textfloatsep", 39, .init(widthSP: 1310720, stretch: .init(amountSP: 131072, order: 0), shrink: .init(amountSP: 262144, order: 0))),
            ("intextsep", 40, .init(widthSP: 786432, stretch: .init(amountSP: 131072, order: 0), shrink: .init(amountSP: 131072, order: 0))),
            ("dblfloatsep", 41, .init(widthSP: 786432, stretch: .init(amountSP: 131072, order: 0), shrink: .init(amountSP: 131072, order: 0))),
            ("dbltextfloatsep", 42, .init(widthSP: 1310720, stretch: .init(amountSP: 131072, order: 0), shrink: .init(amountSP: 262144, order: 0))),
            ("@fptop", 43, .init(widthSP: 0, stretch: .init(amountSP: 65536, order: 1))),
            ("@fpsep", 44, .init(widthSP: 524288, stretch: .init(amountSP: 131072, order: 1))),
            ("@fpbot", 45, .init(widthSP: 0, stretch: .init(amountSP: 65536, order: 1))),
            ("@dblfptop", 46, .init(widthSP: 0, stretch: .init(amountSP: 65536, order: 1))),
            ("@dblfpsep", 47, .init(widthSP: 524288, stretch: .init(amountSP: 131072, order: 1))),
            ("@dblfpbot", 48, .init(widthSP: 0, stretch: .init(amountSP: 65536, order: 1))),
            ("partopsep", 32, .init(widthSP: 0)),
            ("parsep", 34, .init(widthSP: 0)),
            ("topsep", 31, .init(widthSP: 0)),
            ("itemsep", 33, .init(widthSP: 0)),
            ("normallineskip", 13, .init(widthSP: 65536)),
        ]
        for (name,index,glue) in skips {
            state.definitions[.control(name)] = .skipRegister(index)
            state.glues[.numbered(index)] = glue
        }
    }
}
