// LaTeX-derived definitions are adapted for Baren and remain under LPPL-1.3c-or-later.
// See Notices/LaTeX-command-format.md for original sources, changes, and maintenance.
// l3sys backend selection for the current execution profiles. The driver
// file is real input: selecting a backend never implies that its PDF/PostScript
// operations are supported. Unimplemented operations retain their diagnostic.
extension EngineJob {
    func installExplEngineIdentity() {
        let engine = usesXeTokens ? "xetex" : (engineProfile.isJapanese ? engineProfile.rawValue : "pdftex")
        setTokenMacro("c_sys_engine_str", symbolList(engine, point))
        installExplScratchRegisters()
        // l3names saves the enabled primitive meanings before document input.
        // The existence conditional also works in profiles without dimensions.
        let primitives = ["toks", "escapechar", "lccode", "lowercase", "mathchardef",
                          "fontcharwd", "fontcharht", "fontchardp", "fontcharic", "iffontchar"]
        for name in primitives where isBuiltin(name) {
            assign(.control("tex_" + name + ":D"), .alias(.control(name)), global: true)
        }
        if usesXeTokens {
            for name in Self.xePrimitiveSpellings.sorted() + ["lpcode", "rpcode"] {
                assign(.control("tex_" + name + ":D"), .alias(.control(name)), global: true)
            }
            for name in ["savepos", "lastxpos", "lastypos", "pagewidth", "pageheight"] {
                assign(.control("tex_" + name + ":D"), .alias(.control("pdf" + name)), global: true)
            }
        } else if engineProfile.usesPDFTeXPrimitives {
            let names = engineProfile == .pdfTeX ? DirectPDFPrimitives.names : ["pdfinfo"]
            for name in ["pdfoutput"] + names {
                assign(.control("tex_" + name + ":D"), .alias(.control(name)), global: true)
            }
            for conversion in PDFTeXEscape.allCases {
                // The l3names aliases omit the pdf prefix for these conversions.
                let name = conversion.rawValue
                assign(.control("tex_" + name.dropFirst(3) + ":D"), .alias(.control(name)), global: true)
            }
        }
        if engineProfile.isJapanese {
            // pLaTeX/upLaTeX's pinned formats allocate l3color four counts
            // earlier than pdflatex. Keep integer identity, not a macro value.
            assign(.control("l__color_internal_int"), .countRegister(117), global: true)
            assign(.control("g__color_model_int"), .countRegister(118), global: true)
            // l3names saves each available version primitive before user input.
            for name in UpTeXCharacters.versionPrimitives {
                assign(.control("tex_" + name + ":D"), .alias(.control(name)), global: true)
            }
        }
        // Job execution never enables shell escape. l3sys freezes these
        // branches at initialization, independently of the output driver.
        state.definitions[.control("c_sys_shell_escape_int")] = usesXeTokens ? .characterConstant(0) : .mathCharacterConstant(0)
        for name in ["sys_if_shell", "sys_if_shell_restricted", "sys_if_shell_unrestricted"] {
            installExplSystemConditional(name, matching: false, global: false)
        }
        for name in ["pdftex", "ptex", "uptex", "luatex", "xetex"] {
            installExplSystemConditional("sys_if_engine_" + name, matching: name == engine, global: false)
        }
    }

    private func installExplSystemConditional(_ name: String, matching: Bool, global: Bool) {
        for (suffix, yes, no) in [(":TF", "@firstoftwo", "@secondoftwo"),
                                   (":T", "@firstofone", "@gobble"),
                                   (":F", "@gobble", "@firstofone"),
                                   ("_p:", "c_true_bool", "c_false_bool")] {
            assign(.control(name + suffix), getMeaning(controlToken(matching ? yes : no))
                   ?? .alias(.control(matching ? yes : no)), global: global)
        }
    }

    private func checkExplSystemAssignmentContext() throws {
        guard state.globalDefinitions == 0, afterAssignmentToken == nil else {
            throw fail("Backend initialization with globaldefs or pending afterassignment is unsupported")
        }
    }

