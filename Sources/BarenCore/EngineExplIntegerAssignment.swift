// LaTeX3-derived definitions are adapted for Baren and remain under LPPL-1.3c-or-later.
// Original: l3int in l3kernel 2025-01-18.
// See Notices/LaTeX-command-format.md.
extension EngineJob {
    static let explIntegerAssignmentDefinitions = #"""
    \ExplSyntaxOn
    \protected\long\def\int_set_eq:NN#1#2{#1=#2}
    \protected\long\def\int_gset_eq:NN#1#2{\tex_global:D#1=#2}
    \protected\long\def\int_gset:Nn#1#2{
      \tex_global:D#1=\__int_eval:w#2\__int_eval_end:}
    \cs_generate_variant:Nn\int_set_eq:NN{c,Nc,cc}
    \cs_generate_variant:Nn\int_gset_eq:NN{c,Nc,cc}
    \ExplSyntaxOff
    """#
}
