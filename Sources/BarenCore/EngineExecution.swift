// LaTeX-derived definitions are adapted for Baren and remain under LPPL-1.3c-or-later.
// See Notices/LaTeX-format-initialization.md for original sources, changes, and maintenance.
import BarenParagraph
#if os(WASI)
import FoundationEssentials
#else
import Foundation
#endif

extension EngineJob {
    func specialPayload(at token: TeXToken) throws -> String {
        guard engineProfile == .pdfTeX else {
            return try spellTokens(expandList(argument()))
        }
        // pdfTeX still creates a whatsit (which affects box layout), but
        // there is no driver operation to perform for a truly empty list.
        guard try expandList(generalText()).isEmpty else {
            throw fail("DVI specials are unsupported in the pdftex profile", at: token.point)
        }
        return ""
    }

    static let builtins: Set<String> = Set(["RemoveFromHook", "baren@addhookcode", "baren@addhookargs", "baren@removehookcode", "AddToHookNext", "AddToHookNextWithArguments", "ClearHookNext", "baren@usenexthook", "baren@unexposedfloatlist","mark","marks","topmark","firstmark","botmark","splitfirstmark","splitbotmark","topmarks","firstmarks","botmarks","splitfirstmarks","splitbotmarks","unpenalty", "insert", "pagegoal", "pagetotal", "pageshrink", "prevgraf", "IfBlankTF", "baren@atdocument", "baren@include", "baren@setpartlist", "baren@partcurrent", "NewHook", "NewReversedHook", "NewHookWithArguments", "NewReversedHookWithArguments", "DeclareHookRule", "DeclareDefaultHookRule", "ClearHookRule", "UseOneTimeHook", "UseOneTimeHookWithArguments", "AddToHookWithArguments", "UseHookWithArguments", "baren@declaredaccent", "baren@recordlabel", "baren@newsocket", "baren@newsocketplug", "baren@setsocketplug", "baren@checkcitation", "ifvoid", "sffamily", "year", "month", "day", "AddToHook", "UseHook", "time", "char", "fontname", "fontdimen", "font", "unskip", "baren@removeindent", "setbox", "box", "copy", "wd", "ht", "dp", "mag", "baren@onceplainfont", "baren@plainfont", "parshape", "parshapeindent", "parshapelength", "parshapedimen", "settowidth", "settoheight", "settodepth",
        "baren@fpparse", "baren@fpdecimal",
        "baren@executeunknownkey", "baren@checkkeyhook",
        "baren@executepresentkey", "baren@executelegacyunknown",
        "baren@requirekeyvalue",
        "baren@finalizekeydefault",
        "baren@standardoutputpage", "baren@floatpageentry", "baren@checkwaitingcolumn", "baren@clearpage", "vadjust",
        "(",")","mathchoice","over","atop","above","overwithdelims","atopwithdelims","abovewithdelims","overline","underline",
        "displaystyle","textstyle","scriptstyle","scriptscriptstyle",
        "interactionmode", "batchmode", "nonstopmode", "scrollmode", "errorstopmode",
        "sqrt","root","of","sqrtsign","left","right","radical","vrule","lbrace","rbrace","lfloor","rfloor","lceil","rceil",
        "langle","rangle","vert","Vert","|","backslash",
        "sfcode","spacefactor","baren@raggedbottom","baren@flushbottom","baren@afterindenttrue","baren@afterindentfalse","baren@tocmkern","baren@textfont","baren@maybeitalic","leaders","cleaders","xleaders","hbox","hskip","hfilneg","hfil","hfill","hss","kern","leavevmode","addpenalty","baren@coalescevspace","lastskip","lastkern","baren@beginfound","baren@readfound","baren@endfound","baren@packageinput","baren@freezeinput","baren@restoreinput","baren@runfileafter","baren@runtoplevelfileafter","IfFileExists","InputIfFileExists","read","readline","openin","closein","openout","closeout","ifeof","endlinechar","newlinechar","jobname",
        "baren@endcheck","baren@afterlastpage","baren@afteraux","baren@endinfo","baren@afterend","baren@enddocument","baren@opendocument","baren@documententry","baren@checkdocumentend","baren@begindocument","baren@begindocumentend","baren@normalfontsize","newcounter","@definecounter","newcount","@addtoreset","@arabic","@Roman","@roman","@alph","@Alph",
        "pagestyle","thispagestyle","pagenumbering","setcounter","addtocounter","value","thepage","arabic","roman","Roman","alph","Alph",
        "DeclareFixedFont","baren@capturefixedtextfont","baren@selectfontafterrequest","baren@nfssbodyloaded","baren@nfssbodyselected","baren@updatesize","textfont","scriptfont","scriptscriptfont","ttfamily","null","center","endcenter","centering","baren@textcr","tabular","endtabular","baren@begintabular","baren@endtabular","baren@tabularnewline","baren@tabularmath","baren@checkheads","baren@checkempty","baren@checkonceempty","baren@endchapter","secdef","baren@checkfloatquota","baren@float","baren@spanningfloat","baren@endfloatbody","baren@endfloatinner","baren@nofloatregister","baren@packfloat","baren@checklargefloat","baren@finishspan","baren@endfloat","baren@checkcaption","@afterheading","vspace","cleardoublepage","markboth","markright","MakeUppercase","MakeLowercase","@startsection","baren@startsection","baren@beginrunintitle","baren@endrunintitle","baren@pagebreak","baren@endsection","quad","scshape","slshape","itshape","bfseries","mdseries","normalfont","rmfamily","upshape","DeclareOldFontCommand","onecolumn","twocolumn","baren@endcolumnheading","mathchardef","-","vskip","vfil","vfill","penalty","outer","chardef","dimen","dimendef","ifdim","protected","aftergroup","afterassignment","DeclareRobustCommand","MakeRobust","relax","long","par","newpage","clearpage","def","gdef","edef","xdef","let","futurelet","global",
        "errmessage","escapechar","begingroup","endgroup","bgroup","egroup","catcode","makeatletter","makeatother",
        "abovedisplayskip","belowdisplayskip","abovedisplayshortskip","belowdisplayshortskip",
        "toks","toksdef","newtoks","skip","skipdef","newskip","dimexpr","glueexpr","gluestretch","glueshrink","gluestretchorder","glueshrinkorder","count","countdef","advance","multiply","divide","number",
        "baren@uniqueseq","baren@mapseq","baren@mapclistvar","baren@mapstoredclist","baren@mapstoredclistvar","baren@declareconditional","baren@aliasconditional","baren@variantconditional","baren@checkplainfolio","baren@checkoncefolio","baren@seqaccess","baren@seqaccessif","baren@seqputleft","baren@seqgputleft","baren@propkeyval","baren@getprop","baren@getpropif","baren@putprop","baren@gputprop","baren@mapprop","baren@propitem","baren@propin","baren@makevariant","baren@expNV","baren@boolexpr","baren@dimcompare","expanded","baren@documentcommand","baren@copydocumentwrapper","baren@documentbool","baren@ifdocumentcommand","baren@novalue","baren@novaluepredicate","baren@zerointstep","baren@streq","baren@streqv","baren@trimspaces","baren@strcase","baren@strcasef","baren@strcasevf","baren@strlowercase","baren@struppercase","baren@strcasefold","baren@textcaseaux","baren@expnnv","baren@mapclist","baren@defexpanded","DeclareKeys","SetKeys","ProcessKeyOptions","DeclareUnknownKeyHandler","baren@definekey","baren@definetlkey","baren@defineboolkey","baren@definetypedkey","baren@templateregex","baren@setmetakeys","baren@knownkeydefault","baren@executepreparedknownkey","baren@emitwarning","baren@definekeys","baren@setkeys","baren@setknownkeys","baren@applykey","baren@applyknownkey","baren@restorekey","baren@checkfree","baren@csnew","baren@csset","baren@csgset","baren@csnewprotected","baren@cssetprotected","baren@csgsetprotected","baren@explon","baren@exploff","eTeXversion","eTeXrevision","unexpanded","detokenize","pdfcreationdate","scantokens","everyeof","everyhbox","everyvbox","everycr","output","numexpr","string","meaning","romannumeral","if","ifcat","ifcsname","noexpand","expandafter","csname","endcsname","ifcase","ifodd","or","ifhmode","ifvmode","ifmmode","iftrue","iffalse","ifnum","ifdefined","ifx","else","fi",
        "uccode","lccode","uppercase","lowercase","DeclareMathSymbol","DeclareMathAccent","DeclareMathSizes","DeclareMathVersion","DeclareMathDelimiter","array","endarray","baren@arraycr","cr","eqno","leqno","/","DeclareSymbolFont","SetSymbolFont","baren@newsymbolfont","DeclareMathAlphabet","SetMathAlphabet","DeclareSymbolFontAlphabet","baren@mathalphabet","fam","glb@settings","mathversion","mathcode","delcode","DeclareTextSymbol","DeclareTextCommand","DeclareTextCommandDefault","ProvideTextCommand","ProvideTextCommandDefault",
        "DeclareFontEncoding","DeclareFontFamily","DeclareFontShape","fontencoding","fontfamily","fontseries","fontshape","try@load@fontshape",
        "hyphenation","hyphenchar","skewchar","pdfsavepos","pdflastxpos","pdflastypos","discretionary","ClassWarning","ClassWarningNoLine","PackageWarning","PackageWarningNoLine","ClassError","PackageError","@latex@error","@latex@warning","@latex@warning@no@line",
        "@onlypreamble","baren@notpreamble","AtBeginDvi","special","shipout","baren@checkpreamble","baren@pushfilename","baren@popfilename","baren@startfile","baren@finishfilename","AtBeginDocument","AtEndDocument","@ifclasswith","@ifpackagewith",
        "documentclass","LoadClass","usepackage","RequirePackage","NeedsTeXFormat","DeclareRelease","DeclareCurrentRelease","ProvidesClass","ProvidesPackage",
        "@ifdefinable","normalsize","fontsize","selectfont","baren@fontrequest","DeclareOption","ExecuteOptions","ProcessOptions","@unknownoptionerror","OptionNotUsed","PassOptionsToClass","PassOptionsToPackage",
        "LoadClassWithOptions","RequirePackageWithOptions","ProvidesFile","begin","end","@@end","bye","input","endinput","setlength","addtolength","newdimen","newlength","rule","delimiter","the",
        "newenvironment","renewenvironment","baren@endenv","baren@openenv","baren@envignore","newcommand","renewcommand","providecommand","message","typeout","immediate","write",
        "[","]","section","barenheader","href","hyperlink","hypertarget","label","newlabel","ref","pageref","nofiles","addcontentsline","baren@addtocontents","@starttoc","@writefile","indent","noindent","ignorespaces",
        "%","#","$","&","_","{","}"," "
    ]).union(["baren@keyvalerror", "baren@templateflat"]).union(["baren@filename", "baren@filelookup", "baren@keyexists", "baren@clistsanitize", "baren@clistwrap"]).union(["baren@finalisesystem", "baren@loadbackend", "baren@onefile"]).union(["badness", "savingvdiscards", "pagediscards", "splitdiscards", "nullfont", "unkern", "outputpenalty", "maxdeadcycles", "deadcycles", "lastpenalty", "lastnodetype"]).union(conditionalCodes.keys).union(["unless","currentiflevel","currentiftype","currentifbranch","muexpr","gluetomu","mutoglue"]).union(["span","omit","vsplit","vbox","vtop","vcenter","halign","cr","crcr","raise","lower","moveright","moveleft","unhbox","unhcopy","vfilneg","vss","lastbox","hrule","currentgrouptype","currentgrouplevel","unvbox","unvcopy","prevdepth","inputlineno","baren@locrescan","baren@globrescan"]).union(EngineJob.muParameters).union(["muskip","muskipdef","mathop","smash"]).union(MathParser.atomClasses.keys).union(EncodedTextSymbol.named.keys).union(LargeMathOperator.named.keys).union(MathAccent.named.keys).union(MathSymbol.named.keys).union(["qquad","mkern","mskip",",",":",";","!","thinspace","negthinspace","medspace","thickspace","mathchar","mathaccent","limits","nolimits","displaylimits"])

    func isBuiltin(_ name: String) -> Bool {
        if name == "fontcharwd" || name == "pdfprotrudechars" || FontProtrusionCode.primitives.contains(name) {
            return supportsFontCharacterWidth
        }
        if engineProfile == .pdfTeX, name == "pdfcolorstack" || name == "pdfsave" || name == "pdfrestore" || name == "pdfsetmatrix" ||
            name == "pdfcatalog" || name == "pdfdest" || name == "pdfliteral" || name == "pdfobj" ||
            name == "pdflastobj" || name == "pdfpageresources" || name == "pdfximage" ||
            name == "pdflastximage" || name == "pdflastximagepages" || name == "pdfrefximage" ||
            name == "pdfxform" || name == "pdflastxform" || name == "pdfrefxform" { return true }
        if engineProfile.usesPDFTeXPrimitives,
           name == "pdfoutput" || name == "pdffilesize" || name == "pdffilemoddate" || name == "pdfglyphtounicode" ||
           name == "pdftexversion" || name == "pdftexrevision" || name == "pdfstrcmp" ||
           name == "pdfmatch" || name == "pdflastmatch" ||
           PDFTeXIntegerParameters.parameters[name] != nil || Self.pdfAbsoluteConditionCodes[name] != nil { return true }
        if engineProfile.isJapanese && pageProfileActive,
           ["DeclareFixedFont","romanencoding","kanjiencoding","kanjifamily","kanjishape","prepare@family@series@update@kanji"].contains(name) { return true }
        return Self.builtins.contains(name) || (fontProfile == .computerModern && EncodedTextSymbol.commandNames.contains(name))
    }

    func printScaled(_ signed: Int64) -> String {
        TeXDimensionFormat.decimal(signed) + "pt"
    }

