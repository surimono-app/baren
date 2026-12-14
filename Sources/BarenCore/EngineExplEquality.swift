// LaTeX3-derived definitions are adapted for Baren and remain under LPPL-1.3c-or-later.
// Originals: l3basics and l3tl in l3kernel 2025-01-18.
// See Notices/LaTeX-command-format.md.
extension EngineJob {
    static let explEqualityDefinitions = #"""
    \ExplSyntaxOn
    \prg_new_conditional:Npnn\cs_if_eq:NN#1#2{p,T,F,TF}{
      \if_meaning:w#1#2\prg_return_true:\else:\prg_return_false:\fi:}
    \cs_generate_variant:Nn\cs_if_eq_p:NN{cN,Nc,cc}
    \cs_generate_variant:Nn\cs_if_eq:NNTF{cN,Nc,cc}
    \cs_generate_variant:Nn\cs_if_eq:NNT{cN,Nc,cc}
    \cs_generate_variant:Nn\cs_if_eq:NNF{cN,Nc,cc}
    \tl_new:N\l__tl_internal_b_tl
    \prg_new_protected_conditional:Npnn\tl_if_eq:Nn#1#2{T,F,TF}{
      \group_begin:
        \tl_set:Nn\l__tl_internal_b_tl{#2}
        \exp_after:wN
      \group_end:
      \if_meaning:w#1\l__tl_internal_b_tl
        \prg_return_true:
      \else:
        \prg_return_false:
      \fi:}
    \prg_generate_conditional_variant:Nnn\tl_if_eq:Nn{c}{TF,T,F}
    \ExplSyntaxOff
    """#

    static let explTokenListEqualityDefinitions = #"""
    \ExplSyntaxOn
    \tl_new:N\l__tl_internal_a_tl
    \prg_new_protected_conditional:Npnn\tl_if_eq:nn#1#2{T,F,TF}{
      \group_begin:
        \tl_set:Nn\l__tl_internal_a_tl{#1}
        \tl_set:Nn\l__tl_internal_b_tl{#2}
        \exp_after:wN
      \group_end:
      \if_meaning:w\l__tl_internal_a_tl\l__tl_internal_b_tl
        \prg_return_true:
      \else:
        \prg_return_false:
      \fi:}
    \prg_generate_conditional_variant:Nnn\tl_if_eq:nn{nV,ne,nx,V,e,ee,x,xx}{TF,T,F}
    \ExplSyntaxOff
    """#
}
