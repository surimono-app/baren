// LaTeX3-derived definitions are adapted for Baren and remain under LPPL-1.3c-or-later.
// Originals: l3tl, l3str, l3clist, l3seq, l3prop, l3bool, l3int, l3skip,
// and l3box in l3kernel 2025-01-18. See Notices/LaTeX-command-format.md.
extension EngineJob {
    static let explVariableDefinitions = #"""
    \ExplSyntaxOn
    \cs_generate_variant:Nn\tl_new:N{c}
    \cs_generate_variant:Nn\str_new:N{c}
    % The original clist spelling is an alias of the token-list wrapper.
    % It continues to call tl_new:N when clist_new:N is later redefined.
    \let\clist_new:c\tl_new:c
    \cs_generate_variant:Nn\seq_new:N{c}
    \cs_generate_variant:Nn\prop_new:N{c}
    \cs_generate_variant:Nn\bool_new:N{c}
    \cs_generate_variant:Nn\int_new:N{c}
    \cs_generate_variant:Nn\dim_new:N{c}
    \cs_generate_variant:Nn\skip_new:N{c}
    \cs_generate_variant:Nn\box_new:N{c}
    \ExplSyntaxOff
    """#
}