    func nextExpanded(deferBranchAt depth: Int? = nil, singleToken: Bool = false, ordinaryExecution: Bool = false) throws -> TeXToken? {
        while let rawToken = try raw(ordinaryExecution: ordinaryExecution) {
            let t = singleToken ? try singleInputToken(rawToken) : rawToken
            if try !expandOne(t, deferBranchAt: depth ?? dimensionBranchDepth) { return t }
        }
        return nil
    }
    func plainDimension(_ tokens: [TeXToken]) throws -> Int64 {
        try scanArgument(tokens) { try readDimension() }
    }
    func scanDimension() throws -> Int64 {
        try scanOptionalEquals()
        return try readDimension()
    }
    func setDimension(_ name: String, _ d: Int64, global: Bool) throws {
        // Finish earlier page-builder events before an explicit assignment
        // replaces the value restored by the standard output routine.
        if document, name == "vsize" || name == "@colht" || name == "@colroom" {
            try synchronizeOutputParameters()
        }
        guard state.dimensions[name] != nil else { throw fail("Undefined length register " + name) }
        guard (-1_073_741_823...1_073_741_823).contains(d) else { throw fail("Dimension overflow") }
        recordRunningPageResetValue(name, global: global)
        if appliedReaderPageFrame, let frame = readerPageFrame {
            if name == "paperwidth" && d != frame.logicalWidth || name == "paperheight" && d != frame.logicalHeight {
                throw fail("Changing the paper size inside a document with a fixed reader layout is unsupported")
            }
            if (global || saved.isEmpty), d != state.dimensions[name],
               name == "textwidth" || name == "textheight" || Self.columnOriginRegisters.contains(name)
                   || (!usesColumnGeometry && name == "leftmargin") {
                throw fail("Changing the page margins inside a document with a fixed reader layout is unsupported")
            }
        }
        if name == "hsize", document || (engineProfile.isJapanese && !preamble) {
            state.paragraph.paragraphMeasureSP = d
            state.paragraph.usesLineSettings = true
            if global {
                for i in saved.indices {
                    saved[i].paragraph.paragraphMeasureSP = d
                    saved[i].paragraph.usesLineSettings = true
                }
            }
            emit(.paragraphParameters(state.paragraph))
        } else if name == "emergencystretch" || name == "hangindent" {
            let key: WritableKeyPath<LineBreakSettings, Int64> = name == "hangindent" ? \.hangingIndentSP : \.emergencyStretchSP
            state.paragraph.lineSettings[keyPath: key] = d
            state.paragraph.usesLineSettings = true
            if global {
                for i in saved.indices {
                    saved[i].paragraph.lineSettings[keyPath: key] = d
                    saved[i].paragraph.usesLineSettings = true
                }
            }
            emit(.paragraphParameters(state.paragraph))
        }
        if engineProfile == .pdfTeX, d != 0 {
            if name == "pdfdestmargin" { try observePDFDestinationFeature(.margin, at: point) }
            if name == "pdflinkmargin" { try observePDFDestinationFeature(.linkMargin, at: point) }
        }
        if engineProfile.usesPDFTeXFormat, name == "pdfpagewidth" || name == "pdfpageheight" {
            let key = name == "pdfpagewidth" ? \PDFMediaRegisters.width : \PDFMediaRegisters.height
            state.explicitPDFMedia[keyPath: key] = d
            if global { for i in saved.indices { saved[i].explicitPDFMedia[keyPath: key] = d } }
            emit(.pdfMedia(axis: name == "pdfpagewidth" ? .width : .height, value: d, global: global))
        }
        recordGeometryAssignment(name, global: global)
        state.dimensions[name] = d
        if global { for i in saved.indices { saved[i].dimensions[name] = d } }
        if name == "vsize", document {
            // A register assignment does not end an open paragraph. The
            // page builder freezes this value when its first box arrives.
            emit(.outputParameter(.verticalPageSize(d), global: global))
        }
        // Inside a standard page action the column is already packed.
        // Its local assignments and kernel reset are observed by TeX's
        // hooks, not new input for the suspended page builder.
        if document, name == "@colht", standardOutputPageContext == nil {
            emit(.outputParameter(.columnHeight(d), global: global))
        }
        if document, name == "@colroom", standardOutputPageContext == nil { emit(.outputParameter(.columnRoom(d), global: global)) }
        if name == "columnseprule" { emit(.columnSeparatorRule(d)) }
        if tracksColumnShipouts, name == "textheight" { markSpanningSettingsChanged(global: global) }
        if usesColumnGeometry, document, Self.columnOriginRegisters.contains(name) {
            emitColumnOrigin()
            return
        }
        if Self.layoutDefaults[name] != nil && !(preamble && ["leftmargin","topmargin"].contains(name)) && !((usesColumnGeometry || appliedReaderPageFrame) && name == "leftmargin") { emit(.dimension(name,d)) }
    }

    func register(_ tokens: [TeXToken], resolveAlias: Bool = false) throws -> String {
        let ts = tokens.filter { $0.symbol.category != 10 }
        guard ts.count == 1, let name = ts[0].symbol.name else { throw fail("Expected one control sequence") }
        return resolveAlias ? primitiveName(ts[0]) ?? name : name
    }
    func definitionTarget(_ t: TeXToken) throws -> TeXSymbol {
        if t.symbol.name != nil { return t.symbol }
        if case .active = t.symbol { return t.symbol }
        throw fail("Expected a control sequence or active character")
    }
    func define(_ command: String, global: Bool, isLong: Bool, isProtected: Bool, isOuter: Bool) throws {
        // Read a parameterless replacement's target and opening brace in
        // one cursor move. Parameter text and split frames keep TeX's scan.
        let pairedTarget = try scanOperandPair(.definitionHead)?.0.symbol
        let target = try pairedTarget ?? definitionTarget(nonspace("macro name"))
        restrictedScanDepth += 1
        defer { restrictedScanDepth -= 1 }
        var template: [TeXToken] = []
        var braceDelimiter: TeXToken?
        if pairedTarget == nil {
            while true {
                let t = try take("macro parameter text")
                if t.symbol.category == 1 {
                    if template.last?.symbol.category == 6 { template.removeLast(); braceDelimiter = t }
                    break
                }
                if t.symbol.category == 2 { throw fail("Unexpected closing brace in definition") }
                template.append(t)
            }
        }
        var parameterMarkers: [TeXSymbol] = []
        var pieces = try macroParameterParts(template, markers: &parameterMarkers)
        if let braceDelimiter { pieces[pieces.count - 1].append(braceDelimiter) }
        let expanding = command == "edef" || command == "xdef"
        var body = expanding ? try expandedListBody(use: .macroReplacement, balanced: true) : try groupBody(storing: true)
        if let braceDelimiter { body.append(braceDelimiter) }
        var macro = TeXMacro(prefix: pieces[0], delimiters: Array(pieces.dropFirst()), body: body, optionalFirst: nil, isLong: isLong, isProtected: isProtected, isOuter: isOuter, parameterMarkers: parameterMarkers)
        try macro.validateDefinition(in: self)
        if currentFloat?.packed == true, target == .control("@currlist"), state.customOutputAt != nil {
            guard command == "xdef", global, !isLong, !isProtected, !isOuter,
                  macro.prefix.isEmpty, macro.delimiters.isEmpty else {
                throw fail("Custom float submission requires an ordinary global list append")
            }
            try transferFloatToClass(macro.body)
        }
        assign(target,.macro(macro),global: global)
    }

    /// Shared by primitive definitions and expl3's explicit parameter-text forms.
    /// Preserve token identity in prefixes and delimiters; only #1 through #9
    /// in consecutive order introduce parameters.
    func macroParameterParts(_ template: [TeXToken], markers: inout [TeXSymbol]) throws -> [[TeXToken]] {
        var pieces: [[TeXToken]] = [[]]
        var i = 0
        while i < template.count {
            let t = template[i]; i += 1
            if t.symbol.category == 6 {
                guard i < template.count, pieces.count <= 9,
                      template[i].symbol == .character(Unicode.Scalar(48 + pieces.count)!, 12) else { throw fail("Macro parameters must be numbered in order") }
                if t.symbol != .character("#", 6) || !markers.isEmpty {
                    if markers.isEmpty { markers = Array(repeating: .character("#", 6), count: pieces.count - 1) }
                    markers.append(t.symbol)
                }
                i += 1; pieces.append([])
            } else { pieces[pieces.count-1].append(t) }
        }
        return pieces
    }
    @discardableResult
    func validateBody(_ body: [TeXToken], parameters: Int, indexLiterals: Bool = false,
                      groups: MacroGroupIndex.Builder? = nil) throws -> [Int: Int]? {
        var literals = indexLiterals ? BranchLiteralIndex(count: body.count) : nil
        var i = 0
        while i < body.count {
            let t = body[i]; i += 1
            if t.symbol.category != 6 {
                literals?.observe(t, at: i - 1)
                groups?.observe(t, at: i - 1)
                continue
            }
            literals = nil
            guard i < body.count else { throw fail("Missing parameter number in macro definition") }
            let key = body[i].symbol; i += 1
            if key.category == 6 {
                groups?.observeParameter(0, marker: t, operand: body[i - 1], offset: i - 2)
                continue
            }
            guard case let .character(digit, 12) = key, (49...57).contains(digit.value), Int(digit.value) - 48 <= parameters else {
                throw fail("Undefined parameter in macro definition")
            }
            groups?.observeParameter(Int(digit.value) - 48, marker: t, operand: body[i - 1], offset: i - 2)
        }
        return literals?.finish(at: body.count)
    }
    func newcommand(_ command: String, global: Bool, inFamilySetup: Bool = false) throws {
        let short = try takeStar()
        let target = TeXSymbol.control(try register(argument()))
        let exists = !availableForDefinition(target)
        if command != "renewcommand" && (command != "providecommand" || !exists) {
            // provide@command tests the complete name. When it delegates
            // to new@command, @ifdefinable drops the first token of the
            // string, even if define@newfont suppressed the escape prefix.
            if inFamilySetup, let name = target.name {
                let checked = TeXSymbol.control(String(name.unicodeScalars.dropFirst()))
                guard availableForDefinition(checked) else {
                    throw fail("Control sequence already defined: " + checked.notation)
                }
                try checkDefinableName(checked)
            } else {
                try checkDefinableName(target)
            }
        }
        if command == "newcommand" && exists { throw fail("Control sequence already defined: " + target.notation) }
        if command == "renewcommand" && !exists { throw fail("Undefined control sequence: " + target.notation) }
        let m = try commandBody(isLong: !short)
        if command == "providecommand" && exists { return }
        // In an NFSS extraction the escape prefix is empty, so the
        // generated optional-argument helper would alias its wrapper.
        guard !inFamilySetup || m.optionalFirst == nil else {
            throw fail("Unsupported optional argument in NFSS family command")
        }
        if command == "DeclareRobustCommand" {
            let hidden = TeXSymbol.control(target.name! + " ")
            installRobust(target, meaning: commandMeaning(m, target: hidden, global: global), global: global)
        } else {
            assign(target, commandMeaning(m, target: target, global: global), global: global)
        }
    }

    // The control sequence named by \csname\string\foo\endcsname is
    // the callable [#1]#2... body of a LaTeX optional-argument command.
    // Classes such as amsart retain this body when they replace the wrapper.
    func commandMeaning(_ macro: TeXMacro, target: TeXSymbol, global: Bool) -> TeXMeaning {
        guard let fallback = macro.optionalFirst, let name = target.name else { return .macro(macro) }
        let escape = (0...255).contains(state.escapeCharacter) ? String(Unicode.Scalar(state.escapeCharacter)!) : ""
        let inner = controlToken(escape + name)
        let open = TeXToken(symbol: .character("[",12), point: point)
        let close = TeXToken(symbol: .character("]",12), point: point)
        var body = macro
        body.prefix = [open]
        body.delimiters[0] = [close]
        body.optionalFirst = nil
        assign(inner.symbol, .macro(body), global: global)
        let wrapper = [controlToken("@protected@testopt"), TeXToken(symbol: target, point: point), inner,
                       TeXToken(symbol: .character("{",1), point: point)] + fallback + [TeXToken(symbol: .character("}",2), point: point)]
        return .macro(TeXMacro(prefix: [], delimiters: [], body: wrapper, optionalFirst: nil))
    }

    func commandBody(isLong: Bool) throws -> TeXMacro {
        var n = 0
        if let arg = try option() {
            let text = try textValue(arg)
            guard let count = Int(text), (0...9).contains(count) else { throw fail("Expected a parameter count between 0 and 9") }
            n = count
        }
        let fallback = n > 0 ? try option() : nil
        let body = try argument()
        var macro = TeXMacro(prefix: [], delimiters: Array(repeating: [], count: n), body: body, optionalFirst: fallback, isLong: isLong)
        // Optional argument wrappers replace the prefix and delimiter,
        // leaving the validated replacement body and its offsets unchanged.
        try macro.validateDefinition(in: self)
        return macro
    }

    // The LaTeX kernel considers \csname-created \relax controls available,
    // while reserving \relax itself and every name starting with "end".
    func availableForDefinition(_ symbol: TeXSymbol) -> Bool {
        if !isDefined(symbol) { return true }
        if case .alias(.control("relax"))? = state.definitions[symbol] { return true }
        return symbol == .control("relax")
    }
    func checkDefinableName(_ symbol: TeXSymbol) throws {
        guard let name = symbol.name, name != "relax", !name.hasPrefix("end") else {
            throw fail("Reserved LaTeX command name: " + symbol.notation)
        }
    }

    func fileArgument() throws -> String {
        try fileArgument(startingWith: expandedOperand("input filename"))
    }

    private func fileArgument(startingWith first: TeXToken) throws -> String {
        if first.symbol.category == 1 { return try filenameText(groupBody()) }
        var current: TeXToken? = first
        var filename = "", quoted = false
        var characters: [TeXToken] = []
        while let token = current {
            guard case let .character(scalar, category) = token.symbol, category != 1, category != 2 else {
                try push([token]); break
            }
            if scalar == "\"" { quoted.toggle() }
            else if category == 10 && !quoted { break }
            else {
                filename.unicodeScalars.append(scalar)
                // A filename receives literal characters, including a TeX
                // parameter character; diagnostic spelling must not double it.
                var literal = token
                literal.symbol = .character(scalar, scalar == " " ? 10 : 12)
                characters.append(literal)
            }
            guard filename.utf8.count <= 1024 else { throw fail("Filename exceeds 1024 bytes") }
            current = try nextExpanded()
        }
        guard !quoted, !filename.isEmpty else { throw fail("Invalid input filename") }
        // pdfTeX filename characters can be UTF-8 octets from an expl3 csname.
        // Decode at the virtual filesystem boundary, without normalizing names.
        return try spellDiagnosticTokens(characters)
    }

    func readLinkURL() throws -> String {
        let original = state.categories
        defer { state.categories = original }
        for c in "#%_~&^$".unicodeScalars { state.categories[c] = 12 }
        let tokens = try expandList(argument())
        var text = ""
        for t in tokens {
            if let s = t.symbol.literal, t.symbol.category != 1 && t.symbol.category != 2 { text += s }
            else if let s = t.symbol.name, ["#","%","_","&","$","{","}"].contains(s) { text += s }
            else { throw fail("Unsupported token in link URL") }
        }
        return text
    }

