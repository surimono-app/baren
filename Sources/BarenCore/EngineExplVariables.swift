// LaTeX3-derived definitions are adapted for Baren and remain under LPPL-1.3c-or-later.
// Originals: l3tl, l3str, l3clist, l3seq, l3prop, l3bool, l3int, l3skip,
// and l3box in l3kernel 2025-01-18. See Notices/LaTeX-command-format.md.
extension EngineJob {
    static let explStringUseDefinitions = #"""
    \ExplSyntaxOn
    \let\str_use:N\tl_use:N
    \long\def\str_use:c#1{\exp_after:wN\str_use:N\cs:w#1\cs_end:}
    \long\def\tl_use:c#1{\exp_after:wN\tl_use:N\cs:w#1\cs_end:}
    \ExplSyntaxOff
    """#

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
    % Resolve both helpers when called, including through a saved wrapper.
    \protected\long\def\muskip_new:N#1{
      \__kernel_chk_if_free_cs:N#1\cs:w newmuskip\cs_end:#1}
    \cs_generate_variant:Nn\muskip_new:N{c}
    \cs_generate_variant:Nn\box_new:N{c}
    \let\tex_global:D\global \let\tex_advance:D\advance
    \global\chardef\c_zero_int=0\relax
    \global\mathchardef\c_one_int=1\relax
    \protected\long\def\int_gzero:N#1{\tex_global:D#1=\c_zero_int}
    \protected\long\def\int_gincr:N#1{\tex_global:D\tex_advance:D#1\c_one_int}
    \protected\long\def\int_gdecr:N#1{\tex_global:D\tex_advance:D#1-\c_one_int}
    % Retain the numbered register observed in the pinned LaTeX format without
    % advancing user allocation. This remains an ordinary mutable count.
    \countdef\g__kernel_prg_map_int=31~
    \let\tl_if_exist:NTF\cs_if_exist:NTF
    \protected\long\def\tl_gclear:N#1{\tex_global:D\tex_let:D#1\c_empty_tl}
    \protected\long\def\tl_gclear_new:N#1{\tl_if_exist:NTF#1{\tl_gclear:N#1}{\tl_new:N#1}}
    \cs_generate_variant:Nn\tl_gclear_new:N{c}
    \cs_generate_variant:Nn\tl_gset:Nn{cn}
    \ExplSyntaxOff
    """#
}
