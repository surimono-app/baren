// LaTeX3-derived definitions are adapted for Baren and remain under LPPL-1.3c-or-later.
// Original: l3basics.dtx in l3kernel 2025-01-18.
// See Notices/LaTeX-command-format.md.
extension EngineJob {
    static let explMeaningCopyDefinitions = #"""
    \ExplSyntaxOn
    \let\tex_global:D\global
    \let\tex_let:D\let
    \protected\long\def\cs_set_eq:NN#1{\tex_let:D#1=~}
    \protected\long\def\cs_set_eq:cN{\exp_args:Nc\cs_set_eq:NN}
    \protected\long\def\cs_set_eq:Nc{\exp_args:NNc\cs_set_eq:NN}
    \protected\long\def\cs_set_eq:cc{\exp_args:Ncc\cs_set_eq:NN}
    \protected\long\def\cs_gset_eq:NN{\tex_global:D\cs_set_eq:NN}
    \protected\long\def\cs_gset_eq:cN{\exp_args:Nc\cs_gset_eq:NN}
    \protected\long\def\cs_gset_eq:Nc{\exp_args:NNc\cs_gset_eq:NN}
    \protected\long\def\cs_gset_eq:cc{\exp_args:Ncc\cs_gset_eq:NN}
    \protected\long\def\cs_new_eq:NN#1{
      \__kernel_chk_if_free_cs:N#1\tex_global:D\cs_set_eq:NN#1}
    \protected\long\def\cs_new_eq:cN{\exp_args:Nc\cs_new_eq:NN}
    \protected\long\def\cs_new_eq:Nc{\exp_args:NNc\cs_new_eq:NN}
    \protected\long\def\cs_new_eq:cc{\exp_args:Ncc\cs_new_eq:NN}
    \ExplSyntaxOff
    """#
}