    func textGroupBoundary() {
        if fontProfile == .computerModern && (document || !measuredGroups.isEmpty || storesBoxWrites) {
            emit(.textBoundary)
        }
    }

    func endGroup(semi: Bool) throws {
        textGroupBoundary()
        if isPackingRunningHead, saved.count == 1, !(afterGroupTokens[1] ?? []).isEmpty {
            throw fail("Aftergroup at the outer running-head box boundary is unsupported")
        }
                if isPackingRunningPageMaterial, let depth = runningPageColorDepth,
           saved.count == depth || (saved.count == depth + 1 && horizontalBoxGroups[saved.count] != nil) {
            // The driver's group must pop the default color. A nested
            // fixed-width field may additionally pop its own local colors.
            let queue = afterGroupTokens[saved.count] ?? []
            guard (saved.count != depth || !queue.isEmpty),
                  queue.allSatisfy({ $0.symbol == .control("reset@color") && !$0.protected && !$0.frozenRelax }),
                  try hasRunningDVIPSColor() else {
                throw fail("Unexpected aftergroup or changed color driver in a running field")
            }
        }
        if isPackingRunningPageMaterial, let depth = runningPageFieldDepth,
           saved.count == depth || (runningPageColorDepth == nil && saved.count == depth + 1 &&
                                    horizontalBoxGroups[saved.count] != nil),
           !(afterGroupTokens[saved.count] ?? []).isEmpty {
            throw fail("Aftergroup at a live running-field boundary is unsupported")
        }
        // A placement in this group can globally consume a slot. Let the
        // builder update saved registers before computing local restores.
        let localQuotas = localFloatQuotaWrites.removeValue(forKey: saved.count)
        let restoringFloatDefaults = localFloatDefaults.remove(saved.count) != nil
        if localQuotas != nil || restoringFloatDefaults { try synchronizeFloatQuotas() }
        guard let previous = saved.popLast() else { throw fail("Unexpected end of group") }
        let group = groups.popLast()
        guard group?.semi == semi else { throw fail("Mismatched group terminator") }
        // The environment lives as long as the group that installed
        // @currenvir. A body collector may consume its end tokens and close
        // the group directly, without running the ordinary environment tail.
        if environmentStack.last?.depth == saved.count + 1 { environmentStack.removeLast() }
        if !refs.labelsInOpenBoxes.isEmpty, let labels = refs.labelsInOpenBoxes.removeValue(forKey: saved.count + 1) {
            refs.boxedLabels.formUnion(labels)
        }
        let deferred = afterGroupTokens.removeValue(forKey: saved.count + 1) ?? []
        // TeX discards tokens saved on the outer output group when fire_up
        // returns. Inner simple/vbox groups still insert theirs normally.
        if group?.kind != .output, !deferred.isEmpty { try push(deferred) }
        if let localQuotas {
            for quota in localQuotas.sorted(by: { $0.rawValue > $1.rawValue }) {
                let index = firstFloatCountRegister - quota.rawValue
                if previous.counts[index] != state.counts[index] {
                    emit(.outputParameter(.remainingFloatCount(quota, previous.counts[index] ?? 0), global: true))
                }
            }
        }
        if localSpanningSettings.remove(saved.count + 1) != nil { spanningSettingsDirty = true }
        if state.explicitPDFMedia.width != previous.explicitPDFMedia.width {
            emit(.pdfMedia(axis: .width, value: previous.explicitPDFMedia.width, global: false))
        }
        if state.explicitPDFMedia.height != previous.explicitPDFMedia.height {
            emit(.pdfMedia(axis: .height, value: previous.explicitPDFMedia.height, global: false))
        }
        // Most groups leave these dictionaries unchanged. Their shared COW
        // storage compares equal without sorting every register name again.
        // Changed registers still restore in the same deterministic order.
        let changed = state.dimensions == previous.dimensions ? [] :
            state.dimensions.keys.filter { state.dimensions[$0] != previous.dimensions[$0] }.sorted()
        let restoreFont = state.font.selections != previous.font.selections
        if localPageUpdates.remove(saved.count + 1) != nil { emit(.restorePageCounter(depth: saved.count + 1)) }
        if state.pageFormat != previous.pageFormat { emit(.pageNumberFormat(previous.pageFormat)) }
        if state.raggedBottom != previous.raggedBottom { emit(.raggedBottom(previous.raggedBottom)) }
        if state.spaceFactorCodes != previous.spaceFactorCodes { emit(.spaceFactorCodes(previous.spaceFactorCodes)) }
        if state.indentAfterHeading != previous.indentAfterHeading { emit(.changeFollowingIndent(previous.indentAfterHeading)) }
        if state.plainFolio != previous.plainFolio { emitPlainFolio(previous.plainFolio, once: false) }
        if state.customOutputAt != previous.customOutputAt {
            if previous.customOutputAt == nil { restoreUnboxedPageSpecials() }
            emit(.outputParameter(.customRoutine(previous.customOutputAt), global: false))
        }
        if state.holdingInserts != previous.holdingInserts {
            emit(.outputParameter(.holdingInserts(previous.holdingInserts), global: false))
        }
        if document, state.dimensions["vsize"] != previous.dimensions["vsize"], let value = previous.dimensions["vsize"] {
            emit(.outputParameter(.verticalPageSize(value), global: false))
        }
        if document, standardOutputPageContext == nil, state.dimensions["@colht"] != previous.dimensions["@colht"],
           let value = previous.dimensions["@colht"] {
            emit(.outputParameter(.columnHeight(value), global: false))
        }
        if document, standardOutputPageContext == nil, state.dimensions["@colroom"] != previous.dimensions["@colroom"],
           let value = previous.dimensions["@colroom"] {
            emit(.outputParameter(.columnRoom(value), global: false))
        }
        if state.unsupportedHead != previous.unsupportedHead { emit(.runningHeadError(previous.unsupportedHead)) }
        if state.pageStyle != previous.pageStyle || state.classHeadID != previous.classHeadID {
            emit(.pageStyle(previous.pageStyle))
            if let id = previous.classHeadID { emit(.classRunningHead(id, once: false)) }
        }
        if state.paragraph != previous.paragraph { emit(.paragraphParameters(previous.paragraph)) }
        if state.pagePenalties != previous.pagePenalties { emit(.pagePenalties(previous.pagePenalties)) }
        let restoredGlues = state.glues == previous.glues ? [] : Self.glueParameterNames.filter {
            Self.layoutDefaults[$0] != nil && state.glues[.parameter($0)] != previous.glues[.parameter($0)]
        }.sorted()
        if state.font.face != previous.font.face { emit(.fontFace(previous.font.face)) }
        let floatGlues = localFloatGlue.removeValue(forKey: saved.count + 1)
        if engineProfile.isJapanese, horizontalBoxGroups[saved.count + 1] != nil || measuredGroups[saved.count + 1] != nil {
            synchronizeJapaneseParagraphSettings(force: true)
            emit(.packCurrentJapaneseBox)
        }
        state = previous
        if restoringFloatDefaults { emitFloatDefaults() }
        if engineProfile.isJapanese {
            synchronizeJapaneseParagraphSettings()
            if let keys = localJapaneseCodes.removeValue(forKey: saved.count + 1) {
                for key in keys.sorted() { emitJapaneseCode(key) }
            }
        }
        for index in (floatGlues ?? []).sorted() { emit(.floatGlue(index, glue(.numbered(index)))) }
        for name in restoredGlues { emit(.verticalGlue(name, glue(.parameter(name)))) }
        if restoreFont && (changed.contains("fontsize") || changed.contains("baselineskip")) {
            emit(.fontSelection(sizeSP: state.dimensions["fontsize"]!, baselineSP: state.dimensions["baselineskip"]!))
        }
        for key in changed where !restoredGlues.contains(key) {
            // Lists have a local indentation register even when the reader owns the physical sheet.
            if (usesColumnGeometry || appliedReaderPageFrame) && key == "leftmargin" { continue }
            if restoreFont && (key == "fontsize" || key == "baselineskip") { continue }
            if key == "columnseprule" { emit(.columnSeparatorRule(state.dimensions[key, default: 0])) }
            if usesColumnGeometry, document, Self.columnOriginRegisters.contains(key) {
                emitColumnOrigin()
            } else if Self.layoutDefaults[key] != nil, let value = state.dimensions[key] {
                emit(.dimension(key,value))
            }
        }
        if let box = horizontalBoxGroups.removeValue(forKey: saved.count + 1) {
            if let alignment = box.leader { emit(.endHorizontalLeader(try scanLeaderGlue(), alignment)) }
            else { emit(.endHorizontalBox(nil)) }
        }
        if let assignment = storedBoxGroups.removeValue(forKey: saved.count + 1) {
            try finishStoredBox(register: assignment.register, global: assignment.global)
        }
        if let measurement = measuredGroups.removeValue(forKey: saved.count + 1) {
            try finishBoxMeasurement(measurement)
        }
    }
    func execute(_ t: TeXToken, allowImmediateImages: Bool = true) throws {
        if t.alignmentEnd {
            guard !globalNext, !longNext, !protectedNext, !outerNext else {
                throw fail("Invalid assignment prefix at end of alignment entry")
            }
            guard let entry = primitiveAlignmentEntry,
                  t.alignmentRead == entry.identifier, !entry.active,
                  let depth = entry.cellGroupDepth,
                  saved.count == depth, groups.last?.kind == .alignment else {
                throw fail("Unclosed group at end of alignment entry")
            }
            textGroupBoundary()
            try endGroup(semi: false)
            entry.cellGroupDepth = nil
            return
        }
        if t.symbol.category == 2, let entry = primitiveAlignmentEntry,
           !entry.replaysTerminator, entry.active, entry.braces < 0 {
            throw fail("Missing row terminator in halign")
        }
        try checkStandardOutputLayerToken(t)
        // This continuation must not consume an assignment prefix or end a
        // text run until it has checked the public update macro. In fallback
        // mode that macro can begin with a different assignment or characters.
        if primitiveName(t) == "baren@updatesize" {
            try checkRunningHeadCommand("baren@updatesize", global: assignmentIsGlobal(globalNext), at: t.point)
            try updateSelectedFontSize()
            return
        }
        if tabularCellDepth != nil, !tabularCellHasMaterial, t.symbol.category != 10 {
            let command = primitiveName(t)
            if command != "end", command != "baren@endtabular", command != "baren@tabularnewline", command != "noalign" {
                tabularCellHasMaterial = true
            }
        }
        if t.frozenRelax { textGroupBoundary(); return }
        if endsTextRunWhenExecuted(t) { textGroupBoundary() }
        var symbol = t.symbol
        if let meaning = getMeaning(t) {
            switch meaning {
            case .tokenRegister, .textFont, .japaneseFont, .dimensionRegister,
                 .skipRegister, .muSkipRegister, .countRegister:
                try checkRunningHeadGlobalAssignment(assignmentIsGlobal(globalNext), at: t.point)
            default: break
            }
            switch meaning {
            case .tokenRegister(let index):
                guard !longNext && !protectedNext && !outerNext else { throw fail("Expected a macro definition after prefix") }
                let global = assignmentIsGlobal(globalNext)
                globalNext = false
                try assignTokenList(index, global: global)
                try finishAssignment()
                return
            case .textFont(let font):
                guard !longNext && !protectedNext && !outerNext else { throw fail("Invalid prefix before a font selection") }
                try selectPhysicalFont(font, global: assignmentIsGlobal(globalNext))
                globalNext = false
                try finishAssignment()
                return
            case .japaneseFont(let font):
                guard !longNext && !protectedNext && !outerNext else { throw fail("Invalid prefix before a font selection") }
                let global = assignmentIsGlobal(globalNext)
                globalNext = false
                if font.vertical { state.japaneseVerticalFont = font } else { state.japaneseHorizontalFont = font }
                if global {
                    for i in saved.indices {
                        if font.vertical { saved[i].japaneseVerticalFont = font } else { saved[i].japaneseHorizontalFont = font }
                    }
                }
                try finishAssignment()
                return
            case .japaneseCharacterConstant(let code):
                guard !globalNext && !longNext && !protectedNext && !outerNext else { throw fail("Invalid prefix before a character") }
                try emitPTeXCode(code, at: t.point)
                return
            case .mathCharacterConstant:
                throw fail("Math character outside a supported math list")
            case .characterConstant(let code):
                guard !globalNext && !longNext && !protectedNext && !outerNext else { throw fail("Invalid prefix before a character") }
                if try writeTXTextSlot(code, at: t.point) || writeAMSTextSlot(code, at: t.point) ||
                    writeNewTXMathSlot(code, at: t.point) { return }
                if try writeEulerTextSlot(code, at: t.point) { return }
                if try writeCorkSlot(code, at: t.point) { return }
                if code == 32 { try writeLiteralSpace(at: t.point) }
                else { try write(String(Unicode.Scalar(code)!), at: t.point) }
                return
            case .dimensionRegister(let index):
                guard !longNext && !protectedNext && !outerNext else { throw fail("Expected a macro definition after prefix") }
                let global = assignmentIsGlobal(globalNext)
                globalNext = false
                try setDimension(.numbered(index), scanDimension(), global: global)
                try finishAssignment()
                return
            case .skipRegister(let index), .muSkipRegister(let index):
                guard !longNext && !protectedNext && !outerNext else { throw fail("Expected a macro definition after prefix") }
                let global = assignmentIsGlobal(globalNext)
                globalNext = false
                try scanOptionalEquals()
                let register: GlueRegister
                if case .muSkipRegister = meaning { register = .muNumbered(index) } else { register = .numbered(index) }
                storeGlue(register, try readGlue(mu: register.isMu), global: global)
                try finishAssignment()
                return
            case .countRegister(let index):
                guard !longNext && !protectedNext && !outerNext else { throw fail("Expected a macro definition after long prefix") }
                let global = assignmentIsGlobal(globalNext)
                globalNext = false
                try assignCount(index,global:global)
                try finishAssignment()
                return
            case .alias(let original): symbol = original
            case .noexpandRelax: symbol = .control("relax")
            case .macro, .undefined: if t.protected { return }
            }
        }
        if actsAsRelaxAfterNoexpand(t) { return }
        if (globalNext || longNext || protectedNext || outerNext), symbol == .control("relax") || symbol.category == 10 { return }
        let isLong = longNext
        let isProtected = protectedNext
        let isOuter = outerNext
        if isLong || isProtected || isOuter {
            guard let name = symbol.name, ["global","long","outer","protected","def","gdef","edef","xdef"].contains(name) else {
                throw fail("Expected a macro definition after long prefix")
            }
            longNext = false
            protectedNext = false
            outerNext = false
        }
        let explicitGlobal = globalNext; globalNext = false
        let global = assignmentIsGlobal(explicitGlobal || symbol.name == "gdef" || symbol.name == "xdef")
        if explicitGlobal {
            let assignments: Set<String> = ["pagegoal","pageshrink","nullfont","fontdimen","hyphenchar","everyeof","everyhbox","everyvbox","everycr","output","pdfpageresources","setbox","wd","ht","dp","fam","uccode","lccode","mathcode","delcode","parshape","mag","mathchardef","read","readline","endlinechar","newlinechar","global","long","outer","protected","chardef","dimen","dimendef","count","countdef","advance","multiply","divide","def","edef","gdef","xdef","let","futurelet","escapechar","catcode","makeatletter","makeatother","sfcode","spacefactor","newdimen","newlength","setlength","addtolength","newcommand","providecommand","renewcommand"]
            guard let name = symbol.name, name == "font" || (engineProfile == .pTeX && name == "kchardef") || assignments.contains(name) || (supportsFontCharacterWidth && FontProtrusionCode.primitives.contains(name)) || Self.interactionModePrimitives.contains(name) || (engineProfile.isJapanese && ["jfam", "kcatcode", "kansujichar", "jfont", "tfont", "font", "kanjiskip", "xkanjiskip", "autoxspacing", "noautoxspacing", "xspcode", "inhibitxspcode", "autospacing", "noautospacing", "prebreakpenalty", "postbreakpenalty", "jcharwidowpenalty"].contains(name)) || ["muskip","muskipdef","thinmuskip","medmuskip","thickmuskip","skip","skipdef","newskip","toks","toksdef","newtoks"].contains(name) || Self.glueParameterNames.contains(name) || isIntegerParameter(name) || state.dimensions[name] != nil else { throw fail("Invalid assignment after global prefix") }
        }
        if symbol == .loaderBoundary { return }
        if let cat = symbol.category {
            switch cat {
            case 4 where tabularCellDepth != nil:
                try finishTabularCell(at: t.point, ending: .column)
            case 1:
                guard saved.count < 512 else { throw fail("Group nesting limit exceeded") }
                textGroupBoundary()
                beginGroup(.simple, semi: false)
            case 2: try endGroup(semi: false)
            case 3:
                // Inside a restricted hbox every shift opens inline math.
                // Looking ahead here would enter an alignment's # body before
                // its template's math group exists (for a plain $#$ template).
                if !horizontalBoxGroups.isEmpty || !measuredGroups.isEmpty {
                    try scanMath(at: t.point, delimiter: .dollar)
                } else {
                    let next = try take("math formula")
                    if mathSymbol(next).category == 3 {
                        let bracket = frames.reversed().compactMap(\.displayDelimiterSite).first
                        try scanMath(at: bracket ?? t.point, delimiter: bracket == nil ? .doubleDollar : .latexBracket)
                    } else {
                        try push([next])
                        try scanMath(at: t.point, delimiter: .dollar)
                    }
                }
            case 16...19:
                if case .character(let scalar, _) = symbol { try emitJapanese(scalar, category: cat, at: t.point) }
            case 10,11,12:
                if case .character(let scalar, _) = symbol, CorkText.slot(for: scalar) != nil {
                    throw fail("Private-use input is not a T1 character slot", at: t.point)
                }
                if cat != 10, case .character(let scalar, _) = symbol,
                   t.spelling == .single, scalar.value <= 255,
                   try writeCorkSlot(Int(scalar.value), at: t.point) { return }
                if case .character(let scalar, _) = symbol, scalar.value > 127,
                   try queueUnicodeTextCommand(scalar, category: cat, at: t.point) { return }
                if cat != 10 && symbol.literal == " " { try writeLiteralSpace(at: t.point) }
                else { try write(symbol.literal!, at: t.point) }
            default: throw fail("Unsupported token " + symbol.notation + " with category " + String(cat))
            }
            return
        }
        if case .active(let c) = symbol {
            // This profile has no implicit active-character definitions.
            throw fail("Undefined active character " + String(c))
        }
        guard let name = symbol.name else { throw fail("Unsupported token " + symbol.notation) }
        try checkRunningHeadCommand(name, global: global, at: t.point)
        try checkGlobalDefinitionsSupport(for: name)
        if fontProfile == .computerModern {
            if let accent = OT1TextAccent.commands[name] {
                try writeOT1Accent(name, mark: accent.slot, combining: accent.combining, at: t.point)
                return
            }
            if let letter = OT1TextAccent.symbols[name] {
                try writeOT1(.init(mark: letter.slot, base: nil, combining: "", baseText: letter.text), at: t.point)
                return
            }
            if let target = EncodedTextSymbol.wrappers[name] {
                try push([TeXToken(symbol: .control(target), point: t.point)])
                return
            }
            if let symbol = EncodedTextSymbol.named[name] {
                try writeEncodedSymbol(symbol, at: t.point)
                return
            }
            if EncodedTextSymbol.composites.contains(name) {
                try writeCompositeTextSymbol(name, at: t.point)
                return
            }
        }
        // Output and alignment callbacks can execute another token before
        // this one returns. Probe commands in kernel order so each handler
        // releases its local storage before trying the next command family.
        let completion = try executeMaterialCommand(name, t, global)
            ?? executeParameterCommand(name, t, global)
            ?? executeDefinitionCommand(name, t, symbol, global: global, explicitGlobal: explicitGlobal,
                isLong: isLong, isProtected: isProtected, isOuter: isOuter)
            ?? executeKernelCommand(name, t, global)
            ?? executeTypesettingCommand(name, t)
            ?? executeDocumentCommand(name, global, explicitGlobal)
            ?? executeExtensionCommand(name, t, symbol, global, allowImmediateImages)
        guard case .checkAssignment = completion else { return }
        if afterAssignmentToken != nil && (Self.primitiveAssignments.contains(name) || Self.glueParameterNames.contains(name) || isIntegerParameter(name) || state.dimensions[name] != nil) {
            try finishAssignment()
        }
    }

