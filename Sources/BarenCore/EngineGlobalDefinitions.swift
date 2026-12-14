extension EngineJob {
    /// TeX fixes an assignment's scope before scanning its value. In particular,
    /// assigning globaldefs itself uses its previous value, and setbox retains
    /// this decision even if the box body changes globaldefs.
    func assignmentIsGlobal(_ explicitlyGlobal: Bool) -> Bool {
        state.globalDefinitions == 0 ? explicitlyGlobal : state.globalDefinitions > 0
    }

    /// These format adapters maintain state outside TeX's ordinary save stack.
    /// Reject their nonzero-globaldefs path until their internal assignments
    /// have been lowered to ordinary TeX operations. Reading, expansion, text,
    /// I/O and the ordinary primitive assignment paths remain available.
    func checkGlobalDefinitionsSupport(for command: String) throws {
        guard state.globalDefinitions != 0 else { return }
        if Self.globalDefinitionsUnsupportedAdapters.contains(command) {
            throw fail("Nonzero globaldefs is unsupported for the modeled format command \\" + command)
        }
    }

    private static let globalDefinitionsUnsupportedAdapters: Set<String> = [
            "documentclass", "LoadClass", "LoadClassWithOptions", "usepackage", "RequirePackage", "RequirePackageWithOptions",
            "PassOptionsToClass", "PassOptionsToPackage", "DeclareOption", "ExecuteOptions", "ProcessOptions", "OptionNotUsed",
            "newcounter", "@definecounter", "@addtoreset", "onecolumn", "twocolumn",
            "pagestyle", "thispagestyle", "pagenumbering", "baren@begindocument", "baren@normalfontsize",
            "centering", "center", "baren@begintabular", "baren@explon", "baren@exploff",
            "DeclareFontEncoding", "DeclareFontFamily", "DeclareFontShape", "DeclareFontSubstitution",
            "DeclareFixedFont", "DeclareSymbolFont", "SetSymbolFont", "baren@newsymbolfont", "DeclareMathAlphabet", "SetMathAlphabet",
            "DeclareSymbolFontAlphabet", "DeclareMathVersion", "DeclareMathSizes", "DeclareMathSymbol", "DeclareMathAccent", "DeclareMathDelimiter",
            "fontencoding", "fontfamily", "fontseries", "fontshape", "selectfont", "fontsize", "baren@fontrequest",
            "glb@settings", "try@load@fontshape", "prepare@family@series@update@kanji",
            "bfseries", "mdseries", "itshape", "slshape", "scshape", "upshape", "normalfont", "rmfamily", "sffamily", "ttfamily",
            "romanencoding", "kanjiencoding", "kanjifamily", "kanjiseries", "kanjishape", "mathversion",
            "AtBeginDocument", "AtEndDocument", "NewHook", "NewReversedHook", "NewHookWithArguments", "NewReversedHookWithArguments",
            "AddToHook", "AddToHookWithArguments", "AddToHookNext", "AddToHookNextWithArguments", "RemoveFromHook",
            "UseOneTimeHook", "UseOneTimeHookWithArguments", "DeclareHookRule", "DeclareDefaultHookRule", "ClearHookRule",
            "ClearHookNext", "baren@addhookcode", "baren@addhookargs", "baren@removehookcode",
            "baren@newsocket", "baren@newsocketplug", "baren@setsocketplug",
            "baren@afterindenttrue", "baren@afterindentfalse", "baren@raggedbottom", "baren@flushbottom", "@afterheading",
            "@startsection", "baren@startsection", "baren@checkempty", "baren@checkonceempty",
            "baren@onceplainfont", "baren@plainfont", "baren@checkplainfolio", "baren@checkoncefolio",
            "settowidth", "settoheight", "settodepth",
            "DeclareKeys", "SetKeys", "ProcessKeyOptions", "DeclareUnknownKeyHandler", "baren@definekeys",
            "baren@setkeys", "baren@setknownkeys", "baren@definekey", "baren@definetlkey", "baren@definetypedkey", "baren@applykey", "baren@applyknownkey",
            "baren@requirekeyvalue", "baren@finalizekeydefault"
        ]
}
