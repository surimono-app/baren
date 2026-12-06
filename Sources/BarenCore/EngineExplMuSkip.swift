// LaTeX3-derived definitions are adapted for Baren and remain under LPPL-1.3c-or-later.
// Original: l3skip in l3kernel 2025-01-18.
// See Notices/LaTeX-command-format.md.
extension EngineJob {
    static let explMuSkipDefinitions = #"""
    \ExplSyntaxOn
    \let\tex_muexpr:D\muexpr
    \let\tex_the:D\the
    \protected\long\def\muskip_const:Nn#1#2{
      \muskip_new:N#1\tex_global:D#1=\muskip_eval:n{#2}\scan_stop:}
    \cs_generate_variant:Nn\muskip_const:Nn{c}
    \protected\long\def\muskip_zero:N#1{#1=\c_zero_muskip}
    \protected\long\def\muskip_gzero:N#1{\tex_global:D#1=\c_zero_muskip}
    \cs_generate_variant:Nn\muskip_zero:N{c}
    \cs_generate_variant:Nn\muskip_gzero:N{c}
    \protected\long\def\muskip_zero_new:N#1{
      \muskip_if_exist:NTF#1{\muskip_zero:N#1}{\muskip_new:N#1}}
    \protected\long\def\muskip_gzero_new:N#1{
      \muskip_if_exist:NTF#1{\muskip_gzero:N#1}{\muskip_new:N#1}}
    \cs_generate_variant:Nn\muskip_zero_new:N{c}
    \cs_generate_variant:Nn\muskip_gzero_new:N{c}
    \let\muskip_if_exist_p:N\cs_if_exist_p:N
    \let\muskip_if_exist:NT\cs_if_exist:NT
    \let\muskip_if_exist:NF\cs_if_exist:NF
    \let\muskip_if_exist:NTF\cs_if_exist:NTF
    \let\muskip_if_exist_p:c\cs_if_exist_p:c
    \let\muskip_if_exist:cT\cs_if_exist:cT
    \let\muskip_if_exist:cF\cs_if_exist:cF
    \let\muskip_if_exist:cTF\cs_if_exist:cTF
    \protected\long\def\muskip_set:Nn#1#2{#1=\tex_muexpr:D#2\scan_stop:}
    \protected\long\def\muskip_gset:Nn#1#2{\tex_global:D#1=\tex_muexpr:D#2\scan_stop:}
    \cs_generate_variant:Nn\muskip_set:Nn{NV,c,cV}
    \cs_generate_variant:Nn\muskip_gset:Nn{NV,c,cV}
    \protected\long\def\muskip_set_eq:NN#1#2{#1=#2}
    \protected\long\def\muskip_gset_eq:NN#1#2{\tex_global:D#1=#2}
    \cs_generate_variant:Nn\muskip_set_eq:NN{c,Nc,cc}
    \cs_generate_variant:Nn\muskip_gset_eq:NN{c,Nc,cc}
    \protected\long\def\muskip_add:Nn#1#2{\tex_advance:D#1\tex_muexpr:D#2\scan_stop:}
    \protected\long\def\muskip_gadd:Nn#1#2{\tex_global:D\tex_advance:D#1\tex_muexpr:D#2\scan_stop:}
    \protected\long\def\muskip_sub:Nn#1#2{\tex_advance:D#1-\tex_muexpr:D#2\scan_stop:}
    \protected\long\def\muskip_gsub:Nn#1#2{\tex_global:D\tex_advance:D#1-\tex_muexpr:D#2\scan_stop:}
    \cs_generate_variant:Nn\muskip_add:Nn{c}
    \cs_generate_variant:Nn\muskip_gadd:Nn{c}
    \cs_generate_variant:Nn\muskip_sub:Nn{c}
    \cs_generate_variant:Nn\muskip_gsub:Nn{c}
    \long\def\muskip_eval:n#1{\muskip_use:N\tex_muexpr:D#1\scan_stop:}
    \let\muskip_use:N\dim_use:N
    \long\def\dim_use:c#1{\tex_the:D\cs:w#1\cs_end:}
    \let\muskip_use:c\dim_use:c
    \ExplSyntaxOff
    """#
}
