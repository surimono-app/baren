// LaTeX-derived definitions are adapted for Baren and remain under LPPL-1.3c-or-later.
// See Notices/LaTeX-command-format.md for original sources, changes, and maintenance.
// expl3 syntax changes are local TeX assignments. An enclosing package's
// syntax mode is restored after each nested class or package returns.
extension EngineJob {
    static let explCategories: [(Unicode.Scalar, Int)] = [
        ("\t", 9), (" ", 9), ("\"", 12), (":", 11),
        ("^", 7), ("_", 11), ("|", 12), ("~", 10)
    ]

    // Keep a nested preamble braced while reading it. Exposing a bare
    // alignment tab here would prematurely end the enclosing math cell.
    func countTableColumns() throws {
        let tokens = try argument()
        var depth = 0, columns = 1
        for (index, token) in tokens.enumerated() {
            if index % Self.cancellationInterval == 0 { try JobDeadline.check() }
            switch token.symbol.category {
            case 1: depth += 1
            case 2: depth -= 1
            case 4 where depth == 0 && token.symbol == .character("&", 4): columns += 1
            default: break
            }
        }
        try push([controlToken("tl_gset:Nn"), controlToken("g__tbl_table_cols_tl")]
                 + braceKeyArgument(symbolList(String(columns), point)))
    }

    // The kernel gives \ExplSyntaxOff a new definition on the first
    // activation. A \let copies those particular assignments, even when
    // invoked outside this group or during another activation.
    private func defineSyntaxOff(_ body: [TeXToken]) {
        var macro = TeXMacro(prefix: [], delimiters: [], body: body, optionalFirst: nil)
        macro.isLong = true
        macro.isProtected = true
        assign(.control("ExplSyntaxOff"), .macro(macro), global: false)
    }

    private func saveSyntax() {
        let categories = Self.explCategories.map { state.categories[$0.0] }
        state.explSyntax = (categories, state.endLineCharacter)
        var body: [TeXToken] = []
        for ((scalar, _), category) in zip(Self.explCategories, categories) {
            body.append(controlToken("tex_catcode:D"))
            body += symbolList("\(scalar.value)=\(category)", point)
            body.append(controlToken("scan_stop:"))
        }
        body.append(controlToken("tex_endlinechar:D"))
        body += symbolList("=\(state.endLineCharacter)", point)
        body.append(controlToken("scan_stop:"))
        body.append(controlToken("baren@exploff"))
        defineSyntaxOff(body)
    }

    func finishExplSyntax() {
        state.explSyntax = nil
        assign(.control("l__kernel_expl_bool"), .characterConstant(0), global: false)
        defineSyntaxOff([])
    }

    func setExplSyntax(_ enabled: Bool) {
        if enabled {
            if state.explSyntax == nil { saveSyntax() }
            for (scalar, category) in Self.explCategories { state.categories[scalar] = category }
            state.endLineCharacter = 32
            assign(.control("l__kernel_expl_bool"), .characterConstant(1), global: false)
        } else if let (categories, endLine) = state.explSyntax {
            // Filename hooks need to switch immediately, before scanning
            // their arguments. No user tokens run between these assignments.
            for (pair, old) in zip(Self.explCategories, categories) { state.categories[pair.0] = old }
            state.endLineCharacter = endLine
            finishExplSyntax()
        }
    }

    func stringCase(variable: Bool, success: Bool, fallback: Bool) throws {
        let subject = try spellTokens(argument())
        let pairs: [TeXToken]
        if variable {
            let token = try nonspace("string case variable")
            guard case .macro(let value)? = getMeaning(token), value.prefix.isEmpty && value.delimiters.isEmpty else {
                throw fail("Expected a token list containing string cases")
            }
            pairs = try replacingParameters(in: value.body.tokens(in: self), arguments: [])
        } else { pairs = try argument() }
        let matched = success ? try argument() : []
        let otherwise = fallback ? try argument() : []
        let result = try scanArgument(pairs) {
            var selected: [TeXToken]?
            while let first = try raw() {
                if first.symbol.category == 10 { continue }
                try push([first])
                let candidate = try spellTokens(argument()), value = try argument()
                if selected == nil && candidate.utf8.elementsEqual(subject.utf8) { selected = value }
            }
            // An empty replacement is still a match. Its continuation
            // belongs after the selected value and is expanded with it.
            return selected.map { $0 + matched } ?? otherwise
        }
        try push(result)
    }

    func explVariableValue(_ token: TeXToken) throws -> [TeXToken] {
        if case .macro(let macro)? = getMeaning(token),
           macro.prefix.isEmpty && macro.delimiters.isEmpty && macro.documentArguments == nil {
            return try replacingParameters(in: macro.body.tokens(in: self), arguments: [])
        }
        guard isDefined(token.symbol) else { throw fail("Undefined expl3 variable: " + token.symbol.notation) }
        return try scanArgument([token]) { try theTokens(at: token.point) }
    }

    func rescanTokenList(global: Bool) throws {
        let target = try definitionTarget(nonspace("target token list"))
        let spelling = try spellTokens(argument())
        let origin = point
        let separator = usesXeTokens ? try xePseudoSeparator(in: spelling) : state.newLineCharacter
        let multiline = spelling.unicodeScalars.contains { Int($0.value) == separator }
        var text = ""
        for scalar in spelling.unicodeScalars {
            if Int(scalar.value) == separator { text.append("\n") }
            else { text.unicodeScalars.append(scalar) }
        }
        // A category-11 or -12 sentinel preserves spaces at the beginning and
        // end of a single-line rescan. Its character is discarded after lexing.
        let marker = (39...126).compactMap(Unicode.Scalar.init).first { [11, 12].contains(state.categories[$0]) }
        if !multiline, let marker { text = String(marker) + text + String(marker) }
        guard text.utf8.count <= ProjectInputs.fileLimit else { throw fail("Rescanned token list exceeds input limit") }
        try chargeInput(text.utf8.count, for: .rescan)
        let reader = TeXReader(file: origin.file, text: text, firstLine: origin.line, xeTokens: usesXeTokens)
        var tokens: [TeXToken] = []
        while let token = try reader.next(categories: state.categories, endLineCharacter: multiline ? state.endLineCharacter : -1) {
            tokens.append(token)
            guard tokens.count <= 250_000 else { throw fail("Rescanned token list exceeds token limit") }
        }
        if !multiline, let marker {
            guard tokens.first?.symbol.literal == String(marker) else { throw fail("Missing initial rescan delimiter") }
            // l3kernel recognizes its final delimiter by token identity. After a
            // comment this can be the same token supplied by the user. A token
            // absorbed by a control word or symbol stays part of that name.
            if tokens.count > 1, tokens.last?.symbol.literal == String(marker) {
                tokens.removeLast()
            }
            tokens.removeFirst()
        }
        try endGroup(semi: true)
        let body = tokens.flatMap { $0.symbol.category == 6 ? [$0, $0] : [$0] }
        assign(target, .macro(TeXMacro(prefix: [], delimiters: [], body: body, optionalFirst: nil)), global: global)
    }

    func selectStringBranch(variable: Bool) throws {
        let left = try variable ? explVariableValue(nonspace("string variable")) : argument()
        let right = try argument()
        // TeX compares the spelling byte for byte, including control-word spaces.
        // Swift String equality would fold canonically equivalent Unicode scalars.
        let matches = try spellTokens(left).utf8.elementsEqual(spellTokens(right).utf8)
        try push([controlToken(matches ? "@firstoftwo" : "@secondoftwo")])
    }

    func requireFreeExplControl(_ token: TeXToken) throws {
        let symbol = try definitionTarget(token)
        if isDefined(symbol) && primitiveName(token) != "relax" {
            throw fail("Control sequence already defined: " + symbol.notation)
        }
    }

