// LaTeX-derived definitions are adapted for Baren and remain under LPPL-1.3c-or-later.
// See Notices/LaTeX-command-format.md for original sources, changes, and maintenance.
// LaTeX's socket dispatch is a selected plug name and a normal TeX macro.
// Keeping those as format controls preserves grouping, expansion and introspection.
extension EngineJob {
    func newSocket() throws {
        let name = try textArg()
        let count = try scanArgument(argument()) { try integerExpression(deferBranchAt: nil) }
        guard groups.isEmpty else { throw fail("LaTeX Error: Sockets may only be declared at top level") }
        guard (0...9).contains(count) else { throw fail("A socket accepts between zero and nine arguments") }
        let selection = "l__socket_" + name + "_plug_str"
        guard availableForDefinition(.control(selection)) else { throw fail("LaTeX Error: Socket already declared: " + name) }
        assign(.control("c__socket_" + name + "_args_int"), .characterConstant(count), global: true)
        setTokenMacro("l__socket_" + name + "_plugs_seq", [controlToken("s__seq")], global: true)
        func nameTokens(_ name: String) -> [TeXToken] {
            name.unicodeScalars.map { TeXToken(symbol: .character($0, 11), point: point) }
        }
        try defineSocketPlug(socket: name, plug: nameTokens("noop"), body: [], new: true)
        if count == 1 {
            let parameter = TeXToken(symbol: .character("#", 6), point: point)
            try defineSocketPlug(socket: name, plug: nameTokens("identity"), body: [parameter] + symbolList("1", point), new: true)
        }
        setTokenMacro(selection, symbolList(count == 1 ? "identity" : "noop", point), global: true)
    }

    func readSocketPlug(new: Bool) throws {
        let socket = try textArg(), plug = try argument()
        try defineSocketPlug(socket: socket, plug: plug, body: argument(), new: new)
    }

    private func defineSocketPlug(socket: String, plug plugTokens: [TeXToken], body: [TeXToken], new: Bool) throws {
        let plug = try textValue(plugTokens)
        let countToken = controlToken("c__socket_" + socket + "_args_int")
        guard case .characterConstant(let count)? = getMeaning(countToken), (0...9).contains(count) else {
            throw fail("LaTeX Error: Undeclared socket: " + socket)
        }
        let target = TeXSymbol.control("__socket_" + socket + "_plug_" + plug + ":w")
        guard availableForDefinition(target) == new else {
            throw fail("LaTeX Error: " + (new ? "Duplicate" : "Unknown") + " plug '" + plug + "' for socket '" + socket + "'")
        }
        try validateBody(body, parameters: count)
        let macro = TeXMacro(prefix: [], delimiters: Array(repeating: [], count: count),
                             body: body, optionalFirst: nil, isLong: true)
        assign(target, .macro(macro), global: new)
        if new {
            let sequence = controlToken("l__socket_" + socket + "_plugs_seq")
            let items = try explVariableValue(sequence) + [controlToken("__seq_item:n")] + braceKeyArgument(plugTokens)
            try assignExplTokenList(sequence, value: items)
        }
    }

    static let socketDefinitions = #"""
    \ExplSyntaxOn
    \protected\def\socket_new:nn{\baren@newsocket}
    \protected\def\socket_new_plug:nnn{\baren@newsocketplug}
    \protected\def\socket_set_plug:nnn{\baren@setsocketplug}
    \protected\long\def\socket_assign_plug:nn#1#2{
      \ifcsname l__socket_#1_plug_str\endcsname
        \ifcsname __socket_#1_plug_#2:w\endcsname
          \expandafter\str_set:Nn\csname l__socket_#1_plug_str\endcsname{#2}
        \else\errmessage{Undeclared~plug~#2~for~socket~#1}\fi
      \else\errmessage{Undeclared~socket~#1}\fi}
    \long\def\socket_use_expandable:nw#1{
      \csname __socket_#1_plug_\csname l__socket_#1_plug_str\endcsname :w\endcsname}
    \let\socket_use_expandable:n\socket_use_expandable:nw
    \protected\long\def\socket_use:nw#1{\socket_use_expandable:nw{#1}}
    \let\socket_use:n\socket_use:nw   \let\socket_use:nn\socket_use:nw
    \let\socket_use:nnn\socket_use:nw \let\socket_use:nnnn\socket_use:nw
    \let\NewSocket\socket_new:nn  \let\NewSocketPlug\socket_new_plug:nnn
    \let\AssignSocketPlug\socket_assign_plug:nn \let\UseSocket\socket_use:nw
    \ExplSyntaxOff
    """#

    static let referenceSocketDefinitions = #"""
    \NewSocket{refstepcounter}{1}
    \NewSocket{refstepcounter/target}{1}
    \NewSocketPlug{refstepcounter/target}{kernel}{\xdef\@currentHref{#1.\csname theH#1\endcsname}}
    \AssignSocketPlug{refstepcounter/target}{kernel}
    \def\refstepcounter#1{\UseSocket{refstepcounter}{\stepcounter{#1}\edef\@currentcounter{#1}%
      \protected@edef\@currentlabel{\ifcsname p@#1\endcsname\csname p@#1\endcsname\fi\csname the#1\endcsname}%
      \UseSocket{refstepcounter/target}{#1}\UseTaggingSocket{recordtarget}}}
    \def\@kernel@refstepcounter#1{%
      \UseSocket{refstepcounter}{%
        \stepcounter{#1}%
        \edef\@currentcounter{#1}%
        \protected@edef\@currentlabel
          {\csname p@#1\expandafter\endcsname\csname the#1\endcsname}}}
    \ExplSyntaxOn
    \NewSocketPlug{tagsupport/para/restore}{default}{
      \tl_set:Nn\l__tag_para_main_tag_tl{text-unit}
      \tl_set_eq:NN\l__tag_para_tag_tl\l__tag_para_tag_default_tl
      \bool_set_false:N\l__tag_para_flattened_bool
      \int_zero:N\l__tag_block_flattened_level_int
      \bool_set_true:N\l__tag_para_bool}
    \AssignSocketPlug{tagsupport/para/restore}{default}
    \NewSocketPlug{tagsupport/recordtarget}{kernel}{
      \tl_if_blank:VF\@currentHref{\prop_gput:Nee\g__tag_struct_dest_num_prop{\@currentHref}{\tag_get:n{struct_num}}}}
    \AssignSocketPlug{tagsupport/recordtarget}{kernel}
    \ExplSyntaxOff
    """#
}
