// LaTeX3-derived definitions are adapted for Baren and remain under LPPL-1.3c-or-later.
// Originals: l3str and l3tl in l3kernel 2025-01-18.
// See Notices/LaTeX-command-format.md.
extension EngineJob {
    static let explStringAssignmentDefinitions = #"""
    \ExplSyntaxOn
    \protected\long\def\tl_set_eq:NN#1#2{\tex_let:D#1=~#2}
    \protected\long\def\tl_gset_eq:NN#1#2{\tex_global:D\tex_let:D#1=~#2}
    \cs_generate_variant:Nn\tl_set_eq:NN{cN,Nc,cc}
    \cs_generate_variant:Nn\tl_gset_eq:NN{cN,Nc,cc}
    \let\str_set_eq:NN\tl_set_eq:NN
    \let\str_gset_eq:NN\tl_gset_eq:NN
    \cs_generate_variant:Nn\str_set_eq:NN{c,Nc,cc}
    \cs_generate_variant:Nn\str_gset_eq:NN{c,Nc,cc}
    \ExplSyntaxOff
    """#

    // Expand the variable itself once, then stringify its replacement
    // without executing control sequences stored in the token list.
    static let explStringConversionDefinitions = #"""
    \ExplSyntaxOn
    \long\def\tl_to_str:N#1{\__kernel_tl_to_str:w\exp_after:wN{#1}}
    \cs_generate_variant:Nn\tl_to_str:N{c}
    \ExplSyntaxOff
    """#
}