    // nil means the next family must be tried. A lowered primitive may
    // still own the pending afterassignment token, so preserve early exits.
    private enum PrimitiveCompletion { case done, checkAssignment }

    private func executeMaterialCommand(_ name: String, _ t: TeXToken, _ global: Bool) throws -> PrimitiveCompletion? {
        switch name {
        case "baren@textfont": try enterInlineTextFont()
        case "baren@maybeitalic": try maybeInsertItalicCorrection(at: t.point)
        case "baren@tocmkern": emit(.horizontalKern(try contentsMathKern(), t.point))
        case "leaders", "cleaders", "xleaders":
            if try !inHorizontalList() {
                if let (glue, leader) = try readVerticalLeader(name, at: t.point),
                   try !queueExplicitOutputNode(.glue(glue, leader: leader), at: t.point) {
                    emit(.verticalLeaders(glue, leader))
                }
                return .done
            }
            let alignment = LeaderAlignment(name)
            let box = try expandedNonRelaxOperand("leader box")
            switch primitiveName(box) {
            case "hbox": try openHorizontalBox(leader: alignment, at: t.point)
            case "box", "copy", "vbox", "vtop", "vsplit", "lastbox":
                try appendStoredLeader(box, alignment: alignment, at: t.point)
            case "hrule", "vrule":
                var height: Int64? = primitiveName(box) == "hrule" ? 26_214 : nil
                var depth: Int64? = primitiveName(box) == "hrule" ? 0 : nil
                while true {
                    // TeX scans this dimension, then replaces it with the
                    // adjusted leader glue width when shipping a rule.
                    if try glueKeyword("width") { _ = try readDimension() }
                    else if try glueKeyword("height") { height = try readDimension() }
                    else if try glueKeyword("depth") { depth = try readDimension() }
                    else { break }
                }
                emit(.horizontalRuleLeader(height: height, depth: depth, glue: try scanLeaderGlue(), t.point))
            default: throw fail("Horizontal leaders require a box or rule")
            }
        case "/": emit(.italicCorrection(t.point))
        case "lower", "raise": try appendShiftedBox(downward: name == "lower", at: t.point)
        case "vsplit":
            if let split = try splitVerticalRegister(at: t.point) { try appendStoredBox(split, at: t.point) }
        case "vbox", "vtop": try appendStoredBox(packVerticalBox(name == "vtop" ? .vtop : .vbox), at: t.point)
        case "kchar" where engineProfile == .pTeX:
            try emitPTeXCode(integer(), at: t.point)
        case "kchardef" where engineProfile == .pTeX:
            let target = try definitionTarget(nonspace("Japanese character command"))
            assign(target, .alias(.control("relax")), global: global)
            try scanOptionalEquals()
            let code = try integer()
            guard (0...255).contains(code) || PTeXCharacters.convert(code, using: "tojis") >= 0 else { throw fail("Invalid pTeX character code") }
            assign(target, .japaneseCharacterConstant(code), global: global)
        case "char":
            let code = try integer()
            if try writeTXTextSlot(code, at: t.point) || writeAMSTextSlot(code, at: t.point) ||
                    writeNewTXMathSlot(code, at: t.point) { return .done }
            if try writeEulerTextSlot(code, at: t.point) { return .done }
            if try writeCorkSlot(code, at: t.point) { return .done }
            let unicode = engineProfile == .pTeX && code > 255 ? PTeXCharacters.convert(code, using: "toucs") : code
            guard let scalar = Unicode.Scalar(unicode) else { throw fail("Invalid or unmapped character code") }
            if engineProfile.isJapanese && code > 255 { try emitJapanese(scalar, at: t.point) }
            else if state.font.isNull && (0...255).contains(code) { try nullCharacter(scalar, at: t.point, space: false) }
            else if code == 32 { try writeLiteralSpace(at: t.point) }
            else if (33...126).contains(code) { try writeScalar(scalar, at: t.point) }
            else { throw fail("Rendering this eight-bit font slot is unavailable") }
        case "insert": try insertColumnFootnote(at: t.point)
        case "setbox": try startStoredBox(global: global, at: t.point)
        case "box", "copy":
            let index = try boxIndex()
            if let box = state.boxes[index] {
                if name == "box" { takeBox(index) }
                try appendStoredBox(box, at: t.point)
            }
        case "lastbox":
            if let box = try takeLastBox(at: t.point) { try appendStoredBox(box, at: t.point) }
        case "moveright", "moveleft":
            throw fail("Horizontal box movement outside a packed vertical list is unsupported", at: t.point)
        case "wd", "ht", "dp":
            let register = try boxIndex()
            try setDimension(.box(register, BoxDimension(rawValue: name)!), scanDimension(), global: global)
            try finishAssignment()
        case "hbox":
            let kind: GroupKind = try inHorizontalList() ? .hbox : .adjustedHBox
            if explicitOutput.hasPending || explicitOutput.tracksListTail || (state.customOutputAt != nil && kind == .adjustedHBox),
               explicitOutput.activeDimensions == nil,
               !scanningInternalVerticalList, !inRestrictedHorizontalBox {
                // Package its body before appending the box and invoking
                // the outer page builder, as TeX's box_end does.
                try appendStoredBox(captureHorizontalBox(kind: kind, at: t.point), at: t.point)
            } else {
                try openHorizontalBox(kind: kind, at: t.point)
            }
        case "hrule": try appendHorizontalRule(at: t.point)
        case "vrule":
            var width: Int64 = 26_214, height: Int64?, depth: Int64?
            while true {
                if try glueKeyword("width") { width = try readDimension() }
                else if try glueKeyword("height") { height = try readDimension() }
                else if try glueKeyword("depth") { depth = try readDimension() }
                else { break }
            }
            emit(.verticalRule(width: width, height: height, depth: depth, t.point))
        case "rule":
            let lift = try option().map { try plainDimension($0) } ?? 0
            let width = try plainDimension(argument())
            let height = try plainDimension(argument())
            guard abs(height + lift) <= 1_073_741_823 else { throw fail("Rule height overflow") }
            emit(.inlineRule(width: width, height: height, raise: lift, t.point))
            emit(.completedNaturalBoxPack)
        case "hskip": emit(.horizontalGlue(try readGlue(), t.point))
        case "hfil", "hfill", "hfilneg", "hss":
            let fil = TeXGluePart(amountSP: name == "hfilneg" ? -65_536 : 65_536, order: name == "hfill" ? 2 : 1)
            emit(.horizontalGlue(TeXGlue(stretch: fil, shrink: name == "hss" ? fil : .init()), t.point))
        case "kern":
            let value = try readDimension()
            if try !queueExplicitOutputNode(.kern(value), at: t.point) { emit(.horizontalKern(value, t.point)) }
        case "pagediscards", "splitdiscards": try appendSavedVerticalDiscards(page: name == "pagediscards", at: t.point)
        case "unvbox","unvcopy": try expandVerticalBox(remove: name == "unvbox", at: t.point)
        case "unhbox","unhcopy": try unpackHorizontalBox(remove: name == "unhbox", at: t.point)
        case "baren@removeindent": emit(.removeParagraphIndent)
        case "unskip":
            try rejectPendingOutputMutation(at: t.point)
            emit(.removeLastGlue(t.point))
        case "unpenalty":
            try rejectPendingOutputMutation(at: t.point)
            emit(.removeLastPenalty(t.point))
        case "unkern":
            try rejectPendingOutputMutation(at: t.point)
            emit(.removeLastKern(t.point))
        case "leavevmode": emit(.leaveVerticalMode(t.point))
        case "baren@coalescevspace": emit(.coalescingVerticalGlue(try scanArgument(argument()) { try readGlue() }))
        case "addpenalty": emit(.addParagraphPenalty(try scanArgument(argument()) { Int64(try integer()) }))
        case "hyphenation": try declareHyphenation()
        case "discretionary": emit(.discretionary(try readDiscretionary(at: t.point), t.point))
        case "-":
            if fontProfile == .bundled { emit(.discretionaryHyphen(t.point)) }
            else { emit(.discretionary(implicitDiscretionary(at: t.point), t.point)) }
        case "pagegoal", "pageshrink": try assignPageDimension(name, value: scanDimension())
        case "prevdepth": emit(.setPreviousDepth(try scanDimension(), t.point))
        case "vskip":
            let value = try readGlue()
            if try !queueExplicitOutputNode(.glue(value), at: t.point) { emit(.addVerticalGlue(value)) }
        case "vfil", "vfill", "vfilneg", "vss":
            let part = TeXGluePart(amountSP: name == "vfilneg" ? -65_536 : 65_536, order: name == "vfill" ? 2 : 1)
            let value = TeXGlue(stretch: part, shrink: name == "vss" ? part : .init())
            if try !queueExplicitOutputNode(.glue(value), at: t.point) { emit(.addVerticalGlue(value)) }
        default: return nil
        }
        return .checkAssignment
    }

