// LaTeX3-derived definitions are adapted for Baren and remain under LPPL-1.3c-or-later.
// Originals: l3box, l3prg and l3skip in l3kernel 2025-01-18.
// See Notices/LaTeX-command-format.md.
extension EngineJob {
    static let explBoxMovementDefinitions = #"""
    \ExplSyntaxOn
    \let\__box_dim_eval:w\dimexpr
    \long\def\__box_dim_eval:n#1{\__box_dim_eval:w#1\scan_stop:}
    \protected\long\def\box_move_up:nn#1#2{\tex_raise:D\__box_dim_eval:n{#1}#2}
    \ExplSyntaxOff
    """#

    static let explBoxDefinitions = #"""
    \ExplSyntaxOn
    % Fixed e-TeX registers from the reference format. Do not allocate them
    % again or shift the register numbers of the document's own \newbox calls.
    \chardef\c_empty_box=12~ \chardef\l_tmpa_box=13~ \chardef\l_tmpb_box=14~
    \chardef\g_tmpa_box=15~ \chardef\g_tmpb_box=16~
    \dimendef\c_zero_dim=14~
    \let\tex_hbox:D\hbox \let\tex_vbox:D\vbox \let\tex_hss:D\hss
    \let\tex_setbox:D\setbox \let\tex_box:D\box \let\tex_copy:D\copy
    \let\tex_wd:D\wd \let\tex_ht:D\ht \let\tex_dp:D\dp
    \let\tex_unhcopy:D\unhcopy \let\tex_unhbox:D\unhbox
    \let\tex_unvcopy:D\unvcopy \let\tex_unvbox:D\unvbox
    \let\tex_ifhbox:D\ifhbox \let\tex_ifvbox:D\ifvbox \let\tex_ifvoid:D\ifvoid
    \let\box_use:N\tex_copy:D \let\box_use_drop:N\tex_box:D
    \let\box_wd:N\tex_wd:D \let\box_ht:N\tex_ht:D \let\box_dp:N\tex_dp:D
    \let\hbox_unpack:N\tex_unhcopy:D \let\hbox_unpack_drop:N\tex_unhbox:D
    \let\vbox_unpack:N\tex_unvcopy:D \let\vbox_unpack_drop:N\tex_unvbox:D
    \cs_generate_variant:Nn\box_use:N{c}
    \cs_generate_variant:Nn\box_use_drop:N{c}
    \cs_generate_variant:Nn\box_wd:N{c}
    \cs_generate_variant:Nn\box_ht:N{c}
    \cs_generate_variant:Nn\box_dp:N{c}
    \cs_generate_variant:Nn\hbox_unpack:N{c}
    \cs_generate_variant:Nn\hbox_unpack_drop:N{c}
    \cs_generate_variant:Nn\vbox_unpack:N{c}
    \cs_generate_variant:Nn\vbox_unpack_drop:N{c}

    \prg_new_eq_conditional:NNn\box_if_exist:N\cs_if_exist:N{TF,T,F,p}
    \prg_new_eq_conditional:NNn\box_if_exist:c\cs_if_exist:c{TF,T,F,p}
    \let\if_hbox:N\tex_ifhbox:D \let\if_vbox:N\tex_ifvbox:D \let\if_box_empty:N\tex_ifvoid:D
    \prg_new_conditional:Npnn\box_if_horizontal:N#1{p,T,F,TF}{
      \if_hbox:N#1\prg_return_true:\else:\prg_return_false:\fi:}
    \prg_new_conditional:Npnn\box_if_vertical:N#1{p,T,F,TF}{
      \if_vbox:N#1\prg_return_true:\else:\prg_return_false:\fi:}
    \prg_new_conditional:Npnn\box_if_empty:N#1{p,T,F,TF}{
      \if_box_empty:N#1\prg_return_true:\else:\prg_return_false:\fi:}
    \prg_generate_conditional_variant:Nnn\box_if_horizontal:N{c}{p,T,F,TF}
    \prg_generate_conditional_variant:Nnn\box_if_vertical:N{c}{p,T,F,TF}
    \prg_generate_conditional_variant:Nnn\box_if_empty:N{c}{p,T,F,TF}

    \protected\long\def\box_set_eq:NN#1#2{\tex_setbox:D#1\tex_copy:D#2}
    \protected\long\def\box_gset_eq:NN#1#2{\tex_global:D\tex_setbox:D#1\tex_copy:D#2}
    \protected\long\def\box_set_eq_drop:NN#1#2{\tex_setbox:D#1\tex_box:D#2}
    \protected\long\def\box_gset_eq_drop:NN#1#2{\tex_global:D\tex_setbox:D#1\tex_box:D#2}
    \cs_generate_variant:Nn\box_set_eq:NN{c,Nc,cc}
    \cs_generate_variant:Nn\box_gset_eq:NN{c,Nc,cc}
    \cs_generate_variant:Nn\box_set_eq_drop:NN{c,Nc,cc}
    \cs_generate_variant:Nn\box_gset_eq_drop:NN{c,Nc,cc}
    \protected\long\def\box_clear:N#1{\box_set_eq:NN#1\c_empty_box}
    \protected\long\def\box_gclear:N#1{\box_gset_eq:NN#1\c_empty_box}
    \protected\long\def\box_clear_new:N#1{\box_if_exist:NTF#1{\box_clear:N#1}{\box_new:N#1}}
    \protected\long\def\box_gclear_new:N#1{\box_if_exist:NTF#1{\box_gclear:N#1}{\box_new:N#1}}
    \cs_generate_variant:Nn\box_clear:N{c}
    \cs_generate_variant:Nn\box_gclear:N{c}
    \cs_generate_variant:Nn\box_clear_new:N{c}
    \cs_generate_variant:Nn\box_gclear_new:N{c}

    \protected\long\def\hbox:n#1{\tex_hbox:D\scan_stop:{\color_group_begin:#1\color_group_end:}}
    \protected\long\def\hbox_set:Nn#1#2{\tex_setbox:D#1\tex_hbox:D{\color_group_begin:#2\color_group_end:}}
    \protected\long\def\hbox_gset:Nn#1#2{
      \tex_global:D\tex_setbox:D#1\tex_hbox:D{\color_group_begin:#2\color_group_end:}}
    \protected\long\def\vbox:n#1{\tex_vbox:D{\color_group_begin:#1\par\color_group_end:}}
    \protected\long\def\vbox_set:Nn#1#2{\tex_setbox:D#1\tex_vbox:D{\color_group_begin:#2\par\color_group_end:}}
    \protected\long\def\vbox_gset:Nn#1#2{
      \tex_global:D\tex_setbox:D#1\tex_vbox:D{\color_group_begin:#2\par\color_group_end:}}
    \cs_generate_variant:Nn\hbox_set:Nn{c}
    \cs_generate_variant:Nn\hbox_gset:Nn{c}
    \cs_generate_variant:Nn\vbox_set:Nn{c}
    \cs_generate_variant:Nn\vbox_gset:Nn{c}
    \protected\long\def\hbox_to_zero:n#1{
      \tex_hbox:D to\c_zero_dim{\color_group_begin:#1\color_group_end:}}
    \protected\long\def\hbox_overlap_center:n#1{\hbox_to_zero:n{\tex_hss:D#1\tex_hss:D}}
    \protected\long\def\hbox_overlap_left:n#1{\hbox_to_zero:n{\tex_hss:D#1}}
    \protected\long\def\hbox_overlap_right:n#1{\hbox_to_zero:n{#1\tex_hss:D}}
    \ExplSyntaxOff
    """#
}
