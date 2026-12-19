// LaTeX-derived reset and packaging portions retain LPPL-1.3c-or-later.
// See Notices/LaTeX-command-format.md for original sources and adaptations.

// One live physical frame owns both fields, including persistent writes
// from the header that the footer cannot replay by reinitializing itself.
// Isolated class heads use a different job with no enclosing output scope.
final class RunningPagePacking {
    struct Field {
        let outerDepth: Int
        let colored: Bool
        var boxDepth: Int { outerDepth + (colored ? 2 : 1) }

        enum Boundary { case field, driver, coloredBox }

        func boundary(at depth: Int, horizontalBox: Bool) -> Boundary? {
            if depth == outerDepth { return .field }
            if colored && depth == outerDepth + 1 { return .driver }
            guard horizontalBox, depth == boxDepth else { return nil }
            return colored ? .coloredBox : .field
        }
    }

    var fontUpdates = RunningFontUpdates()
    private let baselineRegister: Int
    let resetTargets: Set<String>
    private(set) var resetAssignment: String?
    private(set) var strutRegisters: Set<Int> = []
    private let colored: Bool
    private(set) var field: Field?

    func beginField(at depth: Int) {
        assert(field == nil)
        field = Field(outerDepth: depth, colored: colored)
    }

    func endField() { field = nil }

    func recordStrut(_ index: Int) { strutRegisters.insert(index) }

    init(baselineRegister: Int, replayParagraph: Bool, colored: Bool, paragraphTarget: String?) {
        self.baselineRegister = baselineRegister
        self.colored = colored
        var targets = Self.resetControls
        if replayParagraph { targets.formUnion(Self.paragraphControls) }
        if colored {
            targets.formUnion(["default@color", "current@color", "set@color", "reset@color",
                               "special", "aftergroup", "XC@display", "XC@default@color",
                               "XC@current@color", "XC@bcolor", "XC@mcolor", "XC@ecolor"])
        }
        if let paragraphTarget {
            // Even a global assignment equal to the outer definition would
            // overwrite the local relaxation shared by the physical fields.
            targets.insert(paragraphTarget)
            targets.formUnion(["noexpand", "par@updaterelative", "parindent@update", "parskip@update",
                               "parfillskip@update", "scr@parindent", "scr@parskip", "scr@parfillskip",
                               "f@parindent", "f@parskip", "f@parfillskip"])
        }
        resetTargets = targets
    }

    // A global assignment of an equal outer meaning still changes the
    // physical frame's reset meaning. Do not infer absence of effects
    // from comparing only the state before and after the field box.
    func recordMeaning(_ target: TeXSymbol, global: Bool) {
        guard global, resetAssignment == nil, let name = target.name, resetTargets.contains(name) else { return }
        resetAssignment = name
    }

    func recordValue(_ name: String, global: Bool) {
        guard global, resetAssignment == nil else { return }
        if Self.valueControls.contains(name)
            || (Self.paragraphControls.contains(name) && resetTargets.contains(name)) {
            resetAssignment = name
        }
    }

    func recordGlue(_ register: GlueRegister, global: Bool) {
        guard global, resetAssignment == nil else { return }
        switch register {
        case .parameter(let name): recordValue(name, global: global)
        case .numbered(let index):
            if index == baselineRegister { recordValue("normalbaselineskip", global: global) }
            else if let name = Self.fieldResetSkips[index] { recordValue(name, global: global) }
        case .muNumbered, .muParameter: break
        }
    }

    func recordSpaceFactor(_ code: UInt32, global: Bool) {
        if global, resetAssignment == nil, [46, 63, 33, 58, 59, 44].contains(code) {
            resetAssignment = "sfcode " + String(code)
        }
    }