    private func executeParameterCommand(_ name: String, _ t: TeXToken, _ global: Bool) throws -> PrimitiveCompletion? {
        switch name {
        case "interactionmode":
            try scanOptionalEquals()
            try setInteractionMode(integer())
        case "batchmode", "nonstopmode", "scrollmode", "errorstopmode":
            try setInteractionMode(Self.interactionModeCommands[name]!)
        case "mag": try scanOptionalEquals(); try setMagnification(Int64(integer()), global: global)
        case "penalty":
            let penalty = Int64(try integer())
            if try !buildExplicitOutput(at: t.point, adding: .penalty(penalty)) { emit(.penalty(penalty, t.point)) }
        case "pdfglyphtounicode" where engineProfile.usesPDFTeXPrimitives:
            try registerPDFGlyphToUnicode()
        case _ where isIntegerParameter(name):
            try scanOptionalEquals()
            try writeIntegerParameter(name, Int64(integer()), global: global)
        case "parshape": try assignParagraphShape(global: global)
        case "baren@endcolumnheading":
            emit(.endColumnHeading)
            try advanceLayoutProbe()
            updateOutputColumnDimensions()
            // A heading can change the defaults for the following body,
            // but its own live quota assignments end with the heading.
            if document, pageProfileActive, !engineProfile.isJapanese, canUpdateFloatQuotas {
                emitFloatDefaults(resetCurrent: true)
            }
        case "onecolumn", "twocolumn": try selectColumns(two: name == "twocolumn")
        case "DeclareOldFontCommand":
            guard canUsePreambleCommands else { throw fail("DeclareOldFontCommand can be used only in the preamble") }
            let target = TeXSymbol.control(try register(argument()))
            let text = try argument()
            let math = try argument()
            let body = [controlToken("@fontswitch")] + braceKeyArgument(text) + braceKeyArgument(math)
            var switcher = TeXMacro(prefix: [], delimiters: [], body: body, optionalFirst: nil, isLong: true)
            try switcher.validateDefinition(in: self)
            installRobust(target, meaning: .macro(switcher), global: global)
        case "uccode", "lccode": try assignCaseCode(upper: name == "uccode", global: global)
        case "uppercase", "lowercase": try changeTokenCase(upper: name == "uppercase")
        case "DeclareMathDelimiter": try declareMathDelimiter()
        case "baren@newsymbolfont": try bindAllocatedSymbolFont()
        case "DeclareSymbolFont", "SetSymbolFont": try declareSymbolFont(name == "SetSymbolFont")
        case "DeclareMathAlphabet", "SetMathAlphabet", "DeclareSymbolFontAlphabet": try declareMathAlphabet(name)
        case "jfam" where engineProfile.isJapanese:
            try scanOptionalEquals()
            state.japaneseMathFamily = try integer()
            if global { for i in saved.indices { saved[i].japaneseMathFamily = state.japaneseMathFamily } }
        case "fam":
            try scanOptionalEquals()
            let index = try integer()
            state.mathFamily = index
            if global { for i in saved.indices { saved[i].mathFamily = index } }
        case "DeclareMathVersion": try declareMathVersion()
        case "mathversion":
            let version = try textArg()
            // The next nested formula uses the new version. amsbsy suppresses
            // the normal math-mode guard with the format's one-argument gobbler.
            if inMathMode, try !hasKernelMeaning(controlToken("@nomath"), named: "@gobble") {
                throw fail("Invalid math version switch: " + version)
            }
            guard mathVersionNames.contains(version) else { throw fail("Invalid math version switch: " + version) }
            state.mathVersion = version
            setTokenMacro("math@version", symbolList(version, point))
            setTokenMacro("glb@currsize", [], global: true)
            if !saved.isEmpty { afterGroupTokens[saved.count, default: []].append(controlToken("glb@settings")) }
        case "glb@settings": try updateGlobalMathFontSettings()
        case "baren@mathalphabet": throw fail("Math alphabet requires math mode")
        case "DeclareMathSizes": try declareMathSizes()
        case "DeclareMathAccent": try declareMathAccent()
        case "DeclareMathSymbol": try declareMathSymbol()
        case "mathcode", "delcode":
            let index = try eightBitCharacterCode()
            try scanOptionalEquals()
            try assignMathCode(integer(), to: index, delimiter: name == "delcode", global: global)
        case "chardef","mathchardef":
            let target = try definitionTarget(nonspace("chardef target"))
            assign(target, .alias(.control("relax")), global: global)
            try scanOptionalEquals()
            let code = try integer()
            let maximum = name == "mathchardef" ? 32767 : 255
            guard (0...maximum).contains(code) else { throw fail("Character code outside 0..." + String(maximum)) }
            assign(target, name == "mathchardef" ? .mathCharacterConstant(code) : .characterConstant(code), global: global)
        case "dimen":
            let index = try countIndex()
            try setDimension(.numbered(index), scanDimension(), global: global)
        case "dimendef":
            let target = try definitionTarget(nonspace("dimendef target"))
            assign(target, .alias(.control("relax")), global: global)
            try scanOptionalEquals()
            assign(target, .dimensionRegister(try countIndex()), global: global)
        case _ where ["skip", "muskip"].contains(name) || Self.glueParameterNames.contains(name) || Self.muParameters.contains(name):
            guard let register = try glueRegister(t) else { throw fail("Expected glue register") }
            try scanOptionalEquals()
            storeGlue(register, try readGlue(mu: register.isMu), global: global)
        case "pdfpageresources" where engineProfile == .pdfTeX:
            try assignTokenList(Self.pdfPageResourcesRegister, global: global)
        case "everyeof", "everyhbox", "everyvbox", "everycr", "output":
            if let index = namedTokenRegister(name) { try assignTokenList(index, global: global) }
        case "toks":
            try assignTokenList(countIndex(), global: global)
        case "toksdef":
            let target = try definitionTarget(nonspace("toksdef target"))
            assign(target, .alias(.control("relax")), global: global)
            try scanOptionalEquals()
            assign(target, .tokenRegister(try countIndex()), global: global)
        case "skipdef", "muskipdef":
            let target = try definitionTarget(nonspace("skipdef target"))
            assign(target, .alias(.control("relax")), global: global)
            try scanOptionalEquals()
            let index = try countIndex()
            assign(target, name == "muskipdef" ? .muSkipRegister(index) : .skipRegister(index), global: global)
        case "count": try assignCount(countIndex(),global:global)
        case "countdef": try countdef(global:global)
        case "advance","multiply","divide": try arithmetic(name,global:global)
        default: return nil
        }
        return .checkAssignment
    }

    private func executeDefinitionCommand(_ name: String, _ t: TeXToken, _ symbol: TeXSymbol,
        global: Bool, explicitGlobal: Bool, isLong: Bool, isProtected: Bool, isOuter: Bool) throws -> PrimitiveCompletion? {
        switch name {
        case "def","gdef","edef","xdef": try define(name,global:global,isLong:isLong,isProtected:isProtected,isOuter:isOuter)
        case "newenvironment","renewenvironment": try defineEnvironment(renew: name == "renewenvironment")
        case "baren@openenv":
            let tokens = try argument()
            try openEnvironment(textValue(tokens), nameTokens: tokens)
        case "baren@envignore": try ignoreSpacesAfterEnvironment()
        case "baren@endenv": try restoreEnvironment()
        case "newcommand","renewcommand","providecommand","DeclareRobustCommand": try newcommand(name,global:global)
        case "futurelet":
            let target = try definitionTarget(nonspace("futurelet target"))
            let source = frames.last
            let savedStart = source?.cursor ?? 0
            let first: TeXToken, lookahead: TeXToken
            if let operands = try scanOperandPair() {
                (first, lookahead) = operands
            } else {
                first = try singleInputToken(take("futurelet continuation"))
                guard !first.alignmentEnd else { throw fail("Inspecting alignment template completion is unsupported") }
                lookahead = try singleInputToken(take("futurelet lookahead"))
                guard !lookahead.alignmentEnd else { throw fail("Inspecting alignment template completion is unsupported") }
            }
            assign(target, meaningForLet(lookahead), global: global)
            // Back up in the same immutable replacement when neither token
            // was split and the frame remains live. Keeping its span lets a
            // following argument reader see the original group boundaries.
            // Real input, alignment reads and frame transitions still push.
            if let source, source === frames.last, source.reader == nil,
               frames.count < 512, allocated <= 5_000_000 - 2, source.optionExecution == nil,
               primitiveAlignmentEntry == nil, nfssBodyAcquisition == nil,
               source.cursor == savedStart + 2, source.cursor < source.tokenCount,
               !first.protected, !lookahead.protected,
               first.spelling != .utf8Scalar && lookahead.spelling != .utf8Scalar {
                source.cursor = savedStart
            } else { try putBackExpanded([first, lookahead]) }
        case "let":
            let target: TeXSymbol
            var next: TeXToken
            if let pair = try scanOperandPair(.letAssignment) {
                target = pair.0.symbol
                next = pair.1
            } else {
                target = try definitionTarget(nonspace("let target"))
                next = try take("let source")
            }
            // TeX skips spacer meanings (including implicit spaces) before
            // the source, but at most one after a literal equals token.
            while isScannedSpace(next) { next = try take("let source") }
            if next.symbol == .character("=", 12) {
                next = try take("let source")
                if isScannedSpace(next) { next = try take("let source") }
            }
            next = try singleInputToken(next)
            assign(target, meaningForLet(next), global: global)
        case "global": globalNext = true; longNext = isLong; protectedNext = isProtected; outerNext = isOuter
        case "long": longNext = true; globalNext = explicitGlobal; protectedNext = isProtected; outerNext = isOuter
        case "protected": protectedNext = true; globalNext = explicitGlobal; longNext = isLong; outerNext = isOuter
        case "outer": outerNext = true; protectedNext = isProtected; globalNext = explicitGlobal; longNext = isLong
        case "aftergroup":
            let token = try take("token after group").storedToken
            if !saved.isEmpty { afterGroupTokens[saved.count, default: []].append(token) }
        case "afterassignment": afterAssignmentToken = try take("token after assignment").storedToken
        case "MakeRobust": try makeRobust()
        case "begingroup","bgroup":
            guard saved.count < 512 else { throw fail("Group nesting limit exceeded") }
            textGroupBoundary()
            beginGroup(name == "begingroup" ? .semiSimple : .simple, semi: name == "begingroup")
        case "endgroup","egroup": try endGroup(semi: name == "endgroup")
        case "baren@afterindenttrue", "baren@afterindentfalse":
            state.indentAfterHeading = name == "baren@afterindenttrue"
            emit(.changeFollowingIndent(state.indentAfterHeading))
        case "baren@raggedbottom", "baren@flushbottom":
            state.raggedBottom = name == "baren@raggedbottom"
            emit(.raggedBottom(state.raggedBottom))
        case "sfcode":
            let code = try categoryOperand().value
            try scanOptionalEquals()
            let value = try integer()
            guard (0...32_767).contains(value) else { throw fail("Space-factor code out of range") }
            recordRunningPageResetSpaceFactor(code, global: global)
            state.spaceFactorCodes[code] = value
            if global { for i in saved.indices { saved[i].spaceFactorCodes[code] = value } }
            emit(.spaceFactorCodes(state.spaceFactorCodes))
        case "spacefactor":
            try scanOptionalEquals()
            let value = try integer()
            guard (1...32_767).contains(value) else { throw fail("Space factor must be in 1...32767") }
            emit(.setSpaceFactor(value, t.point))
        case "lpcode", "rpcode": try assignProtrusionCode(name)
        case "hyphenchar": try assignBodyFontHyphenCharacter()
        case "fontdimen":
            let (number, font) = try textFontParameter(deferBranchAt: nil)
            try assignInterwordParameter(number, for: FontInstance(name: font.name, size: font.size))
        case "nullfont":
            textGroupBoundary()
            state.font.isNull = true
            if global { for i in saved.indices { saved[i].font.isNull = true } }
        case "font" where engineProfile.usesPDFTeXPrimitives:
            try definePhysicalFont(global: global)
        case "font", "jfont", "tfont":
            guard engineProfile.isJapanese else { throw fail("Unsupported font definition") }
            try defineJapaneseFont(name, global: global)
        case "xspcode", "inhibitxspcode":
            guard engineProfile.isJapanese else { throw fail("Undefined control sequence " + symbol.notation) }
            try assignSpacingCode(name, global: global)
        case "prebreakpenalty", "postbreakpenalty", "jcharwidowpenalty":
            guard engineProfile.isJapanese else { throw fail("Undefined control sequence " + symbol.notation) }
            try assignJapaneseBreakPenalty(name, global: global)
            synchronizeJapaneseParagraphSettings()
        case "inhibitglue" where engineProfile.isJapanese:
            emit(.inhibitJapaneseGlue(t.point))
        case "autoxspacing", "noautoxspacing":
            guard engineProfile.isJapanese else { throw fail("Undefined control sequence " + symbol.notation) }
            state.autoMixedSpacing = name == "autoxspacing"
            if global { for i in saved.indices { saved[i].autoMixedSpacing = state.autoMixedSpacing } }
            synchronizeJapaneseParagraphSettings()
        case "autospacing", "noautospacing":
            guard engineProfile.isJapanese else { throw fail("Undefined control sequence " + symbol.notation) }
            state.autoJapaneseSpacing = name == "autospacing"
            if global { for i in saved.indices { saved[i].autoJapaneseSpacing = state.autoJapaneseSpacing } }
            synchronizeJapaneseParagraphSettings()
        case "kanjiskip" where engineProfile.isJapanese, "xkanjiskip" where engineProfile.isJapanese:
            try scanOptionalEquals()
            storeGlue(.parameter(name), try readGlue(), global: global)
        case "yoko" where engineProfile.isJapanese:
            // The supported page and box lists are already horizontal.
            guard !inMathMode, !scanningInternalVerticalList else { throw fail("Improper \\yoko") }
            try advanceLayoutProbe()
            if inRestrictedHorizontalBox {
                guard pageProbe?.atHorizontalBoxStart == true else { throw fail("Use \\yoko at top of list") }
            } else {
                guard verticalBoxLevels.isEmpty, pageProbe?.atPageStart == true else {
                    throw fail("Use \\yoko at top of page")
                }
            }
        case "epTeXinputencoding":
            guard engineProfile.isJapanese else { throw fail("Undefined control sequence " + symbol.notation) }
            // Project inputs have already been decoded as Unicode by the host.
            // Reject a request to reinterpret their original bytes using a legacy codec.
            let encoding = try fileArgument()
            guard ["utf8", "utf-8"].contains(encoding.lowercased()) else {
                throw fail("Unsupported Japanese input encoding: " + encoding)
            }
        case "kcatcode", "kansujichar":
            guard engineProfile.isJapanese else { throw fail("Undefined control sequence " + symbol.notation) }
            try assignJapaneseRegister(name, global: global)
        case "catcode":
            let scalar = try categoryOperand()
            try scanOptionalEquals()
            let cat = try integer()
            guard (0...15).contains(cat) else { throw fail("Category code out of range") }
            state.categories[scalar] = cat
            if global { for i in saved.indices { saved[i].categories[scalar] = cat } }
        case "escapechar":
            try scanOptionalEquals()
            let code = try integer()
            state.escapeCharacter = code
            if global { for i in saved.indices { saved[i].escapeCharacter = code } }
        case "makeatletter", "makeatother":
            let category = name == "makeatletter" ? 11 : 12
            state.categories["@"] = category
            if global { for i in saved.indices { saved[i].categories["@"] = category } }
            // The format macro leaves its trailing relax on the input. A
            // one-argument afterassignment hook must consume that token,
            // not the caller's next source character.
            try push([controlToken("relax")])
            try finishAssignment()
        default: return nil
        }
        return .checkAssignment
    }

