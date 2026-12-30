extension EngineJob {
    // INITEX primitive spellings appearing in the implemented profile. A format
    // command implemented by the host, such as documentclass, has no original
    // TeX primitive identity. Register aliases do not acquire that identity.
    private static let primitiveSpellings = Set("""
        above abovedisplayshortskip abovedisplayskip abovewithdelims adjdemerits advance
        afterassignment aftergroup atop atopwithdelims baselineskip begingroup
        belowdisplayshortskip belowdisplayskip binoppenalty box boxmaxdepth brokenpenalty catcode
        char chardef closein closeout clubpenalty copy count countdef cr crcr csname
        currentgrouplevel currentgrouptype currentifbranch currentiflevel currentiftype day def delcode delimiter
        delimiterfactor delimitershortfall detokenize dimen dimendef dimexpr discretionary
        displayindent displaylimits displaystyle displaywidowpenalty displaywidth divide
        doublehyphendemerits dp eTeXrevision eTeXversion edef else emergencystretch end endcsname
        endgroup endinput endlinechar eqno errmessage escapechar everycr everydisplay everyeof everyhbox
        everymath everypar everyvbox exhyphenpenalty expandafter expanded fam fi finalhyphendemerits floatingpenalty font
        fontchardp fontcharht fontcharic fontcharwd fontdimen fontname futurelet gdef global globaldefs
        glueexpr glueshrink glueshrinkorder gluestretch
        gluestretchorder gluetomu badness halign hangafter hangindent hbadness hbox
        hfuzz hoffset holdinginserts hrule hsize hskip ht hyphenation hyphenchar hyphenpenalty if ifcase ifcat
        ifcsname ifdefined ifdim ifeof iffalse iffontchar ifhbox ifhmode ifincsname ifinner ifmmode
        ifnum ifodd ifpdfprimitive iftrue ifvbox ifvmode ifvoid ifx ignorespaces immediate indent
        input inputlineno insert interlinepenalty jobname kern language lastbox lastkern lastskip lastnodetype lccode leaders cleaders xleaders
        left lefthyphenmin leftskip leqno let limits linepenalty lineskip lineskiplimit long
        looseness lower lowercase mag mark marks topmark firstmark botmark splitfirstmark splitbotmark
        topmarks firstmarks botmarks splitfirstmarks splitbotmarks mathaccent mathbin mathchar mathchardef mathchoice
        mathclose mathcode mathinner mathop mathopen mathord mathpunct mathrel mathsurround
        maxdepth meaning medmuskip message mkern month moveleft moveright mskip muexpr multiply muskip muskipdef
        mutoglue newlinechar noalign noexpand noindent nolimits nulldelimiterspace nullfont number
        numexpr omit openin openout or outer output over overfullrule overline overwithdelims par
        parfillskip parindent parshape parshapedimen parshapeindent parshapelength parskip
        outputpenalty maxdeadcycles deadcycles insertpenalties lastpenalty pagegoal pagetotal pageshrink
        pagestretch pagefilstretch pagefillstretch pagefilllstretch pdfcreationdate pdffilemoddate pdffilesize
        pdfglyphtounicode pdftexversion pdftexrevision pdftexbanner leftmarginkern rightmarginkern pdfstrcmp pdfmatch pdflastmatch pdfoutput pdfprotrudechars pdfadjustspacing efcode pdffontexpand lpcode
        rpcode pdfpageheight pdfpagewidth pdfsavepos pdflastxpos pdflastypos penalty postdisplaypenalty predisplaypenalty pretolerance
        prevdepth prevgraf protected radical raise read readline relax relpenalty right righthyphenmin
        rightskip romannumeral savingvdiscards pagediscards splitdiscards scantokens scriptfont scriptscriptfont scriptscriptstyle scriptspace
        scriptstyle setbox sfcode skewchar skip skipdef spacefactor spaceskip span special splitmaxdepth splittopskip string
        tabskip textfont textstyle the thickmuskip thinmuskip time toks toksdef tolerance topskip tracinglostchars
        uccode uchyph underline unexpanded unhbox unhcopy unless unkern unpenalty unskip unvbox unvcopy uppercase
        vadjust vbadness vbox vfuzz voffset vrule vsize vskip vsplit vtop wd widowpenalty
        write xdef xspaceskip year
        """.split(whereSeparator: { $0.isWhitespace }).map(String.init)).union([" ", "/", "-"]).union(pdfAbsoluteConditionCodes.keys)
        .union(FixedGlue.names).union(DirectPDFPrimitives.spellings).union(PDFTeXEscape.names)
        .union(PDFTeXMargins.names).union(PDFTeXIntegerParameters.parameters.keys).union(PDFTeXIntegerParameters.aliases.keys)

    static let xePrimitiveSpellings: Set<String> = [
        "XeTeXinputencoding", "XeTeXdefaultencoding", "XeTeXinputnormalization",
        "Uchar", "Ucharcat", "XeTeXversion", "XeTeXrevision", "ifprimitive", "strcmp",
        "XeTeXcharclass", "XeTeXinterchartoks", "XeTeXinterchartokenstate"
    ]

    // XeTeX shares the page size and saved positions with pdfTeX, but
    // offering the other driver's primitives selects the wrong branches
    // of engine tests. Seed undefined meanings before user assignments,
    // so normal definitions, saved aliases and group restoration work.
    static func installXePrimitiveNames(in state: inout TeXState, format: XeCharacterFormat) {
        let shared: Set<String> = ["pdfpageheight", "pdfpagewidth", "pdfsavepos", "pdflastxpos", "pdflastypos"]
        for name in primitiveSpellings.union(["pdfinfo", "efcode"]).sorted() {
            if (name.hasPrefix("pdf") || name.hasPrefix("ifpdf") || name == "efcode"),
               !shared.contains(name) {
                state.definitions[.control(name)] = .undefined
            }
        }
        if format == .latex {
            state.definitions[.control("pdfstrcmp")] = .alias(.control("strcmp"))
        } else {
            // The plain format has no LaTeX end-of-paragraph wrapper.
            state.definitions[.control("par")] = .alias(.control("par"))
            state.definitions[.control("endgraf")] = .alias(.control("par"))
        }
    }

    // l3basics checks whether noexpand preserves the command, then
    // inspects the protection flag on macros. A let retains the original
    // primitive even if its spelling has since been redefined.
    func variantNeedsProtection(_ base: TeXToken) -> Bool {
        switch getMeaning(base) {
        case .macro(let macro)?: return macro.isProtected
        case .undefined?, nil: return false  // forward declaration
        case .alias(let original)?:
            guard let name = original.name else { return original.literal != nil }
            // Keep the execution and layout tables separate. These
            // unexpandable commands are absent from primitiveSpellings.
            // LaTeX also retains end as @@end, uses implicit braces
            // for bgroup/egroup and supplies a protected shipout.
            switch name {
            case "vcenter", "batchmode", "nonstopmode", "scrollmode", "errorstopmode", "interactionmode",
                 "@@end", Self.formatParagraphName, "bgroup", "egroup", "shipout": return true
            case "end", "underline", "-": return false  // LaTeX replacements
            default: break
            }
            // Other format commands implemented by the host are not
            // necessarily unexpandable primitives.
            guard Self.primitiveSpellings.contains(name) || engineProfile.hasJapanesePrimitive(name) ||
                  (usesXeTokens && Self.xePrimitiveSpellings.contains(name)) else { return false }
            var suppressed = base
            suppressed.protected = true
            guard actsAsRelaxAfterNoexpand(suppressed) else { return true }
            // The kernel looks for "pr" before the first "ma" in the
            // printed meaning. Even an expandable primitive can match,
            // as in ifpdfprimitive. Include the current escape character.
            var previous = Unicode.Scalar(state.escapeCharacter)
            for scalar in name.unicodeScalars {
                if previous == "m", scalar == "a" { break }
                if previous == "p", scalar == "r" { return true }
                previous = scalar
            }
            return false
        default: return true  // registers, character constants and fonts
        }
    }

    func isOriginalPrimitive(_ token: TeXToken) -> Bool {
        guard let name = token.symbol.name,
              Self.primitiveSpellings.contains(name) || engineProfile.hasJapanesePrimitive(name) ||
              (usesXeTokens && Self.xePrimitiveSpellings.contains(name)),
              isDefined(token.symbol) else { return false }
        switch getMeaning(token) {
        case nil: return true
        case .alias(let symbol)?:
            if symbol == token.symbol { return true }
            guard engineProfile.usesPDFTeXPrimitives,
                  let original = PDFTeXIntegerParameters.aliases[name] else { return false }
            return symbol == .control(original)
        default: return false
        }
    }

    // TeX expands commands while it is still collecting a character run.
    // An executed assignment or other noncharacter primitive ends that run
    // before its operands are scanned; char/chardef remain character input.
    func endsTextRunWhenExecuted(_ token: TeXToken, meaning: TeXMeaning?) -> Bool {
        let name: String?
        switch meaning {
        case .noexpandRelax?, .textFont?, .japaneseFont?, .mathCharacterConstant?, .dimensionRegister?,
             .countRegister?, .skipRegister?, .muSkipRegister?, .tokenRegister?: return true
        case .characterConstant?, .japaneseCharacterConstant?: return false
        case .alias(let original)?: name = original.name
        case .macro?, .undefined?: return token.protected
        case nil: name = token.symbol.name
        }
        guard let name, name != "char", name != "kchar" else { return false }
        return Self.primitiveSpellings.contains(name) || engineProfile.hasJapanesePrimitive(name)
            || (usesXeTokens && Self.xePrimitiveSpellings.contains(name))
            || state.dimensions[name] != nil || isIntegerParameter(name)
            || Self.glueParameterNames.contains(name)
            || [Self.formatParagraphName, "fontencoding", "fontfamily", "fontseries", "fontshape", "fontsize", "selectfont",
                "baren@selectfontafterrequest", "baren@nfssbodyloaded", "baren@nfssbodyselected", "baren@capturefixedtextfont", "typeout"].contains(name)
    }
}