    // These resets occur once around the original physical frame, whereas
    // the finite renderer initializes the two isolated field lists. A local
    // definition is restored by its box; a global one cannot be replayed by
    // initializing the second list again, including an equal-value assignment.
    private static let resetControls: Set<String> = [
        "protect", "@typeset@protect", "set@typeset@protect", "label", "index", "glossary", "@gobble",
        "normalfont", "normalfont ", "reset@font", "normalsize", "normalsize ", "normalsfcodes",
        "@parboxrestore", "@arrayparboxrestore", "normalcolor", "let", "relax", "kanjiskip", "xkanjiskip",
        "lineskip", "lineskiplimit", "baselineskip", "hbox", "vbox", "vfil", "box", "dp",
        "hb@xt@", "headheight", "textwidth", "footskip",
        // The adapted @parboxrestore in EngineFloats initializes these
        // controls. Track both sides of its lets: a changed @@par would
        // otherwise replace the first field's saved par meaning at reset.
        "if@nobreak", "if@noskipsec", "par", "iffalse", "@@par",
        "parindent", "parskip", "everypar", "linewidth", "hsize", "@totalleftmargin",
        "leftskip", "rightskip", "parfillskip", "z@",
        "normallineskip", "normallineskiplimit", "normalbaselineskip",
        "tolerance", "hbadness", "emergencystretch", "hfuzz", "vfuzz",
        // normalfont/normalsize also overwrite observable NFSS metadata.
        // Comparing physical font state alone cannot detect a global macro
        // assignment which a repeated reset would erase before the footer.
        "f@encoding", "f@family", "f@series", "f@shape", "f@size", "f@baselineskip", "f@linespread",
        "cf@encoding", "enc@update", "size@update",
        "@currsize", "@listi", "@listI", "baselinestretch", "encodingdefault", "familydefault",
        "seriesdefault", "shapedefault", "rmdefault", "selectfont", "fontsize", "fontencoding",
        "set@fontsize", "@setfontsize", "@nomath", "@@enc@update", "@defaultfamilyhook", "@empty",
        "strutbox", "@height", "@depth", "@width", "@vpt", "@vipt", "@viipt", "@viiipt", "@ixpt",
        "@xivpt", "@xviipt", "@xxpt", "@xxvpt", "@xpt", "@xipt", "@xiipt", "p@", "@plus", "@minus",
        "abovedisplayskip", "abovedisplayshortskip", "belowdisplayskip", "belowdisplayshortskip"
    ]

    // The live paragraph path executes the original array reset and the class's
    // normal-size selector. Neither an equal-value assignment nor an alias
    // must replace one of the temporary frame meanings between the fields.
    private static let paragraphControls: Set<String> = [
        "language", "document@default@language", "@normalcr", "\\", "sloppy", "sloppy ",
        "@newlistfalse", "if@newlist", "@@if@newlist",
        "@rightskip", "@flushglue", "z@skip",
        "@dischyph", "@acci", "@accii", "@acciii", "-", "'", "`", "=", "@resetactivechars",
        "ingather@false", "ifingather@", "inalign@false", "ifinalign@", "default@tag", "tag",
        "dft@tag", "spread@equation", "@spread@equation", "reset@equation", "print@eqnum", "incr@eqnum",
        "@xsetfontsize", "@typesizes", "@currsizeindex", "@adjustvertspacing", "@xp", "@nx",
        "bigskipamount", "medskipamount", "smallskipamount", "jot", "@tempa", "def", "noexpand"
    ]

    // Use storage identities as well as control meanings. A global write of
    // the original outer value still replaces the temporary frame value and
    // must survive the field group in TeX; comparing final values misses it.
    private static let valueControls: Set<String> = [
        "parindent", "hsize", "linewidth", "@totalleftmargin", "lineskiplimit",
        "emergencystretch", "hfuzz", "vfuzz", "tolerance", "hbadness", "everypar",
        "parskip", "leftskip", "rightskip", "parfillskip", "baselineskip", "lineskip",
        "normalbaselineskip", "kanjiskip", "xkanjiskip", "abovedisplayskip", "abovedisplayshortskip",
        "belowdisplayskip", "belowdisplayshortskip"
    ]

    // Include values read by the second field's reset as well as its
    // assignment targets. A numbered write can bypass the original name.
    static let fieldResetSkips = [11: "z@skip", 23: "@flushglue", 24: "smallskipamount",
                                    25: "medskipamount", 26: "bigskipamount", 29: "@rightskip"]
}