    private func executeKernelCommand(_ name: String, _ t: TeXToken, _ global: Bool) throws -> PrimitiveCompletion? {
        switch name {
        case "baren@finalisesystem": try finaliseExplSystem()
        case "baren@standardoutputpage": try executeStandardOutputPageBody()
        case "baren@floatpageentry":
            guard standardOutputPageContext != nil, !inTwoColumns else {
                throw fail("An ordinary single-column page is required for this output action")
            }
        case "vadjust": try appendPackedVerticalAdjustment(at: t.point)
        case "baren@loadbackend": try loadExplBackend()
        case "baren@onefile": try loadConfigurationFile()
        case "documentclass","LoadClass","usepackage","RequirePackage","LoadClassWithOptions","RequirePackageWithOptions":
            try classOrPackage(name)
        case "PassOptionsToClass","PassOptionsToPackage": try passOptions(name)
        case "DeclareOption","ExecuteOptions","ProcessOptions","@unknownoptionerror","OptionNotUsed": try optionCommand(name)
        case "@ifclasswith","@ifpackagewith": try ifFileWith(name)
        case "@onlypreamble":
            preambleOnly.append(try definitionTarget(nonspace("preamble-only command")))
        case "baren@notpreamble": throw fail("Command can be used only in the preamble")
        case "baren@startfile": try startFile()
        case "baren@finishfilename": try finishFilename()
        case "baren@pushfilename": try pushFilename()
        case "baren@popfilename": try popFilename()
        case "baren@checkpreamble":
            guard canUsePreambleCommands else { throw fail("Command can be used only in the preamble") }
        case "AtBeginDocument": try registerDocumentHook(.begin)
        case "AtEndDocument": try registerDocumentHook(.end)
        case "@ifdefinable":
            let nameTokens = try argument()
            guard nameTokens.count == 1 else { throw fail("Expected one definable control sequence") }
            let target = try definitionTarget(nameTokens[0])
            let body = try argument()
            try checkDefinableName(target)
            guard availableForDefinition(target) else { throw fail("Control sequence already defined: " + target.notation) }
            try push(body)
        case "fontsize":
            try checkPackedRobustFontAdapter("fontsize")
            let first = try nonspace("font size")
            try push([first])
            let isSizeMacro: Bool
            if case .macro? = getMeaning(first) { isSizeMacro = true } else { isSizeMacro = false }
            if first.symbol.category != 1 && !(isSizeMacro && pageProfileActive) {
                // A bare dimension (or explicit "=") retains the Baren register syntax.
                // LaTeX accepts one-token macro arguments as well as braced sizes.
                try setDimension("fontsize",scanDimension(),global:global)
            } else {
                guard !global else { throw fail("Global NFSS size requests are unsupported") }
                try push([controlToken("set@fontsize"), controlToken("baselinestretch")])
            }
        case "baren@fontrequest": try requestFont(spread: argument(), size: argument(), baseline: argument())
        case "bfseries", "mdseries", "itshape", "slshape", "scshape", "upshape", "normalfont":
            try selectTextDeclaration(name)
            if name == "normalfont" { try useNamedHook(name) }
            if name == "normalfont", engineProfile.isJapanese, pageProfileActive {
                requestKanjiField("family", value: "mc")
                requestKanjiField("shape", value: "n")
                requestKanjiField("series", value: "m")
                assign(.control("delayed@k@adjustment"), getMeaning(controlToken("@empty")) ?? .undefined, global: false)
                try selectJapaneseClassFonts()
            }
        case "DeclareFixedFont" where engineProfile.isJapanese && pageProfileActive:
            try declareFixedJapaneseFont()
        case "baren@capturefixedtextfont": try captureFixedTextFont()
        case "romanencoding" where engineProfile.isJapanese && pageProfileActive:
            let encoding = try textArg()
            guard !engineProfile.isKanjiEncoding(encoding), !availableForDefinition(.control("T@" + encoding)) else {
                throw fail("Unknown roman font encoding: " + encoding)
            }
            try setTextField("encoding", encoding)
        case "kanjiencoding", "kanjifamily", "kanjishape":
            guard engineProfile.isJapanese && pageProfileActive else { throw fail("Japanese NFSS requires a Japanese document class") }
            let value = try textArg()
            if name == "kanjiencoding", !engineProfile.isKanjiEncoding(value) {
                throw fail("Unknown Japanese font encoding: " + value)
            }
            requestKanjiField(String(name.dropFirst(5)), value: value)
        case "prepare@family@series@update@kanji" where engineProfile.isJapanese && pageProfileActive:
            _ = try textArg()
            requestKanjiField("family", value: try textArg())
        case "DeclareHookRule", "DeclareDefaultHookRule", "ClearHookRule": try setHookRule(command: name)
        case "NewHook", "NewReversedHook", "NewHookWithArguments", "NewReversedHookWithArguments":
            try declareNamedHook(reversed: name.hasPrefix("NewReversed"), withArguments: name.hasSuffix("WithArguments"))
        case "baren@newsocket": try newSocket()
        case "baren@newsocketplug", "baren@setsocketplug": try readSocketPlug(new: name == "baren@newsocketplug")
        case "AddToHookNext", "AddToHookNextWithArguments": try addToNextNamedHook(usesArguments: name == "AddToHookNextWithArguments")
        case "ClearHookNext": try clearNextNamedHook()
        case "baren@usenexthook": try useNextNamedHook()
        case "AddToHook", "AddToHookWithArguments": try addToNamedHook(usesArguments: name == "AddToHookWithArguments")
        case "baren@addhookcode", "baren@addhookargs": try addExplHookCode(usesArguments: name == "baren@addhookargs")
        case "RemoveFromHook", "baren@removehookcode": try removeHookCode(expl: name == "baren@removehookcode")
        case "UseHookWithArguments", "UseOneTimeHookWithArguments":
            try useNamedHook(hookNameArgument(normalized: name == "UseOneTimeHookWithArguments"), fallbackCount: argument(), once: name == "UseOneTimeHookWithArguments")
        case "UseHook": try useNamedHook(hookNameArgument(normalized: false))
        case "baren@runfileafter": try useNamedHook("file/after", compilation: .withLabels)
        case "baren@runtoplevelfileafter": try useNamedHook("file/after", compilation: .topLevelOnly)
        case "UseOneTimeHook": try useNamedHookOnce(hookNameArgument())
        case "baren@partcurrent": try setCurrentInputName(textArg())
        case "baren@include": try includePart()
        case "baren@setpartlist": try setPartList()
        case "sffamily", "rmfamily", "ttfamily":
            try selectTextDeclaration(name)
            try useNamedHook(name)
        case "baren@onceplainfont","baren@plainfont":
            let once = name == "baren@onceplainfont"
            let size = state.dimensions["fontsize", default: 655360]
            recordPlainFolio(.selected(size, state.font.face), once: once, fromFontGroup: true)
        case "baren@checkempty": try selectEmptyPageStyle()
        case "baren@checkonceempty":
            guard let command = try take("one-page style command").symbol.name, command.hasPrefix("ps@") else {
                throw fail("Missing one-page style command")
            }
            try selectEmptyPageStyle(onePageCommand: command)
        case "baren@checkheads": try checkRunningHeads()
        case "baren@endchapter": emit(.chapterHeading(false))
        case "baren@beginrunintitle": emit(.runInHeading(true))
        case "baren@endrunintitle": emit(.runInHeading(false))
        case "null": emit(.emptyBox(t.point))
        case "smash" where !inMathMode:
            try push([controlToken("makesm@sh")])
        case "centering": try centerParagraphs()
        case "center", "endcenter": try outerCenterBoundary(name)
        case "baren@begintabular": try beginTabular(at: t.point)
        case "baren@tabularmath": try scanMath(at: t.point, delimiter: .tabular)
        case "noalign" where tabularCellDepth != nil:
            try insertBetweenTabularRows(at: t.point)
        case "baren@endtabular": try finishTabularCell(at: t.point, ending: .table)
        case "baren@textcr":
            let starred = try takeStar()
            let extra = try option().map { tokens in try scanArgument(tokens) { try readGlue() } }
            emit(.textLineBreak(starred: starred, extra: extra, t.point))
        case "baren@tabularnewline":
            _ = try takeStar()
            let extra = try option().map { value in try scanArgument(value) { try readDimension() } }
            try finishTabularCell(at: t.point, ending: .row(extra))
        default: return nil
        }
        return .checkAssignment
    }