    func finaliseExplSystem() throws {
        try checkExplSystemAssignmentContext()
        let direct = engineProfile == .pdfTeX && !usesXeTokens
        setTokenMacro("c_sys_output_str", symbolList(direct ? "pdf" : "dvi", point), global: true)
        installExplSystemConditional("sys_if_output_dvi", matching: !direct, global: true)
        installExplSystemConditional("sys_if_output_pdf", matching: direct, global: true)
        // l3sys treats XDV as DVI output but selects the XeTeX driver.
        var selected = usesXeTokens ? "xetex" : (direct ? "pdftex" : "dvips")
        let classOptions = controlToken("@classoptionslist")
        if isDefined(classOptions.symbol), primitiveName(classOptions) != "relax" {
            let tokens = try explVariableValue(classOptions)
            // clist_map_inline:Nn reads an already stored comma list: remove
            // one enclosing group from each item, but preserve its spaces.
            // In particular {dvipdfmx} selects the driver and ` dvipdfmx `
            // does not. Normalizing it like literal n input changes selection.
            for field in splitKeys(tokens, on: ",", trim: false) {
                let option = keyValue(field)
                let key = try spellTokens(option)
                let choice: String?
                switch key {
                case "dvips", "dvipdfmx", "dvisvgm": choice = key
                case "pdftex": choice = "pdfmode"
                case "xetex": choice = "xdvipdfmx"
                default: choice = nil
                }
                if let choice {
                    selected = choice
                    try consumeExplBackendOption(option)
                }
            }
        }
        let tokens = selected.unicodeScalars.map {
            TeXToken(symbol: .character($0, 11), point: point)
        }
        setTokenMacro("g__sys_backend_tl", tokens, global: true)
    }

    func loadExplBackend() throws {
        let request = try argument()
        let current = controlToken("c_sys_backend_str")
        if isDefined(current.symbol), primitiveName(current) != "relax" {
            // Vn comparison does not expand the caller's argument. Empty is an
            // error after initial selection; sys_ensure_backend: is the no-op
            // entry point intended for already initialized jobs.
            guard try spellTokens(explVariableValue(current)).utf8.elementsEqual(spellTokens(request).utf8) else {
                throw fail("Backend configuration already set")
            }
            return
        }
        try checkExplSystemAssignmentContext()
        if request.contains(where: { $0.symbol.category != 10 }) {
            setTokenMacro("g__sys_backend_tl", request, global: true)
        }
        let selected = try spellTokens(explVariableValue(controlToken("g__sys_backend_tl")))
        if usesXeTokens {
            if selected == "xdvipdfmx" {
                setTokenMacro("g__sys_backend_tl", symbolList("xetex", point), global: true)
            } else if selected != "xetex" && selected != "dvisvgm" {
                throw fail("Backend request inconsistent with XeTeX execution: " + selected)
            }
        } else if engineProfile == .pdfTeX {
            if selected == "pdfmode" {
                setTokenMacro("g__sys_backend_tl", symbolList("pdftex", point), global: true)
            } else if selected != "pdftex" {
                throw fail("Backend request inconsistent with direct pdfTeX execution: " + selected)
            }
        } else if !["dvips", "dvipdfmx", "dvisvgm"].contains(selected) {
            throw fail("Backend request inconsistent with DVI execution: " + selected)
        }
        // The check is a Vn string comparison, but str_const:Ne expands the
        // accepted token list afterwards. Active characters can distinguish
        // those steps: an active v in dvips may expand to x in the file name.
        let constant = try spellTokens(expandList([controlToken("g__sys_backend_tl")], use: .expandedText))
        setTokenMacro("c_sys_backend_str", symbolList(constant, point), global: true)
        let open = TeXToken(symbol: .character("{", 1), point: point)
        let close = TeXToken(symbol: .character("}", 2), point: point)
        try push([controlToken("__kernel_sys_configuration_load:n"), open]
                 + symbolList("l3backend-", point) + [current, close])
    }
}
