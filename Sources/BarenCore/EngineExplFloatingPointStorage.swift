// LaTeX3-derived definitions are adapted for Baren and remain under LPPL-1.3c-or-later.
// Originals: l3fp-basics.dtx, l3fp-assign.dtx, and l3fp-logic.dtx,
// l3kernel 2025-01-18. See Notices/LaTeX-command-format.md.
extension EngineJob {
    // Floating-point variables retain the original token representation. These
    // storage operations preserve meaning independently of literal conversion.
    static let explFloatingPointStorageDefinitions = #"""
    \ExplSyntaxOn
    \let\__fp_sep:\right
    \protected\long\def\__fp_misused:n#1{
      \msg_error:nne{fp}{misused}{\fp_to_tl:n{#1}}}
    \protected\long\def\__fp_chk:w#1\__fp_sep:{
      \__fp_misused:n{\s__fp\__fp_chk:w#1\__fp_sep:}}
    \def\c_zero_fp{\s__fp\__fp_chk:w00\s__fp_exact\__fp_sep:}
    \def\c_minus_zero_fp{\s__fp\__fp_chk:w02\s__fp_exact\__fp_sep:}
    \def\c_inf_fp{\s__fp\__fp_chk:w20\s__fp_exact\__fp_sep:}
    \def\c_minus_inf_fp{\s__fp\__fp_chk:w22\s__fp_exact\__fp_sep:}
    \def\c_nan_fp{\s__fp\__fp_chk:w31\s__fp_exact\__fp_sep:}
    \protected\long\def\fp_new:N#1{\cs_new_eq:NN#1\c_zero_fp}
    \cs_generate_variant:Nn\fp_new:N{c}
    \let\fp_set_eq:NN\tl_set_eq:NN
    \let\fp_gset_eq:NN\tl_gset_eq:NN
    \cs_generate_variant:Nn\fp_set_eq:NN{c,Nc,cc}
    \cs_generate_variant:Nn\fp_gset_eq:NN{c,Nc,cc}
    \let\fp_if_exist_p:N\cs_if_exist_p:N
    \let\fp_if_exist:NTF\cs_if_exist:NTF
    \let\fp_if_exist:NT\cs_if_exist:NT
    \let\fp_if_exist:NF\cs_if_exist:NF
    \let\fp_if_exist_p:c\cs_if_exist_p:c
    \let\fp_if_exist:cTF\cs_if_exist:cTF
    \let\fp_if_exist:cT\cs_if_exist:cT
    \let\fp_if_exist:cF\cs_if_exist:cF
    \protected\long\def\fp_zero:N#1{\fp_set_eq:NN#1\c_zero_fp}
    \protected\long\def\fp_gzero:N#1{\fp_gset_eq:NN#1\c_zero_fp}
    \cs_generate_variant:Nn\fp_zero:N{c}
    \cs_generate_variant:Nn\fp_gzero:N{c}
    \protected\long\def\fp_zero_new:N#1{
      \fp_if_exist:NTF#1{\fp_zero:N#1}{\fp_new:N#1}}
    \protected\long\def\fp_gzero_new:N#1{
      \fp_if_exist:NTF#1{\fp_gzero:N#1}{\fp_new:N#1}}
    \cs_generate_variant:Nn\fp_zero_new:N{c}
    \cs_generate_variant:Nn\fp_gzero_new:N{c}
    \fp_new:N\l_tmpa_fp
    \fp_new:N\l_tmpb_fp
    \fp_new:N\g_tmpa_fp
    \fp_new:N\g_tmpb_fp
    \ExplSyntaxOff
    """# + explFloatingPointLiteralDefinitions
}