    private func executeTypesettingCommand(_ name: String, _ t: TeXToken) throws -> PrimitiveCompletion? {
        switch name {
        case "baren@checkfloatquota": try checkFloatQuotaContext()
        case "baren@spanningfloat":
            guard !pendingSpanningFloat, currentFloat == nil else { throw fail("Nested spanning float opener") }
            pendingSpanningFloat = true
        case "baren@float":
            try openFloat(at: t.point, spanning: pendingSpanningFloat)
        case "baren@finishspan":
            guard pendingSpanningFloat, currentFloat != nil else {
                throw fail("Spanning float requires a delegated stock opener")
            }
            pendingSpanningFloat = false
        case "baren@endfloatbody":
            guard currentFloat?.packed == false else { throw fail("Unexpected \\@endfloatbox") }
            emit(.endFloatBody)
        case "baren@endfloatinner":
            guard currentFloat?.packed == false else { throw fail("Unexpected \\@endfloatbox") }
            // Aftergroup material sees the closed inner vbox of depth
            // zero, not the depth of the last line inside that vbox.
            emit(.endFloatInner)
        case "baren@nofloatregister":
            throw fail("This float has no inspectable box register")
        case "baren@packfloat":
            guard currentFloat?.packed == false else { throw fail("Unexpected \\@endfloatbox") }
            currentFloat?.packed = true
            emit(.packFloatBox)
        case "baren@checklargefloat":
            // The live class callback must still run for spanning and
            // built-in floats. Their natural height was checked while
            // packing; they have no native current box to inspect.
            if currentFloat?.packed != true || packedFloatRegister != nil || !hasUnrepresentedFloatBinding {
                try push([controlToken("baren@measurefloat")])
            }
        case "baren@endfloat":
            guard !pendingSpanningFloat else { throw fail("Spanning float requires its matching close") }
            try checkClassFloats()
            try validateFloatSubmission()
            currentFloat = nil
            // The inner float box temporarily resets if@nobreak. Read it
            // only after that group has closed and resolve any here placement
            // before a following expansion can observe the old flag.
            let noBreak = sameMeaning(controlToken("if@nobreak"), controlToken("iftrue"))
            emit(.endFloat(noBreak: noBreak))
            // Synchronize live single-column registers. The layout admits
            // vertical calls now, but keeps inline calls on their line.
            // Builtin and two-column floats do not reserve TeX registers.
            if noBreak || (!usesBuiltinDocumentClass && !inTwoColumns) { try advanceLayoutProbe() }
        case "baren@checkcaption":
            if sameMeaning(controlToken("@captype"), controlToken("@undefined")) { throw fail("Caption outside a float") }
        case "secdef": try chapterDispatch()
        case "@afterheading":
            // The format's everypar hook removes the indent when the first
            // paragraph actually starts. A document can replace that hook.
            emit(.afterHeading(indent: true))
            try push([controlToken("@nobreaktrue")])
            state.tokenLists[12] = [controlToken("baren@afterheadingpar")]
        case "vspace":
            let starred = try takeStar()
            let amount = try argument()
            let nativeStar = starred && !usesBuiltinDocumentClass && verticalBoxLevels.isEmpty
                && !inMathMode && !inRestrictedHorizontalBox
            if nativeStar, try inHorizontalList() {
                try push([controlToken("baren@starredadjust")] + braceKeyArgument(amount))
                return .done
            }
            let spacing = try scanArgument(amount) { try readGlue() }
            if nativeStar, let depth = pageProbe?.currentPreviousDepth {
                try appendStarredVerticalSpace(spacing, restoring: depth, at: t.point)
            } else {
                emit(starred ? .nonDiscardableSpace(spacing) : .addVerticalGlue(spacing))
                // Both kernel forms end in a zero skip. A following addvspace
                // sees that final node and retains the requested space.
                emit(.addVerticalGlue(TeXGlue()))
            }
        case "cleardoublepage", "newpage", "clearpage":
            try sectionAwarePageBreak(controlToken(name))
        case "baren@clearpage":
            // This continuation deliberately retains the existing native
            // clear-page operation. It does not emulate an arbitrary change
            // to the kernel's nested newpage call.
            let newPage = controlToken("newpage")
            guard isDefined(newPage.symbol), sameMeaning(getMeaning(newPage), nil,
                          leftSymbol: newPage.symbol, rightSymbol: newPage.symbol) else {
                throw fail("A redefined newpage inside native clearpage is unsupported")
            }
            try sectionAwarePageBreak(controlToken("clearpage"))
        case "baren@pagebreak":
            try performPageBreak(take("page break command"))
        case "mark", "marks":
            guard !storesBoxWrites, !inRestrictedHorizontalBox, tabularCellDepth == nil,
                  !groups.contains(where: { $0.kind == .insertion || $0.kind == .alignment }) else {
                throw fail("A mark inside this boxed paragraph is unsupported")
            }
            let mark = try readMark(name)
            if try !queueExplicitOutputNode(.mark(mark, t.point), at: t.point) { emit(.primitiveMark(mark, t.point)) }
        case "markboth", "markright":
            let left = try name == "markboth" ? runningHeadArgument() : nil
            emit(.formattedRunningMark(left: left, right: try runningHeadArgument(), t.point))
            if sameMeaning(controlToken("if@nobreak"), controlToken("iftrue")) {
                try push([controlToken("ifvmode"), controlToken("nobreak"), controlToken("fi")])
            }
        case "AtBeginDvi":
            if document { try advanceLayoutProbe() }
            guard (pageProbe?.shippedPages ?? 0) == 0 else { throw fail("AtBeginDvi after first page shipout") }
            let material = try argument()
            if try applyPDFStockDriver(material, at: t.point) { break }
            guard firstPageDVIMaterial.count + material.count <= 250_000 else { throw fail("First-page DVI material exceeds token limit") }
            firstPageDVIMaterial += material
        case "shipout": try shipExplicitStoredBox(at: t.point)
        case let name where engineProfile == .pdfTeX && (name == "pdfsave" || name == "pdfrestore" || name == "pdfsetmatrix"):
            guard !isPackingStandardOutputLayer, !isPackingRunningHead else {
                throw fail("PDF graphics state in a running head or shipout layer is unsupported", at: t.point)
            }
            // A vertical whatsit needs its own node in the page builder, with
            // the final glue adjustment and possible transfer to box 255.
            // Only horizontal lists retain the graphics origin through packing.
            guard try inHorizontalList() else {
                throw fail("PDF graphics state requires a horizontal list", at: t.point)
            }
            let operation: GraphicsTransformSpecial.Body
            if name == "pdfsave" { operation = .pdfSave }
            else if name == "pdfrestore" { operation = .end }
            else {
                guard try expandedOperand("PDF matrix").symbol.category == 1 else {
                    throw fail("Expected a braced PDF matrix", at: t.point)
                }
                let payload = try spellTokens(expandList(groupBody()))
                do {
                    operation = try GraphicsTransformSpecial.pdfMatrix(payload, at: t.point)
                } catch {
                    guard !pdfImages.images.isEmpty, payload.utf8.count <= 1024,
                          let matrix = PDFRasterMatrix(payload) else { throw error }
                    operation = .imageMatrix(matrix)
                }
                try observePDFDestinationFeature(.matrix, at: t.point)
            }
            let node = GraphicsTransformSpecial(body: operation, source: t.point)
            emit(.pgfSpecial(PGFSpecial(body: .pageTransform(node), source: t.point), t.point))
        case "pdfliteral" where engineProfile == .pdfTeX:
            guard !isPackingStandardOutputLayer, !isPackingRunningHead, !inMathMode, try inHorizontalList() else {
                throw fail("A PDF drawing literal requires a horizontal list", at: t.point)
            }
            let payload = try expandedPDFText()
            let commands = try PDFDrawing.parse(payload, at: t.point)
            for case .hatch(let id, _) in commands { pdfResources.hatchUses.insert(id) }
            let body = PGFSpecial.Body.pdfLiteral(commands)
            emit(.pgfSpecial(PGFSpecial(body: body, source: t.point), t.point))
        case "pdfcolorstack" where engineProfile == .pdfTeX:
            emit(.colorSpecial(try pdfColorStackSpecial(at: t.point), t.point))
        case "special":
            let payload = try specialPayload(at: t)
            if isPackingHDvipsPageAnchor {
                if let ink = try driverColorSpecial(payload, at: t.point) {
                    emit(.colorSpecial(ink, t.point))
                } else if let marker = try DVIHyperrefSpecial.parse(payload, at: t.point) {
                    emit(.hyperrefSpecial(marker))
                } else {
                    throw fail("Unsupported special in hdvips page anchor", at: t.point)
                }
                break
            }
            if isPackingStandardOutputLayer {
                guard let declaration = try PGFSpecial.layerDeclaration(payload, at: t.point) else {
                    throw fail("Painted or observable material in a standard shipout layer is unsupported")
                }
                // A declaration in a discarded box or an unplaced leader
                // must never become a document prolog. The layer adapter
                // records only nodes that reach its final packed list.
                emit(.pgfSpecial(declaration, t.point))
                break
            }
            if payload.isEmpty {
                guard !isPackingRunningHead, !inMathMode else {
                    throw fail("An empty special in this mode is unsupported", at: t.point)
                }
                if try !queueExplicitOutputNode(.positionedSpecial(.empty, t.point), at: t.point) {
                    emit(.positionedSpecial(.empty, t.point))
                }
            } else if acceptsHDvipsPositions, let value = try DVIHyperrefSpecial.parse(payload, at: t.point) {
                guard !isPackingRunningHead, !inMathMode else {
                    throw fail("A hyperref position in this mode is unsupported", at: t.point)
                }
                if try !queueExplicitOutputNode(.positionedSpecial(.hyperref(value), t.point), at: t.point) {
                    emit(.positionedSpecial(.hyperref(value), t.point))
                }
            } else if let value = try pageSpecial(payload, at: t.point) {
                // A declaration alone does not start a custom page. Leave
                // it on the outer list until a box chooses an output path.
                // A live explicit page already owns its vertical material.
                if try !explicitOutput.hasPending || !queueExplicitOutputNode(.pageSpecial(value), at: t.point) {
                    emit(value.event)
                }
            } else if let instruction = try driverColorSpecial(payload, at: t.point) {
                emit(.colorSpecial(instruction, t.point))
            } else if payload.hasPrefix("PSfile=") {
                emit(.pgfSpecial(try epsSpecial(payload, at: t.point), t.point))
            } else if let instruction = try PGFSpecial.parse(payload, at: t.point) {
                if case .pageTransform(let operation) = instruction.body, !allowsGraphicsTransform(operation) {
                    let kind = operation.body.isScale ? "scale" : "rotation"
                    throw fail("Graphics \(kind) special requires the latex DVI profile", at: t.point)
                }
                emit(.pgfSpecial(instruction, t.point))
            } else {
                throw fail("Unsupported DVI special: " + String(payload.prefix(160)))
            }
        case "@startsection": try startSection(at: t.point)
        case "baren@startsection": try startSection(at: t.point, finishPending: false)
        case "baren@endsection": emit(.endSection)
        case "quad":
            let size = state.dimensions["fontsize"]!
            let width: Int64
            if state.font.isNull { width = 0 }
            else if fontProfile == .computerModern {
                guard let quad = try StockTextFace.select(state.font.face, at: size).metrics.quad(at: size) else {
                    throw fail("Cannot measure the current font quad")
                }
                width = quad
            } else { width = size }
            // LaTeX's text quad is a rigid hskip, so it is a legal line-break
            // location and can be removed by unskip. A kern/box-like gap keeps
            // neighbouring saved boxes together and changes paragraph breaks.
            emit(.horizontalGlue(TeXGlue(widthSP: width), t.point))
        case "baren@declaredaccent":
            let slot = try scanArgument(argument()) { try eightBitCharacterCode() }
            if try textValue([controlToken("cf@encoding")]) == "T1" {
                try writeCorkAccent(mark: UInt8(slot), at: t.point)
                break
            }
            guard let (accent, value) = OT1TextAccent.commands.first(where: { Int($0.value.slot) == slot }),
                  try textValue([controlToken("cf@encoding")]) == "OT1" else {
                throw fail("Unsupported declared text accent in the selected physical encoding")
            }
            try writeOT1Accent(accent, mark: value.slot, combining: value.combining, at: t.point, stockComposites: false)
        case "DeclareTextSymbol","DeclareTextCommand","DeclareTextCommandDefault","ProvideTextCommand","ProvideTextCommandDefault":
            try declareTextCommand(name)
        case "DeclareFontEncoding": try declareFontEncoding()
        case "DeclareFontFamily": try declareFontFamily()
        case "DeclareFontShape": try declareFontShape()
        case "fontseries" where engineProfile.isJapanese && pageProfileActive:
            try checkOmittedBodyFontHelpers(["baren@jpfontseries"])
            try push([controlToken("baren@jpfontseries")])
        case "fontencoding","fontfamily","fontseries","fontshape": try requestFontField(String(name.dropFirst(4)))
        case "try@load@fontshape": try loadFontShape()
        case "selectfont":
            try checkPackedRobustFontAdapter("selectfont")
            try selectFont()
        case "baren@selectfontafterrequest":
            try checkGlobalDefinitionsSupport(for: "selectfont")
            try selectFont(checkSpread: false)
        case "baren@nfssbodyloaded": try completeBodyFontAcquisition()
        case "baren@nfssbodyselected": try finishBodyFontAcquisition()
        case "normalsize": throw fail("The active class has not defined its normal font size")
        case "ClassWarning","ClassWarningNoLine","PackageWarning","PackageWarningNoLine","ClassError","PackageError","@latex@error","@latex@warning","@latex@warning@no@line":
            let origin: String
            if name.hasPrefix("@latex@") { origin = "LaTeX" }
            else { origin = (name.hasPrefix("Class") ? "Class " : "Package ") + (try textArg()) }
            let detail = try diagnosticText(typeout: true)
            if name.hasSuffix("Error") || name == "@latex@error" {
                _ = try argument()
                throw fail(origin + " error: " + detail)
            }
            try recordTranscript(origin + " warning: " + detail)
        default: return nil
        }
        return .checkAssignment
    }

    private func executeDocumentCommand(_ name: String, _ global: Bool, _ explicitGlobal: Bool) throws -> PrimitiveCompletion? {
        switch name {
        case "DeclareRelease","DeclareCurrentRelease": try declareRelease(current: name == "DeclareCurrentRelease")
        case "NeedsTeXFormat": try needsFormat()
        case "ProvidesClass","ProvidesPackage","ProvidesFile": try provides(name)
        case "begin":
            let environmentTokens = try argument()
            let environment = try textValue(environmentTokens)
            if environment != "document" { try beginEnvironment(environment, nameTokens: environmentTokens); return .done }
            try beginDocumentEnvironment()
        case "baren@opendocument": try openDocumentEnvironment()
        case "baren@documententry": try enterDocumentFromMacro()
        case "baren@begindocument":
            guard !document else { throw fail("Document entry can run only once") }
            // A before hook can replace the helper even when the backend was
            // loaded earlier and no new backend callback is registered here.
            try checkHookCompilationValueProtection()
            selectGeometryOutputDriver()
            if pageProfileActive { emit(.classDocument) }
            applyPageGeometry()
            if let frame = readerPageFrame { try applyReaderPageFrame(frame) }
            if pageProfileActive {
                let limits = try floatColumnLimits()
                emit(.floatColumnLimits(limits))
                publishFloatQuotas(.init(top: limits.topCount, bottom: limits.bottomCount, total: limits.totalCount))
            }
            try reportUnusedOptions()
            document = true; preamble = false
            assign(.control("if@noskipsec"), .alias(.control("iffalse")), global: false)
            try push([controlToken("baren@begindocumentend")])
            try startDocumentHook(.begin)
            // A class may choose its body size only through this entry hook.
            // The built-in Baren profile has its own fixed defaults.
            let normal = controlToken("normalsize")
            let resetsClassFont = loader.loaded["baren.cls"] == nil
            if getMeaning(normal) != nil { try push([normal, controlToken("baren@normalfontsize")]) }
            else if resetsClassFont { try push([controlToken("selectfont"), controlToken("baren@normalfontsize")]) }
            else { try push([controlToken("baren@normalfontsize")]) }
            // process@table resets the request even for the default cmr
            // family, without invoking the separate normalfont hook.
            if resetsClassFont { try push([controlToken("baren@documentfontdefaults")]) }
            else if try textValue([controlToken("familydefault")]) != "cmr" {
                try push([controlToken("normalfont")])
            }
            try beginReferences()
        case "baren@endcheck":
            if hasNamedEndHook {
                try push(["clearpage", "baren@afterlastpage", "begingroup", "baren@afteraux", "baren@endinfo",
                          "endgroup", "baren@afterend"].map(controlToken))
            } else {
                try push([controlToken("clearpage")])
            }
        case "baren@afterlastpage":
            flushText()
            try synchronizeFileIO()
            try useNamedHookOnce("enddocument/afterlastpage")
        case "baren@afteraux":
            if refs.writeEnabled { io.writers.removeValue(forKey: 1) }
            try finishContents()
            didFinishContents = true
            try useNamedHookOnce("enddocument/afteraux")
        case "baren@endinfo": try useNamedHookOnce("enddocument/info")
        case "baren@afterend": try useNamedHookOnce("enddocument/end")
        case "baren@begindocumentend":
            snapshotStandardOutputMaximumDepth()
            // A derived class may replace individual header/footer macros after
            // its base class ran pagestyle (for example proc.cls after article).
            if state.pageStyle == .plain { try selectCenteredFolioFont(once: false) }
            if loader.loaded["xcolor.sty"] != nil || loader.loaded["color.sty"] != nil,
               isDefined(.control("default@color")) {
                let name = try textValue([controlToken("default@color")])
                let ink = engineProfile == .pdfTeX ? Self.pdfColorOperands(name)
                    : DVIColorSpecial.parse("color " + name)?.assignedInk
                guard let rgb = ink else {
                    throw fail("Unsupported default page-style ink: " + name)
                }
                emit(.pageStyleRGBInk(rgb))
            }
            if sameMeaning(controlToken("@listfiles"), controlToken("@undefined")) {
                assign(.control("@filelist"), .alias(.control("relax")), global: true)
                assign(.control("@addtofilelist"), getMeaning(controlToken("@gobble")) ?? .undefined, global: true)
            }
            beginningDocument = false
            try useNamedHookOnce("begindocument/end")
        case "baren@normalfontsize":
            let size = state.dimensions["fontsize", default: 655360]
            if sameMeaning(controlToken("document@default@language"), controlToken("m@ne")) {
                assign(.control("document@default@language"), .characterConstant(Int(state.paragraph.language)), global: false)
            }
            normalRunningSize = size
            // Each shape applies its scale to the NFSS request, never to
            // the previous shape's already scaled physical size.
            normalRunningRequestSP = state.font.face.hasDeclaredSize ? (state.font.selectedRequestSP ?? size) : size
            normalRunningFrenchSpacing = state.spaceFactorCodes[46] == 1000
            // The kernel snapshots the current spacing command at document
            // entry only when normalsfcodes has exactly the meaning of @empty.
            // Keeping its meaning (not a call by name) preserves later redefinitions.
            if sameMeaning(controlToken("normalsfcodes"), controlToken("@empty")) {
                let spacing = normalRunningFrenchSpacing ? "frenchspacing" : "nonfrenchspacing"
                assign(.control("normalsfcodes"), getMeaning(controlToken(spacing)) ?? .undefined, global: false)
            }
            emit(.normalFontSize(size))
            emit(.normalRunningFont(try runningFont(at: normalRunningRequestSP).face))
            if state.pageStyle == .headings { try selectSlantedRunningFont() }
        case "@@end":
            throw fail("Direct execution of the TeX end primitive is unsupported")
        case "end":
            if document || !environmentStack.isEmpty || (preamble && hasLocalEnvironmentGroup) {
                let environmentTokens = try argument()
                let environment = try textValue(environmentTokens)
                if environment != "document" { try endEnvironment(environment, nameTokens: environmentTokens); return .done }
                guard environmentStack.isEmpty else { throw fail("Unclosed environment: " + environmentStack.last!.name) }
                try push([controlToken("enddocument"), controlToken("baren@checkdocumentend")])
                try useNamedHook("env/document/end")
            } else {
                done = true
            }
        case "baren@enddocument": try endDocumentFromMacro()
        case "baren@checkdocumentend": throw fail("Document end macro returned without terminating document")
        case "bye": done = true
        case "input":
            // LaTeX chooses its braced wrapper before expanding the filename.
            // A macro that yields {name} still uses primitive input semantics.
            let unexpandedFirst = try nonspace("input filename")
            let latexBracedInput = unexpandedFirst.symbol.category == 1
            try push([unexpandedFirst])
            let first = try expandedOperand("input filename")
            let requested = try fileArgument(startingWith: first)
            let path = try primitiveInputPath(requested) ?? defaultPrimitiveInputPath(requested)
            try readFile(path)
            if latexBracedInput {
                frames.last?.requiresInputReturnAssignments = true
                let hasExtension = requested.split(separator: "/").last?.unicodeScalars.contains(".") == true
                try push(fileListEntry(hasExtension ? requested : path))
            }
        case "endinput":
            // The bytes after the current line are ignored; already tokenized
            // macro replacement lists stay on the input stack.
            if let frame = frames.last(where: { $0.reader != nil }) { frame.reader?.endAfterCurrentLine() }
        case "settowidth", "settoheight", "settodepth": try startBoxMeasurement(name)
        case "newlength":
            let target = TeXSymbol.control(try register(argument()))
            try checkDefinableName(target)
            guard availableForDefinition(target) else { throw fail("Length already defined: " + target.notation) }
            try push([controlToken("newskip"), TeXToken(symbol: target, point: point)])
        case "setlength","addtolength":
            let target = try argument(), quantity = try argument()
            // The LaTeX wrappers concatenate their arguments into one primitive
            // assignment. A register number may therefore start the second
            // argument (e.g. \setlength\skip{\footins 19.5pt plus 12pt}).
            // Preserve remaining tokens, primitive scanning, afterassignment,
            // and the explicit global prefix instead of isolating the value.
            var assignment = explicitGlobal ? [controlToken("global")] : []
            if name == "addtolength" { assignment.append(controlToken("advance")) }
            // The kernel's literal separating space terminates a numbered
            // target such as \dimen0 before a decimal value such as 3pt.
            assignment += target + [TeXToken(symbol: .character(" ", 10), point: point)]
                + quantity + [controlToken("relax")]
            try push(assignment)
            return .done  // The lowered primitive, not this wrapper, consumes afterassignment.
        default: return nil
        }
        return .checkAssignment
    }