    func defineExplFunction(new: Bool, global: Bool, protected: Bool, expanded: Bool = false) throws {
        let token = try nonspace("expl3 function name")
        let symbol = try definitionTarget(token)
        guard let name = symbol.name, let colon = name.firstIndex(of: ":") else {
            throw fail("Missing colon in expl3 function signature")
        }
        if new { try requireFreeExplControl(token) }
        let signature = name[name.index(after: colon)...]
        guard signature.count <= 9 && signature.allSatisfy({ "NnTF".contains($0) }) else {
            throw fail("Invalid base function signature: " + name)
        }
        let input = try argument()
        let body = expanded ? try expandList(input, use: .macroReplacement) : input
        try validateBody(body, parameters: signature.count)
        let fn = TeXMacro(prefix: [], delimiters: Array(repeating: [], count: signature.count),
                          body: body, optionalFirst: nil, isLong: true, isProtected: protected)
        assign(symbol, .macro(fn), global: global || new)
    }

    // l3str. The o argument expands once before the ordinary nn lookup.
    static let explStringCaseDefinitions = #"""
    \ExplSyntaxOn
    \let\str_case:nnTF\baren@strcasetf
    \long\def\str_case:nnT#1#2#3{\str_case:nnTF{#1}{#2}{#3}{}}
    \def\str_case:on{\exp_args:No\str_case:nn} \def\str_case:onT{\exp_args:No\str_case:nnT}
    \def\str_case:onF{\exp_args:No\str_case:nnF} \def\str_case:onTF{\exp_args:No\str_case:nnTF}
    \ExplSyntaxOff
    """#

    // Aliases and one-step expansion from l3basics/l3expan. The protected
    // wrappers survive edef/write expansion. See Notices/LaTeX-command-format.md.
    static let explSyntaxDefinitions = #"""
    \protected\def\ExplSyntaxOn{\baren@explon}
    \protected\long\def\ExplSyntaxOff{}
    \protected\def\ProvidesExplPackage{\@expl@provides@file@@Nnnnnn\ProvidesPackage{Package}}
    \protected\def\ProvidesExplClass{\@expl@provides@file@@Nnnnnn\ProvidesClass{Document Class}}
    \protected\def\ProvidesExplFile{\@expl@provides@file@@Nnnnnn\ProvidesFile{File}}
    \protected\long\def\@expl@provides@file@@Nnnnnn#1#2#3#4#5#6{%
      \ifnum0\ifdefined#11\fi\ifx\relax#1\else1\fi=11
        \expandafter#1%
      \else\@expl@provides@generic@@wnnw{#2}\fi
      {#3}[{#4 \ifx\relax#5\relax\else\@expl@provides@file@@N#5\space\fi #6}]%
      \ExplSyntaxOn}
    \long\def\@expl@provides@file@@N#1{v\if#1v\else#1\fi}
    \protected\long\def\@expl@provides@generic@@wnnw#1\fi#2[#3]{\immediate\write-1{#1: #2 #3}}
    \ExplSyntaxOn
    \let\tex_catcode:D\catcode \let\tex_endlinechar:D\endlinechar \let\tex_edef:D\edef \let\tex_xdef:D\xdef
    \let\__kernel_tl_gset:Nx\tex_xdef:D
    \let\__kernel_exp_not:w\unexpanded
    \let\tex_def:D\def
    \let\tex_ifdefined:D\ifdefined \let\tex_ifx:D\ifx
    \let\tex_relax:D\relax \let\tex_else:D\else \let\tex_fi:D\fi
    \let\cs_set_nopar:Npe\tex_edef:D \let\cs_set_nopar:Npx\tex_edef:D
    \def\l__exp_internal_tl{}
    \let\tex_long:D\long \let\tex_protected:D\protected
    \let\tex_endinput:D\endinput
    \let\tl_trim_spaces:n\baren@trimspaces
    \let\tl_to_str:n\detokenize
    \protected\long\def\tl_set_rescan:Nnn#1#2#3{\begingroup\ifnum\endlinechar=32~\endlinechar=-1~\fi\newlinechar=\endlinechar#2\relax\baren@locrescan#1{#3}}
    \protected\long\def\tl_gset_rescan:Nnn#1#2#3{\begingroup\ifnum\endlinechar=32~\endlinechar=-1~\fi\newlinechar=\endlinechar#2\relax\baren@globrescan#1{#3}}
    \protected\long\def\str_set:Nn#1#2{\edef#1{\detokenize{#2}}}
    \protected\long\def\str_gset:Nn#1#2{\xdef#1{\detokenize{#2}}}
    \protected\long\def\str_set:Nx#1#2{\expandafter\str_set:Nn\expandafter#1\expanded{{#2}}}
    \protected\long\def\str_gset:Nx#1#2{\expandafter\str_gset:Nn\expandafter#1\expanded{{#2}}}
    \let\str_set:Ne\str_set:Nx \let\str_gset:Ne\str_gset:Nx
    \long\def\str_head:n#1{\expandafter\baren@strhead\detokenize{#1}{{}}~\baren@strstop}
    \long\def\baren@strhead#1~{\baren@strfirst#1{~}}
    \long\def\baren@strfirst#1#2\baren@strstop{#1}
    \def\str_head:N#1{\expandafter\str_head:n\expandafter{#1}}

    \long\def\str_if_eq:eeTF#1#2{\expanded{\noexpand\str_if_eq:nnTF{#1}{#2}}}
    \long\def\str_if_eq:eeT#1#2#3{\str_if_eq:eeTF{#1}{#2}{#3}{}}
    \long\def\str_if_eq:eeF#1#2{\str_if_eq:eeTF{#1}{#2}{}}
    \long\def\str_if_eq_p:ee#1#2{\str_if_eq:eeTF{#1}{#2}\c_true_bool\c_false_bool}
    \let\exp_not:n\unexpanded
    \let\exp_not:N\noexpand
    \long\def\exp_not:c#1{\expandafter\noexpand\csname#1\endcsname}
    \long\def\use:c#1{\csname#1\endcsname}
    \let\exp_after:wN\expandafter
    \let\exp:w\romannumeral
    \let\scan_stop:\relax
    \long\def\prg_do_nothing:{}
    \long\def\exp_not:o#1{\unexpanded\expandafter{#1}}

    \let\str_case:nn\baren@strcase \let\str_case:nnF\baren@strcasef \let\str_case:nVF\baren@strcasevf
    \let\str_if_eq:nnTF\baren@streq
    \let\str_if_eq:VnTF\baren@streqv
    \long\def\str_if_eq:nnT#1#2#3{\str_if_eq:nnTF{#1}{#2}{#3}{}}
    \long\def\str_if_eq:nnF#1#2{\str_if_eq:nnTF{#1}{#2}{}}
    \long\def\str_if_eq:VnT#1#2#3{\str_if_eq:VnTF#1{#2}{#3}{}}
    \long\def\str_if_eq:VnF#1#2{\str_if_eq:VnTF#1{#2}{}}
    \long\def\str_if_eq_p:nn#1#2{\str_if_eq:nnTF{#1}{#2}\c_true_bool\c_false_bool}
    \long\def\str_if_eq_p:Vn#1#2{\str_if_eq:VnTF#1{#2}\c_true_bool\c_false_bool}
    \def\legacy_if:nTF#1{\csname if#1\endcsname\expandafter\@firstoftwo\else\expandafter\@secondoftwo\fi}
    \long\def\legacy_if:nT#1#2{\legacy_if:nTF{#1}{#2}{}}
    \long\def\legacy_if:nF#1{\legacy_if:nTF{#1}{}}
    \def\legacy_if_p:n#1{\legacy_if:nTF{#1}\c_true_bool\c_false_bool}
    \let\bool_if:nTF\baren@boolexpr
    \long\def\bool_if:nT#1#2{\bool_if:nTF{#1}{#2}{}}
    \long\def\bool_if:nF#1{\bool_if:nTF{#1}{}}
    \long\def\bool_if_p:n#1{\bool_if:nTF{#1}\c_true_bool\c_false_bool}
    \protected\long\def\exp_args:Nx#1#2{\use:x{\noexpand#1{#2}}}
    \protected\long\def\exp_args:NNx#1#2#3{\use:x{\noexpand#1\noexpand#2{#3}}}
    \protected\long\def\use:x#1{\cs_set_nopar:Npx\l__exp_internal_tl{#1}\l__exp_internal_tl}
    \long\def\exp_args:Ne#1#2{\expandafter#1\expanded{{#2}}}
    \let\exp_args:NV\baren@expNV
    \protected\def\cs_generate_variant:Nn{\baren@makevariant}
    \protected\def\cs_generate_variant:cn#1{\expandafter\cs_generate_variant:Nn\csname#1\endcsname}
    \cs_generate_variant:Nn\tl_to_str:n{V}
    \protected\def\ExpandArgs#1{\csname exp_args:N#1\endcsname}
    \let\exp_args:Nnnv\baren@expnnv

    \protected\def\clist_map_inline:nn{\baren@mapclist}
    \protected\long\def\tl_put_left:Nn#1#2{\edef#1{\unexpanded{#2}\unexpanded\expandafter{#1}}}
    \protected\long\def\tl_gput_right:Nn#1#2{\xdef#1{\unexpanded\expandafter{#1}\unexpanded{#2}}}
    \protected\long\def\tl_gput_right:Nx#1#2{\xdef#1{\unexpanded\expandafter{#1}#2}}
    \protected\long\def\tl_put_right:Nx#1#2{\edef#1{\unexpanded\expandafter{#1}#2}}
    \let\tl_gput_right:Ne\tl_gput_right:Nx \let\tl_put_right:Ne\tl_put_right:Nx
    \protected\long\def\tl_put_right:Nn#1#2{\edef#1{\unexpanded\expandafter{#1}\unexpanded{#2}}}
    \protected\def\cs_set:Nx{\baren@defexpanded{local}}
    \protected\def\cs_gset:Nx{\baren@defexpanded{global}}
    \protected\def\cs_new:Nx{\baren@defexpanded{new}}
    \let\cs_set:Ne\cs_set:Nx \let\cs_gset:Ne\cs_gset:Nx \let\cs_new:Ne\cs_new:Nx
    \protected\def\keys_define:nn{\baren@definekeys}
    \protected\def\keys_set:nn{\baren@setkeys}
    \protected\def\keys_set_known:nn{\baren@setknownkeys}
    \protected\def\cs_new:Nn{\baren@csnew}
    \protected\def\cs_set:Nn{\baren@csset}
    \protected\def\cs_gset:Nn{\baren@csgset}
    \protected\def\cs_new_protected:Nn{\baren@csnewprotected}
    \protected\def\cs_set_protected:Nn{\baren@cssetprotected}
    \protected\def\cs_gset_protected:Nn{\baren@csgsetprotected}
    \protected\def\cs_new:Npn#1{\baren@checkfree#1\long\gdef#1}
    \protected\def\cs_new_protected:Npn#1{\baren@checkfree#1\protected\long\gdef#1}
    \cs_generate_variant:Nn\cs_new:Npn{c}
    \cs_generate_variant:Nn\cs_new_protected:Npn{c}
    \def\c_space_tl{~}
    \let\str_lowercase:n\baren@strlowercase
    \let\str_uppercase:n\baren@struppercase
    \let\str_casefold:n\baren@strcasefold
    \cs_generate_variant:Nn\str_casefold:n{V}
    \protected\def\@@text@case@aux{\baren@textcaseaux}
    \protected\long\def\cs_set:Npn{\tex_long:D\tex_def:D}
    \protected\def\cs_gset:Npn{\long\gdef}
    \cs_generate_variant:Nn\cs_set:Npn{c}
    \cs_generate_variant:Nn\cs_gset:Npn{c}
    \protected\def\cs_set_protected:Npn{\protected\long\def}
    \protected\def\cs_gset_protected:Npn{\protected\long\gdef}
    % Explicit parameter-text definitions from l3basics. The e and x forms
    % use TeX's expanded definitions; new remains a checked global assignment.
    \protected\long\def\cs_set:Npe{\tex_long:D\tex_edef:D}
    \protected\long\def\cs_gset:Npe{\tex_long:D\tex_xdef:D}
    \protected\long\def\cs_set_protected:Npe{\tex_protected:D\tex_long:D\tex_edef:D}
    \protected\long\def\cs_gset_protected:Npe{\tex_protected:D\tex_long:D\tex_xdef:D}
    \let\cs_set:Npx\cs_set:Npe \let\cs_gset:Npx\cs_gset:Npe
    \let\cs_set_protected:Npx\cs_set_protected:Npe
    \let\cs_gset_protected:Npx\cs_gset_protected:Npe
    \protected\long\def\__kernel_chk_if_free_cs:N#1{%
      \tex_ifdefined:D#1\tex_ifx:D#1\tex_relax:D\tex_else:D\baren@checkfree#1\tex_fi:D\tex_fi:D}
    \protected\long\def\cs_new:Npe#1{\__kernel_chk_if_free_cs:N#1\cs_gset:Npe#1}
    \protected\long\def\cs_new:Npx#1{\__kernel_chk_if_free_cs:N#1\cs_gset:Npx#1}
    \protected\long\def\cs_new_protected:Npe#1{\__kernel_chk_if_free_cs:N#1\cs_gset_protected:Npe#1}
    \protected\long\def\cs_new_protected:Npx#1{\__kernel_chk_if_free_cs:N#1\cs_gset_protected:Npx#1}
    \protected\def\cs_set:cpe{\exp_args:Nc\cs_set:Npe}
    \protected\def\cs_set:cpx{\exp_args:Nc\cs_set:Npx}
    \protected\def\cs_gset:cpe{\exp_args:Nc\cs_gset:Npe}
    \protected\def\cs_gset:cpx{\exp_args:Nc\cs_gset:Npx}
    \protected\def\cs_new:cpe{\exp_args:Nc\cs_new:Npe}
    \protected\def\cs_new:cpx{\exp_args:Nc\cs_new:Npx}
    \protected\def\cs_set_protected:cpe{\exp_args:Nc\cs_set_protected:Npe}
    \protected\def\cs_set_protected:cpx{\exp_args:Nc\cs_set_protected:Npx}
    \protected\def\cs_gset_protected:cpe{\exp_args:Nc\cs_gset_protected:Npe}
    \protected\def\cs_gset_protected:cpx{\exp_args:Nc\cs_gset_protected:Npx}
    \protected\def\cs_new_protected:cpe{\exp_args:Nc\cs_new_protected:Npe}
    \protected\def\cs_new_protected:cpx{\exp_args:Nc\cs_new_protected:Npx}
    \protected\def\cs_new_eq:NN#1{\baren@checkfree#1\global\let#1=~}
    \protected\def\cs_set_eq:NN#1{\let#1=~}
    \protected\def\cs_gset_eq:NN#1{\global\let#1=~}
    \cs_generate_variant:Nn\cs_new_eq:NN{cc}
    \cs_generate_variant:Nn\cs_set_eq:NN{cc}
    \cs_generate_variant:Nn\cs_gset_eq:NN{cc}
    \def\c_empty_tl{}
    \let\l_tmpa_tl\c_empty_tl \let\l_tmpb_tl\c_empty_tl
    \def\c__msg_text_prefix_tl{msg~text~>~}
    \def\c__msg_more_text_prefix_tl{msg~extra~text~>~}
    \long\def\msg_if_exist:nnTF#1#2{\cs_if_exist:cTF{\c__msg_text_prefix_tl#1/#2}}
    \long\def\msg_if_exist:nnT#1#2#3{\msg_if_exist:nnTF{#1}{#2}{#3}{}}
    \long\def\msg_if_exist:nnF#1#2#3{\msg_if_exist:nnTF{#1}{#2}{}{#3}}
    \long\def\msg_if_exist_p:nn#1#2{\msg_if_exist:nnTF{#1}{#2}\c_true_bool\c_false_bool}
    \protected\long\def\msg_new:nnnn#1#2#3#4{%
      \msg_if_exist:nnT{#1}{#2}{\errmessage{LaTeX~message~already~defined:~#1/#2}}%
      \cs_gset:cpn{\c__msg_text_prefix_tl#1/#2}##1##2##3##4{#3}%
      \cs_gset:cpn{\c__msg_more_text_prefix_tl#1/#2}##1##2##3##4{#4}}
    \protected\long\def\msg_new:nnn#1#2#3{\msg_new:nnnn{#1}{#2}{#3}{}}
    \protected\long\def\msg_set:nnnn#1#2#3#4{%
      \cs_set:cpn{\c__msg_text_prefix_tl#1/#2}##1##2##3##4{#3}%
      \cs_set:cpn{\c__msg_more_text_prefix_tl#1/#2}##1##2##3##4{#4}}
    \protected\long\def\msg_set:nnn#1#2#3{\msg_set:nnnn{#1}{#2}{#3}{}}
    \cs_generate_variant:Nn\msg_new:nnnn{nnee}
    \cs_generate_variant:Nn\msg_new:nnn{nne}
    \let\msg_new:nnxx\msg_new:nnee \let\msg_new:nnx\msg_new:nne
    \chardef\c_true_bool=1\relax \chardef\c_false_bool=0\relax
    \protected\def\tl_new:N#1{\cs_new_eq:NN#1\c_empty_tl}
    \let\str_new:N\tl_new:N \let\clist_new:N\tl_new:N
    \protected\def\int_new:N#1{\baren@checkfree#1\newcount#1}
    \protected\def\skip_new:N#1{\baren@checkfree#1\newskip#1}
    \protected\def\dim_new:N#1{\baren@checkfree#1\newdimen#1}
    \protected\def\dim_set:Nn#1#2{#1=\dimexpr#2\relax\relax}
    \protected\def\dim_gset:Nn#1#2{\global#1=\dimexpr#2\relax\relax}
    \protected\def\dim_set_eq:NN#1#2{#1=#2\relax}
    \protected\def\dim_gset_eq:NN#1#2{\global#1=#2\relax}
    \protected\def\dim_add:Nn#1#2{\advance#1\dimexpr#2\relax\relax}
    \protected\def\dim_gadd:Nn#1#2{\global\advance#1\dimexpr#2\relax\relax}
    \protected\def\dim_sub:Nn#1#2{\advance#1-\dimexpr#2\relax\relax}
    \protected\def\dim_gsub:Nn#1#2{\global\advance#1-\dimexpr#2\relax\relax}
    \protected\def\dim_zero:N#1{#1=0sp\relax}
    \protected\def\dim_gzero:N#1{\global#1=0sp\relax}
    \let\dim_use:N\the
    \let\dim_compare:nTF\baren@dimcompare
    \long\def\dim_compare:nT#1#2{\dim_compare:nTF{#1}{#2}{}}
    \long\def\dim_compare:nF#1{\dim_compare:nTF{#1}{}}
    \long\def\dim_compare_p:n#1{\dim_compare:nTF{#1}\c_true_bool\c_false_bool}
    \def\dim_compare:nNnTF#1#2#3{\ifdim\dimexpr#1#2\dimexpr#3\relax\expandafter\@firstoftwo\else\expandafter\@secondoftwo\fi}
    \long\def\dim_compare:nNnT#1#2#3#4{\dim_compare:nNnTF{#1}#2{#3}{#4}{}}
    \long\def\dim_compare:nNnF#1#2#3{\dim_compare:nNnTF{#1}#2{#3}{}}
    \def\dim_compare_p:nNn#1#2#3{\dim_compare:nNnTF{#1}#2{#3}\c_true_bool\c_false_bool}
    \def\dim_eval:n#1{\the\dimexpr#1\relax}
    \protected\def\box_new:N#1{\baren@checkfree#1\newbox#1}
    \let\BooleanTrue\c_true_bool \let\BooleanFalse\c_false_bool
    \let\IfNoValueTF\baren@novalue
    \long\def\IfNoValueT#1#2{\IfNoValueTF{#1}{#2}{}}
    \long\def\IfNoValueF#1#2{\IfNoValueTF{#1}{}{#2}}
    \long\def\IfValueTF#1#2#3{\IfNoValueTF{#1}{#3}{#2}}
    \let\IfValueT\IfNoValueF \let\IfValueF\IfNoValueT
    \let\tl_if_novalue:nTF\IfNoValueTF \let\tl_if_novalue:nT\IfNoValueT \let\tl_if_novalue:nF\IfNoValueF
    \let\hook_new:n\NewHook
    \let\hook_new_with_args:nn\NewHookWithArguments
    \let\hook_new_reversed:n\NewReversedHook
    \let\hook_new_reversed_with_args:nn\NewReversedHookWithArguments
    \let\hook_use:n\UseHook
    \let\hook_use:nnw\UseHookWithArguments
    \let\hook_use_once:n\UseOneTimeHook
    \let\hook_use_once:nnw\UseOneTimeHookWithArguments
    \protected\def\hook_gput_code:nnn{\baren@addhookcode}
    \protected\def\hook_gput_code_with_args:nnn{\baren@addhookargs}
    \protected\def\hook_gremove_code:nn{\baren@removehookcode}
    \cs_generate_variant:Nn\hook_gput_code:nnn{nnV,nne}
    \cs_generate_variant:Nn\hook_gput_code_with_args:nnn{nnV,nne}
    \let\hook_gput_code:nnx\hook_gput_code:nne
    \let\hook_gput_code_with_args:nnx\hook_gput_code_with_args:nne
    \let\hook_gput_next_code:nn\AddToHookNext
    \let\hook_gput_next_code_with_args:nn\AddToHookNextWithArguments
    \let\hook_gclear_next_code:n\ClearHookNext
    \let\IfBooleanTF\baren@documentbool
    \long\def\IfBooleanT#1#2{\IfBooleanTF{#1}{#2}{}}
    \long\def\IfBooleanF#1{\IfBooleanTF{#1}{}}
    \protected\def\NewDocumentCommand{\baren@documentcommand{new}}
    \protected\def\RenewDocumentCommand{\baren@documentcommand{renew}}
    \protected\def\ProvideDocumentCommand{\baren@documentcommand{provide}}
    \protected\def\DeclareDocumentCommand{\baren@documentcommand{declare}}
    \def\l_text_case_exclude_arg_tl{\begin\cite\end\label\ref\NoCaseChange}
    \def\l_text_math_delims_tl{$$\(\)}
    \def\l_text_math_arg_tl{\ensuremath}
    \protected\long\def\AddToNoCaseChangeList#1{\tl_put_right:Nn\l_text_case_exclude_arg_tl{#1}}
    \protected\long\def\NoCaseChange#1{#1}
    \protected\def\NewExpandableDocumentCommand{\baren@documentcommand{new-expandable}}
    \protected\def\RenewExpandableDocumentCommand{\baren@documentcommand{renew-expandable}}
    \protected\def\ProvideExpandableDocumentCommand{\baren@documentcommand{provide-expandable}}
    \protected\def\DeclareExpandableDocumentCommand{\baren@documentcommand{declare-expandable}}
    \protected\def\bool_new:N#1{\cs_new_eq:NN#1\c_false_bool}
    \protected\def\bool_set_true:N#1{\cs_set_eq:NN#1\c_true_bool}
    \protected\def\bool_set_false:N#1{\cs_set_eq:NN#1\c_false_bool}
    \protected\def\bool_gset_true:N#1{\cs_gset_eq:NN#1\c_true_bool}
    \protected\def\bool_gset_false:N#1{\cs_gset_eq:NN#1\c_false_bool}
    \def\bool_if:NTF#1{\ifodd#1\expandafter\@firstoftwo\else\expandafter\@secondoftwo\fi}
    \protected\long\def\tl_set:Nn#1#2{\edef#1{\unexpanded{#2}}}
    \protected\long\def\tl_gset:Nn#1#2{\__kernel_tl_gset:Nx#1{\__kernel_exp_not:w{#2}}}
    \long\def\tl_use:N#1{\tl_if_exist:NTF#1{#1}{\baren@badvariable{#1}}}
    \let\tex_ifnum:D\ifnum \let\tex_numexpr:D\numexpr
    \protected\def\int_set:Nn#1#2{#1=\tex_numexpr:D#2\relax}
    \let\int_use:N\the
    \let\s__seq\relax \let\s__prop\relax
    \def\c_empty_seq{\s__seq} \def\c_empty_prop{\s__prop\__prop_chk:w}
    \protected\def\seq_new:N#1{\cs_new_eq:NN#1\c_empty_seq}
    \protected\def\prop_new:N#1{\cs_new_eq:NN#1\c_empty_prop}
    \def\seq_if_empty:NTF#1{\ifx#1\c_empty_seq\expandafter\@firstoftwo\else\expandafter\@secondoftwo\fi}
    \def\prop_if_empty:NTF#1{\ifx#1\c_empty_prop\expandafter\@firstoftwo\else\expandafter\@secondoftwo\fi}
    \protected\long\def\seq_gput_right:Nn#1#2{\xdef#1{\unexpanded\expandafter{#1}\noexpand\__seq_item:n{\unexpanded{#2}}}}
    \protected\def\prop_put:Nnn{\baren@putprop}
    \protected\def\prop_gput:Nnn{\baren@gputprop}
    \let\prop_item:Nn\baren@propitem
    \let\prop_if_in:NnTF\baren@propin
    \long\def\prop_if_in:NnF#1#2{\prop_if_in:NnTF#1{#2}{}}
    \long\def\prop_if_in:NnT#1#2#3{\prop_if_in:NnTF#1{#2}{#3}{}}
    \long\def\prop_if_in_p:Nn#1#2{\prop_if_in:NnTF#1{#2}\c_true_bool\c_false_bool}
    \protected\def\prop_clear:N#1{\cs_set_eq:NN#1\c_empty_prop}
    \protected\def\prop_gclear:N#1{\cs_gset_eq:NN#1\c_empty_prop}
    \protected\def\prop_map_inline:Nn{\baren@mapprop}
    \cs_generate_variant:Nn\prop_put:Nnn{Nno,Nne}
    \let\prop_put:Nnx\prop_put:Nne

    \let\group_begin:\begingroup \let\group_end:\endgroup
    \let\color_group_begin:\group_begin: \let\color_group_end:\group_end:
    \let\tl_set_eq:NN\cs_set_eq:NN
    \protected\def\tl_clear:N#1{\cs_set_eq:NN#1\c_empty_tl}
    \cs_generate_variant:Nn\tl_set:Nn{Ne,No,NV,cn}
    \let\tl_set:Nx\tl_set:Ne
    \cs_generate_variant:Nn\tl_put_left:Nn{Ne}
    \let\tl_put_left:Nx\tl_put_left:Ne
    \cs_generate_variant:Nn\tl_put_right:Nn{cn,No}
    \def\tl_if_empty:NTF#1{\ifx#1\c_empty_tl\expandafter\@firstoftwo\else\expandafter\@secondoftwo\fi}
    \long\def\tl_if_empty:nTF#1{\if\relax\detokenize{#1}\relax\expandafter\@firstoftwo\else\expandafter\@secondoftwo\fi}
    \long\def\tl_if_empty:nF#1{\tl_if_empty:nTF{#1}{}}
    \long\def\tl_if_empty:nT#1#2{\tl_if_empty:nTF{#1}{#2}{}}
    \long\def\tl_if_empty:NF#1{\tl_if_empty:NTF#1{}}
    \long\def\tl_if_empty:NT#1#2{\tl_if_empty:NTF#1{#2}{}}
    \long\def\tl_if_empty_p:n#1{\tl_if_empty:nTF{#1}\c_true_bool\c_false_bool}
    \long\def\tl_if_blank:nTF#1{\if\relax\detokenize\expandafter{\use_none:n#1?}\relax\expandafter\@firstoftwo\else\expandafter\@secondoftwo\fi}
    \long\def\tl_if_blank:nT#1#2{\tl_if_blank:nTF{#1}{#2}{}}
    \long\def\tl_if_blank:nF#1{\tl_if_blank:nTF{#1}{}}
    \long\def\tl_if_blank_p:n#1{\tl_if_blank:nTF{#1}\c_true_bool\c_false_bool}
    \cs_generate_variant:Nn\tl_if_blank:nTF{e,V,o}
    \cs_generate_variant:Nn\tl_if_blank:nT{e,V,o}
    \cs_generate_variant:Nn\tl_if_blank:nF{e,V,o}
    \cs_generate_variant:Nn\tl_if_blank_p:n{e,V,o}
    \cs_generate_variant:Nn\tl_if_empty_p:n{o,V,e}
    \cs_generate_variant:Nn\tl_if_empty:nTF{V,e}
    \cs_generate_variant:Nn\tl_if_empty:nT{V,e}
    \cs_generate_variant:Nn\tl_if_empty:nF{o,V,e}
    \protected\long\def\seq_put_right:Nn#1#2{\tl_put_right:Nn#1{\__seq_item:n{#2}}}
    \protected\def\seq_clear:N#1{\cs_set_eq:NN#1\c_empty_seq}
    \protected\def\seq_gclear:N#1{\cs_gset_eq:NN#1\c_empty_seq}
    \protected\def\seq_remove_duplicates:N{\baren@uniqueseq}
    \protected\def\seq_map_inline:Nn{\baren@mapseq}
    \long\def\str_case_e:nnTF#1#2#3#4{\baren@matchpair{#1}#2{#1}{}\baren@matchend{#3}\baren@matchend{#4}\baren@matchstop}
    \long\def\baren@matchpair#1#2#3{\str_if_eq:eeTF{#1}{#2}{\baren@matchfound{#3}}{\baren@matchpair{#1}}}
    \long\def\baren@matchfound#1#2#3\baren@matchend#4#5\baren@matchstop{#1#4}
    \long\def\str_case_e:nn#1#2{\str_case_e:nnTF{#1}{#2}{}{}}
    \long\def\str_case_e:nnT#1#2#3{\str_case_e:nnTF{#1}{#2}{#3}{}}
    \long\def\str_case_e:nnF#1#2{\str_case_e:nnTF{#1}{#2}{}}
    \protected\long\def\bool_set:Nn#1#2{\bool_if:nTF{#2}{\bool_set_true:N#1}{\bool_set_false:N#1}}
    \let\skip_use:N\the
    \long\def\skip_eval:n#1{\the\glueexpr#1\relax}
    \long\def\skip_if_eq_p:nn#1#2{\str_if_eq_p:ee{\skip_eval:n{#1}}{\skip_eval:n{#2}}}
    \protected\long\def\skip_set:Nn#1#2{#1=\glueexpr#2\relax\relax}
    \long\def\bool_if:NT#1#2{\bool_if:NTF#1{#2}{}}
    \long\def\bool_if:NF#1{\bool_if:NTF#1{}}

    \long\def\int_to_roman:n#1{\romannumeral\numexpr#1\relax}
    \long\def\int_compare:nNnTF#1#2#3{\tex_ifnum:D\tex_numexpr:D#1\relax#2\tex_numexpr:D#3\relax\expandafter\@firstoftwo\else\expandafter\@secondoftwo\fi}
    \long\def\int_compare:nNnF#1#2#3{\int_compare:nNnTF{#1}#2{#3}{}}
    \long\def\int_compare:nNnT#1#2#3#4{\int_compare:nNnTF{#1}#2{#3}{#4}{}}
    \begingroup\catcode45=11~\xdef\c_novalue_tl{-NoValue\string -}\endgroup
    \long\def\tl_if_eq:NNTF#1#2{\ifx#1#2\expandafter\@firstoftwo\else\expandafter\@secondoftwo\fi}
    \long\def\tl_if_eq_p:NN#1#2{\tl_if_eq:NNTF#1#2\c_true_bool\c_false_bool}

    \protected\def\prop_put_from_keyval:Nn{\baren@propkeyval}
    \protected\def\prop_get:NnN{\baren@getprop}
    \protected\def\prop_get:NnNTF{\baren@getpropif}
    \protected\long\def\prop_get:NnNF#1#2#3{\prop_get:NnNTF#1{#2}#3{}}
    \cs_generate_variant:Nn\prop_get:NnNF{No}
    \protected\long\def\seq_put_left:Nn#1#2{
      \__kernel_tl_set:Nx#1{
        \exp_not:n{\s__seq\__seq_item:n{#2}}
        \exp_not:f{\exp_after:wN\__seq_put_left_aux:w#1}}}
    \protected\long\def\seq_gput_left:Nn#1#2{
      \__kernel_tl_gset:Nx#1{
        \exp_not:n{\s__seq\__seq_item:n{#2}}
        \exp_not:f{\exp_after:wN\__seq_put_left_aux:w#1}}}
    \long\def\__seq_put_left_aux:w\s__seq{\exp_stop_f:}
    \cs_generate_variant:Nn\seq_put_left:Nn{NV,Ne,No,c,cV,ce,co}
    \let\seq_put_left:Nx\seq_put_left:Ne \let\seq_put_left:cx\seq_put_left:ce
    \cs_generate_variant:Nn\seq_gput_left:Nn{NV,Ne,No,c,cV,ce,co}
    \let\seq_gput_left:Nx\seq_gput_left:Ne \let\seq_gput_left:cx\seq_gput_left:ce
    \cs_generate_variant:Nn\seq_put_right:Nn{NV,Ne,No,c,cV,ce,co}
    \let\seq_put_right:Nx\seq_put_right:Ne \let\seq_put_right:cx\seq_put_right:ce
    \cs_generate_variant:Nn\seq_gput_right:Nn{NV,Ne,No,c,cV,ce,co}
    \let\seq_gput_right:Nx\seq_gput_right:Ne \let\seq_gput_right:cx\seq_gput_right:ce
    \protected\def\seq_get_left:NN{\baren@seqaccess{get-left}}
    \protected\def\seq_get_left:NNTF{\baren@seqaccessif{get-left}}
    \protected\long\def\seq_get_left:NNT#1#2#3{\seq_get_left:NNTF#1#2{#3}{}}
    \protected\long\def\seq_get_left:NNF#1#2#3{\seq_get_left:NNTF#1#2{}{#3}}
    \cs_generate_variant:Nn\seq_get_left:NN{c}
    \cs_generate_variant:Nn\seq_get_left:NNTF{c}
    \cs_generate_variant:Nn\seq_get_left:NNT{c}
    \cs_generate_variant:Nn\seq_get_left:NNF{c}
    \protected\def\seq_get_right:NN{\baren@seqaccess{get-right}}
    \protected\def\seq_get_right:NNTF{\baren@seqaccessif{get-right}}
    \protected\long\def\seq_get_right:NNT#1#2#3{\seq_get_right:NNTF#1#2{#3}{}}
    \protected\long\def\seq_get_right:NNF#1#2#3{\seq_get_right:NNTF#1#2{}{#3}}
    \cs_generate_variant:Nn\seq_get_right:NN{c}
    \cs_generate_variant:Nn\seq_get_right:NNTF{c}
    \cs_generate_variant:Nn\seq_get_right:NNT{c}
    \cs_generate_variant:Nn\seq_get_right:NNF{c}
    \protected\def\seq_pop_left:NN{\baren@seqaccess{pop-left}}
    \protected\def\seq_pop_left:NNTF{\baren@seqaccessif{pop-left}}
    \protected\long\def\seq_pop_left:NNT#1#2#3{\seq_pop_left:NNTF#1#2{#3}{}}
    \protected\long\def\seq_pop_left:NNF#1#2#3{\seq_pop_left:NNTF#1#2{}{#3}}
    \cs_generate_variant:Nn\seq_pop_left:NN{c}
    \cs_generate_variant:Nn\seq_pop_left:NNTF{c}
    \cs_generate_variant:Nn\seq_pop_left:NNT{c}
    \cs_generate_variant:Nn\seq_pop_left:NNF{c}
    \protected\def\seq_pop_right:NN{\baren@seqaccess{pop-right}}
    \protected\def\seq_pop_right:NNTF{\baren@seqaccessif{pop-right}}
    \protected\long\def\seq_pop_right:NNT#1#2#3{\seq_pop_right:NNTF#1#2{#3}{}}
    \protected\long\def\seq_pop_right:NNF#1#2#3{\seq_pop_right:NNTF#1#2{}{#3}}
    \cs_generate_variant:Nn\seq_pop_right:NN{c}
    \cs_generate_variant:Nn\seq_pop_right:NNTF{c}
    \cs_generate_variant:Nn\seq_pop_right:NNT{c}
    \cs_generate_variant:Nn\seq_pop_right:NNF{c}
    \protected\def\seq_gpop_left:NN{\baren@seqaccess{gpop-left}}
    \protected\def\seq_gpop_left:NNTF{\baren@seqaccessif{gpop-left}}
    \protected\long\def\seq_gpop_left:NNT#1#2#3{\seq_gpop_left:NNTF#1#2{#3}{}}
    \protected\long\def\seq_gpop_left:NNF#1#2#3{\seq_gpop_left:NNTF#1#2{}{#3}}
    \cs_generate_variant:Nn\seq_gpop_left:NN{c}
    \cs_generate_variant:Nn\seq_gpop_left:NNTF{c}
    \cs_generate_variant:Nn\seq_gpop_left:NNT{c}
    \cs_generate_variant:Nn\seq_gpop_left:NNF{c}
    \protected\def\seq_gpop_right:NN{\baren@seqaccess{gpop-right}}
    \protected\def\seq_gpop_right:NNTF{\baren@seqaccessif{gpop-right}}
    \protected\long\def\seq_gpop_right:NNT#1#2#3{\seq_gpop_right:NNTF#1#2{#3}{}}
    \protected\long\def\seq_gpop_right:NNF#1#2#3{\seq_gpop_right:NNTF#1#2{}{#3}}
    \cs_generate_variant:Nn\seq_gpop_right:NN{c}
    \cs_generate_variant:Nn\seq_gpop_right:NNTF{c}
    \cs_generate_variant:Nn\seq_gpop_right:NNT{c}
    \cs_generate_variant:Nn\seq_gpop_right:NNF{c}
    \let\seq_push:Nn\seq_put_left:Nn
    \let\seq_push:NV\seq_put_left:NV
    \let\seq_push:Ne\seq_put_left:Ne
    \let\seq_push:No\seq_put_left:No
    \let\seq_push:Nx\seq_put_left:Nx
    \let\seq_push:cn\seq_put_left:cn
    \let\seq_push:cV\seq_put_left:cV
    \let\seq_push:ce\seq_put_left:ce
    \let\seq_push:co\seq_put_left:co
    \let\seq_push:cx\seq_put_left:cx
    \let\seq_gpush:Nn\seq_gput_left:Nn
    \let\seq_gpush:NV\seq_gput_left:NV
    \let\seq_gpush:Ne\seq_gput_left:Ne
    \let\seq_gpush:No\seq_gput_left:No
    \let\seq_gpush:Nx\seq_gput_left:Nx
    \let\seq_gpush:cn\seq_gput_left:cn
    \let\seq_gpush:cV\seq_gput_left:cV
    \let\seq_gpush:ce\seq_gput_left:ce
    \let\seq_gpush:co\seq_gput_left:co
    \let\seq_gpush:cx\seq_gput_left:cx
    \let\seq_get:NN\seq_get_left:NN
    \let\seq_get:NNTF\seq_get_left:NNTF
    \let\seq_get:NNT\seq_get_left:NNT
    \let\seq_get:NNF\seq_get_left:NNF
    \let\seq_get:cN\seq_get_left:cN
    \let\seq_get:cNTF\seq_get_left:cNTF
    \let\seq_get:cNT\seq_get_left:cNT
    \let\seq_get:cNF\seq_get_left:cNF
    \let\seq_pop:NN\seq_pop_left:NN
    \let\seq_pop:NNTF\seq_pop_left:NNTF
    \let\seq_pop:NNT\seq_pop_left:NNT
    \let\seq_pop:NNF\seq_pop_left:NNF
    \let\seq_pop:cN\seq_pop_left:cN
    \let\seq_pop:cNTF\seq_pop_left:cNTF
    \let\seq_pop:cNT\seq_pop_left:cNT
    \let\seq_pop:cNF\seq_pop_left:cNF
    \let\seq_gpop:NN\seq_gpop_left:NN
    \let\seq_gpop:NNTF\seq_gpop_left:NNTF
    \let\seq_gpop:NNT\seq_gpop_left:NNT
    \let\seq_gpop:NNF\seq_gpop_left:NNF
    \let\seq_gpop:cN\seq_gpop_left:cN
    \let\seq_gpop:cNTF\seq_gpop_left:cNTF
    \let\seq_gpop:cNT\seq_gpop_left:cNT
    \let\seq_gpop:cNF\seq_gpop_left:cNF
    \long\def\exp_args:Nnno#1#2#3#4{\expanded{\noexpand#1{\unexpanded{#2}}{\unexpanded{#3}}{\unexpanded\expandafter{#4}}}}
    \let\use_i:nn\@firstoftwo \let\use_ii:nn\@secondoftwo
    \let\use_none:n\@gobble
    \long\def\exp_args:No#1#2{\expandafter#1\expandafter{#2}}
    \long\def\exp_args:Nc#1#2{\expandafter#1\csname#2\endcsname}
    \protected\long\def\exp_args:Nxx#1#2#3{\use:x{\noexpand#1{#2}{#3}}}
    % Protected token-list comparisons are installed with the equality module.

    \protected\def\clist_map_variable:nNn{\baren@mapclistvar}
    \cs_generate_variant:Nn\tl_trim_spaces:n{o}
    \cs_generate_variant:Nn\clist_map_inline:nn{V}
    \protected\def\clist_map_inline:Nn{\baren@mapstoredclist}
    \cs_generate_variant:Nn\clist_map_variable:nNn{V}
    \protected\def\clist_map_variable:NNn{\baren@mapstoredclistvar}
    \cs_generate_variant:Nn\clist_map_variable:NNn{c}
    \let\str_if_empty:NT\tl_if_empty:NT
    \protected\def\prg_new_conditional:Nnn{\baren@declareconditional{new}{expandable}{count}}
    \protected\def\prg_set_conditional:Nnn{\baren@declareconditional{local}{expandable}{count}}
    % The pinned l3kernel 2025-01-18 uses cs_set:Npn in this one form.
    % Preserve its observed local scope; Npnn/protected gset remain global.
    \protected\def\prg_gset_conditional:Nnn{\baren@declareconditional{local}{expandable}{count}}
    \protected\def\prg_new_conditional:Npnn{\baren@declareconditional{new}{expandable}{explicit}}
    \protected\def\prg_set_conditional:Npnn{\baren@declareconditional{local}{expandable}{explicit}}
    \protected\def\prg_gset_conditional:Npnn{\baren@declareconditional{global}{expandable}{explicit}}
    \protected\def\prg_new_protected_conditional:Nnn{\baren@declareconditional{new}{protected}{count}}
    \protected\def\prg_set_protected_conditional:Nnn{\baren@declareconditional{local}{protected}{count}}
    \protected\def\prg_gset_protected_conditional:Nnn{\baren@declareconditional{global}{protected}{count}}
    \protected\def\prg_new_protected_conditional:Npnn{\baren@declareconditional{new}{protected}{explicit}}
    \protected\def\prg_set_protected_conditional:Npnn{\baren@declareconditional{local}{protected}{explicit}}
    \protected\def\prg_gset_protected_conditional:Npnn{\baren@declareconditional{global}{protected}{explicit}}
    \protected\def\prg_new_eq_conditional:NNn{\baren@aliasconditional{new}}
    \protected\def\prg_set_eq_conditional:NNn{\baren@aliasconditional{local}}
    \protected\def\prg_gset_eq_conditional:NNn{\baren@aliasconditional{global}}
    \protected\def\prg_generate_conditional_variant:Nnn{\baren@variantconditional}
    \chardef\exp_end:=0\relax
    \def\prg_return_true:{\exp_after:wN\use_i:nn\exp:w}
    \def\prg_return_false:{\exp_after:wN\use_ii:nn\exp:w}
    \long\def\use:n#1{#1}
    \protected\long\def\exp_args:Ncnx#1#2#3#4{\use:x{\noexpand#1\exp_not:c{#2}{\unexpanded{#3}}{#4}}}
    \protected\def\cs_undefine:N#1{\global\let#1\@undefined}
    \cs_generate_variant:Nn\cs_undefine:N{c}
    \prg_new_conditional:Nnn\cs_if_exist:N{p,T,F,TF}{
      \ifdefined#1
        \ifx#1\relax\prg_return_false:\else\prg_return_true:\fi
      \else\prg_return_false:\fi}
    \let\tex_let:D\let
    % DVI backend initialization remains lazy; the actual .def is executed.
    \def\g__sys_backend_tl{}
    \def\g__sys_finalise_tl{\baren@finalisesystem}
    \protected\def\sys_finalise:{\tl_use:N\g__sys_finalise_tl\global\let\g__sys_finalise_tl\c_empty_tl}
    \protected\long\def\sys_load_backend:n#1{\sys_finalise:\baren@loadbackend{#1}}
    \protected\def\sys_ensure_backend:{\str_if_exist:NF\c_sys_backend_str{\sys_load_backend:n{}}}
    \def\@onefilewithoptions#1[#2][#3]#4{\baren@onefile{#1}{#2}{#3}{#4}}
    \protected\def\__kernel_sys_configuration_load:n#1{%
      \cs_undefine:c{ver@#1.def}\@onefilewithoptions{#1}[][]\c__expl_def_ext_tl}
    \let\__kernel_sys_configuration_load_std:n\__kernel_sys_configuration_load:n
    \protected\long\def\file_input_stop:{\tex_endinput:D}
    \def\c__kernel_expl_date_tl{2025-01-18}
    \def\c__expl_def_ext_tl{def}
    \chardef\g__expl_reload_bool=0\relax
    \chardef\g__kernel_backend_header_bool=1\relax
    \def\baren@expldate#1-#2-#3\relax{#1#2#3}
    \protected\def\__kernel_dependency_version_check:Nn#1{
      \exp_args:NV\__kernel_dependency_version_check:nn#1}
    \protected\def\__kernel_dependency_version_check:nn#1{
      \cs_if_exist:NTF\c__kernel_expl_date_tl
        {\exp_args:NV\baren@expldependency\c__kernel_expl_date_tl{#1}}
        {\baren@expldependency{0000-00-00}{#1}}}
    \protected\def\baren@expldependency#1#2#3{
      \int_compare:nNnT{\baren@expldate#1\relax}<{\baren@expldate#2\relax}
        {\__file_mismatched_dependency_error:nn{#2}{#3}}}
    % Report a failed dependency without invoking the host's kpsewhich shell.
    % The error callback is still an ordinary, replaceable format definition.
    \protected\def\__file_mismatched_dependency_error:nn#1#2{
      \errmessage{LaTeX3~dependency~#2~requires~#1;~format~is~too~old}}
    \let\tl_if_exist:NF\cs_if_exist:NF
    \let\clist_if_exist:NF\cs_if_exist:NF
    \long\def\cs_if_exist:cTF#1{%
      \ifcsname#1\endcsname\expandafter\@firstoftwo\else\expandafter\@secondoftwo\fi
      {\expandafter\cs_if_exist:NTF\csname#1\endcsname}{\@secondoftwo}}
    \long\def\cs_if_exist:cT#1#2{\cs_if_exist:cTF{#1}{#2}{}}
    \long\def\cs_if_exist:cF#1#2{\cs_if_exist:cTF{#1}{}{#2}}
    \long\def\cs_if_exist_p:c#1{\cs_if_exist:cTF{#1}\c_true_bool\c_false_bool}
    \let\str_if_exist_p:N\cs_if_exist_p:N
    \let\str_if_exist:NT\cs_if_exist:NT
    \let\str_if_exist:NF\cs_if_exist:NF
    \let\str_if_exist:NTF\cs_if_exist:NTF
    \let\str_if_exist_p:c\cs_if_exist_p:c
    \let\str_if_exist:cT\cs_if_exist:cT
    \let\str_if_exist:cF\cs_if_exist:cF
    \let\str_if_exist:cTF\cs_if_exist:cTF
    % Untagged table state from lttagging.dtx. The count numbers are those
    % of the format and are rebound by the Japanese format initializer.
    \countdef\g__tbl_col_int=190~
    \countdef\g__tbl_row_int=191~
    \countdef\g__tbl_missing_cells_int=192~
    \def\g__tbl_span_tl{1}\def\g__tbl_table_cols_tl{0}
    \def\l__tbl_saved_col_tl{0}\def\l__tbl_saved_row_tl{0}
    \def\l__tbl_saved_span_tl{1}\def\l__tbl_saved_table_cols_tl{0}
    \def\DebugTablesOn{\cs_set_eq:NN\__tbl_trace:n\typeout}
    \def\DebugTablesOff{\cs_set_eq:NN\__tbl_trace:n\use_none:n}
    \cs_new_eq:NN\__tbl_trace:n\use_none:n
    \protected\def\tbl_save_outer_table_cols:{\let\l__tbl_saved_table_cols_tl\g__tbl_table_cols_tl}
    \def\tbl_count_table_cols:{
      \expandafter\baren@tablecolumns\expandafter{\@preamble}
      \__tbl_trace:n{
        ==>~Table~has~
        \g__tbl_table_cols_tl\space columns
      }
    }
    \protected\def\tbl_init_cell_data_for_table:{
      \edef\l__tbl_saved_col_tl{\the\g__tbl_col_int}\edef\l__tbl_saved_row_tl{\the\g__tbl_row_int}
      \let\l__tbl_saved_span_tl\g__tbl_span_tl\UseTaggingSocket{tbl/init/celldata}
      \global\g__tbl_row_int\z@\global\g__tbl_col_int\z@\gdef\g__tbl_span_tl{1}}
    \protected\def\tbl_update_cell_data_for_next_row:{
      \global\advance\g__tbl_row_int\@ne\global\g__tbl_col_int\z@}
    \protected\def\tbl_init_cell_data_for_row:{\global\g__tbl_col_int\@ne\gdef\g__tbl_span_tl{1}}
    \protected\def\tbl_update_cell_data:{
      \global\advance\g__tbl_col_int\g__tbl_span_tl\relax\gdef\g__tbl_span_tl{1}}
    \def\tbl_if_row_was_started:T{\ifnum\g__tbl_col_int>\z@\expandafter\@firstofone\else\expandafter\@gobble\fi}
    \def\tbl_if_row_was_started:TF{\ifnum\g__tbl_col_int>\z@\expandafter\@firstoftwo\else\expandafter\@secondoftwo\fi}
    \protected\def\tbl_gzero_row_count:{\global\g__tbl_row_int\z@}
    \protected\def\tbl_gincr_row_count:{\global\advance\g__tbl_row_int\@ne}
    \protected\def\tbl_gdecr_row_count:{\global\advance\g__tbl_row_int\m@ne}
    \protected\def\tbl_inbetween_rows:{\global\g__tbl_col_int\z@}
    \protected\def\tbl_restore_outer_cell_data:{
      \global\g__tbl_col_int\l__tbl_saved_col_tl\relax\global\g__tbl_row_int\l__tbl_saved_row_tl\relax
      \global\let\g__tbl_span_tl\l__tbl_saved_span_tl
      \global\let\g__tbl_table_cols_tl\l__tbl_saved_table_cols_tl\UseTaggingSocket{tbl/restore/celldata}}
    \protected\def\tbl_update_multicolumn_cell_data:n#1{
      \ifnum\g__tbl_col_int=\z@\UseTaggingSocket{tbl/row/begin}\global\g__tbl_col_int\@ne
      \else\global\advance\g__tbl_col_int\g__tbl_span_tl\relax\fi\gdef\g__tbl_span_tl{#1}}
    % The base format disables tagging. A tagging package can activate this
    % branch by redefining the predicate, as in lttagging.dtx.
    \let\tag_if_active:T\@gobble
    \def\tbl_count_missing_cells:n#1{\tag_if_active:T{
      \ifnum\g__tbl_col_int>\z@
        \global\g__tbl_missing_cells_int\numexpr\g__tbl_table_cols_tl-\g__tbl_col_int-\g__tbl_span_tl+1\relax
        \ifnum\g__tbl_missing_cells_int<\z@\ERRORmissingcells\fi
      \fi}}
    \def\tbl_crcr:n#1{\tbl_if_row_was_started:T{\tbl_count_missing_cells:n{#1}}\crcr}
    \cs_generate_variant:Nn\keys_set:nn{nV}
    \ExplSyntaxOff
    """# + "\n" + explColorDefinitions
}
