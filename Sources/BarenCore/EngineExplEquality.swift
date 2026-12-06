// LaTeX3-derived definitions are adapted for Baren and remain under LPPL-1.3c-or-later.
// Original: l3basics in l3kernel 2025-01-18.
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
    \ExplSyntaxOff
    """#
}