    private func executeExtensionCommand(_ name: String, _ t: TeXToken, _ symbol: TeXSymbol, _ global: Bool,
        _ allowImmediateImages: Bool) throws -> PrimitiveCompletion {
        switch name {
        case "errmessage":
            let reason = try diagnosticText(typeout: false, expandWhileScanning: true)
            try recover(fail(transcriptLine(reason), at: t.point))
        case "message":
            try recordTranscript(transcriptLine(diagnosticText(typeout: false, expandWhileScanning: true)))
        case "typeout":
            let tokens = try argument()
            guard saved.count < 512 else { throw fail("Group nesting limit exceeded") }
            beginGroup(.semiSimple, semi: true)
            try recordTranscript(transcriptLine(diagnosticText(tokens: tokens, typeout: true)))
            try endGroup(semi: true)
        case "baren@beginfound": try beginFileContext(textArg())
        case "baren@packageinput", "baren@freezeinput": try prepareFileRead(package: name == "baren@packageinput")
        case "baren@restoreinput": try restoreFileRead()
        case "baren@readfound":
            let logical = try textArg()
            try readFile(logical, conditional: engineProfile == .dvi || engineProfile == .pdfTeX)
        case "baren@endfound": try endFileContext()
        case "IfFileExists","InputIfFileExists": try conditionalInput(load: name == "InputIfFileExists")
        case "openin": try openInputStream()
        case "closein": io.readers.removeValue(forKey: try streamNumber())
        case "read","readline": try readStream(lineMode: name == "readline", global: global)
        case "endlinechar","newlinechar":
            try scanOptionalEquals()
            let key = name == "endlinechar" ? \TeXState.endLineCharacter : \TeXState.newLineCharacter
            let value = try integer()
            state[keyPath: key] = value
            if global { for i in saved.indices { saved[i][keyPath: key] = value } }
        case "pdfdest" where engineProfile == .pdfTeX:
            let id = try scanPDFDestination(at: t.point)
            if try !queueExplicitOutputNode(.destination(id, t.point), at: t.point) {
                emit(.anchor(id, t.point))
            }
        case "pdfcatalog" where engineProfile == .pdfTeX:
            try scanPDFCatalog(at: t.point)
        case "pdfximage" where engineProfile == .pdfTeX: try scanPDFImage(at: t.point)
        case "pdfxform" where engineProfile == .pdfTeX: try scanPDFImageForm(at: t.point)
        case "pdfrefximage" where engineProfile == .pdfTeX: try referencePDFImage(form: false, at: t.point)
        case "pdfrefxform" where engineProfile == .pdfTeX: try referencePDFImage(form: true, at: t.point)
        case "pdfobj" where engineProfile == .pdfTeX:
            try scanPDFObject(immediate: false, at: t.point)
        case "immediate":
            let operand = try expandedOperand("immediate stream operation")
            if let command = primitiveName(operand), ["openout","write","closeout"].contains(command) {
                try outputCommand(command, immediate: true, at: t.point)
            } else if engineProfile == .pdfTeX, primitiveName(operand) == "pdfobj" {
                try scanPDFObject(immediate: true, at: operand.point)
            } else if allowImmediateImages, engineProfile == .pdfTeX, primitiveName(operand) == "pdfximage" {
                try scanPDFImage(at: operand.point, immediate: true)
            } else if allowImmediateImages, engineProfile == .pdfTeX, primitiveName(operand) == "pdfxform" {
                try scanPDFImageForm(at: operand.point, immediate: true)
            } else { try push([operand]) }
        case "openout","write","closeout": try outputCommand(name, immediate: false, at: t.point)
        case "pdfsavepos": try appendSavedPosition(at: t.point)
        case "par":
            if !preamble && horizontalBoxGroups.isEmpty && measuredGroups.isEmpty {
                _ = try buildExplicitOutput(at: t.point)
                emit(.paragraph)
                try resetParagraphShape()
            }
        case "baren@locrescan","baren@globrescan": try rescanTokenList(global: name == "baren@globrescan")
        case "baren@uniqueseq": try uniqueSequenceItems()
        case "baren@mapstoredclist": try mapCommaList(stored: true)
        case "baren@mapstoredclistvar": try mapCommaList(stored: true, assignVariable: true)
        case "baren@checkplainfolio","baren@checkoncefolio": try selectCenteredFolioFont(once: name == "baren@checkoncefolio")
        case "baren@mapclistvar": try mapCommaList(assignVariable: true)
        case "baren@declareconditional": try declareExplConditional()
        case "baren@aliasconditional": try aliasExplConditionals()
        case "baren@variantconditional": try variantExplConditionals()
        case "baren@templateflat": try checkTemplateFlatProperty()
        case "baren@propkeyval": try putPropertyKeyValues()
        case "baren@getprop", "baren@getpropif": try getProperty(conditional: name == "baren@getpropif")
        case "baren@seqaccess", "baren@seqaccessif": try accessSequenceElement(conditional: name == "baren@seqaccessif")
        case "baren@seqputleft", "baren@seqgputleft": try putSequenceLeft(global: name == "baren@seqgputleft")
        case "baren@mapseq": try mapSequenceInline()
        case "baren@putprop", "baren@gputprop": try putProperty(global: name == "baren@gputprop")
        case "baren@mapprop": try mapPropertyInline()
        case "baren@makevariant": try declareExplVariants()
        case "baren@mapclist": try mapCommaList()
        case "baren@defexpanded":
            let mode = try textArg()
            try defineExplFunction(new: mode == "new", global: mode == "global", protected: false, expanded: true)
        case "ProcessKeyOptions": try processKeyOptions()
        case "DeclareUnknownKeyHandler": try declareUnknownKeyHandler()
        case "DeclareKeys", "SetKeys", "baren@definekeys", "baren@setkeys", "baren@setknownkeys":
            try readFormatKeys(declare: name == "DeclareKeys" || name == "baren@definekeys", explicitModule: name.hasPrefix("baren@"), knownOnly: name == "baren@setknownkeys")
        case "baren@definekey": try defineFormatKey()
        case "baren@definetlkey": try registerTokenListKey()
        case "baren@defineboolkey": try registerBooleanKey()
        case "baren@definetypedkey": try registerTypedVariableKey()
        case "baren@templateregex": try matchTemplateAssignmentToken()
        case "baren@setmetakeys": try readMetaFormatKeys()
        case "baren@knownkeydefault": try prepareKnownKeyDefault()
        case "baren@executepreparedknownkey": try executePreparedKnownKey()
        case "baren@executeunknownkey": try executePreparedUnknownKey()
        case "baren@checkkeyhook": try checkKeyAssignmentHook()
        case "baren@executepresentkey": try executePreparedPresentKey()
        case "baren@executelegacyunknown": try executeLegacyUnknownKey()
        case "baren@requirekeyvalue": try requireCurrentKeyValue()
        case "baren@finalizekeydefault": try finalizeCurrentKeyDefault()
        case "baren@emitwarning": try emitExplWarning()
        case "baren@applykey", "baren@applyknownkey": try applyFormatKey(knownOnly: name == "baren@applyknownkey")
        case "baren@restorekey": try restoreKeyContext()
        case "baren@checkfree": try requireFreeExplControl(nonspace("expl3 control sequence"))
        case "baren@documentcommand": try declareDocumentCommand()
        case "baren@copydocumentwrapper": try copyDocumentWrapper()
        case "baren@csnew", "baren@csset", "baren@csgset", "baren@csnewprotected", "baren@cssetprotected", "baren@csgsetprotected":
            try defineExplFunction(new: name.hasPrefix("baren@csnew"), global: name.hasPrefix("baren@csgset"),
                                   protected: name.hasSuffix("protected"))
        case "baren@explon", "baren@exploff": setExplSyntax(name == "baren@explon")
        case "pagestyle", "thispagestyle": try selectPageStyle(once: name == "thispagestyle")
        case "pagenumbering": try selectPageNumberFormat()
        case "setcounter", "addtocounter": try changeCounter(add: name == "addtocounter")
        case "newcounter", "@definecounter": try newCounter(publicCommand: name == "newcounter")
        case "@addtoreset": try linkCounter(textArg(),parent:textArg())
        case "[": try scanMath(at: t.point, delimiter: .bracket)
        case "(": try scanMath(at: t.point, delimiter: .parenthesis)
        case ")": throw fail("Unexpected end of inline math")
        case "]": throw fail("Unexpected end of display math")
        case "section": emit(.heading(try textArg(),t.point))
        case "barenheader": emit(.header(try textArg()))
        case "href", "hyperlink":
            let url = try name == "hyperlink" ? "#" + textArg() : readLinkURL()
            let label = try textArg()
            try observePDFDestinationFeature(.link, at: t.point)
            emit(.link(url,label,t.point))
        case "baren@atdocument":
            if document { try push(argument()) } else { try registerDocumentHook(.begin) }
        case "baren@checkcitation": try checkCitation()
        case "label":
            if document && namedHooks["label"]?.hasContributions == true {
                let argument = try braceKeyArgument(argument())
                try push([controlToken("begingroup")] + hookInvocation("label") + argument
                    + [controlToken("baren@recordlabel")] + argument + [controlToken("endgroup")])
            } else { try defineLabel(at: t.point) }
        case "baren@recordlabel": try defineLabel(at: t.point)
        case "ref","pageref": try typesetReference(page: name == "pageref")
        case "newlabel": try readLabel()
        case "addcontentsline","baren@addtocontents": try captureContents(line: name == "addcontentsline", at: t.point)
        case "@starttoc": try startContents()
        case "@writefile": try routeListRecord()
        case "nofiles":
            refs.writeEnabled = false
            assign(.control("if@filesw"), .alias(.control("iffalse")), global: true)
            assign(.control("makeindex"), .alias(.control("relax")), global: true)
            let swallow = TeXMacro(prefix: [], delimiters: [[],[],[]], body: [], optionalFirst: nil)
            assign(.control("protected@write"), .macro(swallow), global: true)
        case "hypertarget":
            let id = try textArg(), content = try argument()
            try observePDFDestinationFeature(.target, at: t.point)
            emit(.anchor(id,t.point)); try push(content)
        case "indent","noindent": if !preamble || !measuredGroups.isEmpty || storesBoxWrites { emit(.indent(name == "indent", t.point)) }
        case "relax": textGroupBoundary()
        case "ignorespaces":
            var next = try nextExpanded()
            while next?.symbol.category == 10 { next = try nextExpanded() }
            if let next { try push([next]) }
        case " ": emit(state.font.isNull ? .nullSpace(control: true, t.point) : .controlSpace(t.point))
        case "%","#","$","&","_","{","}": try write(name,at:t.point)
        default:
            if state.dimensions[name] != nil { try setDimension(name,scanDimension(),global:global) }
            else { throw fail("Unsupported control sequence " + symbol.notation) }
        }
        return .checkAssignment
    }
}
