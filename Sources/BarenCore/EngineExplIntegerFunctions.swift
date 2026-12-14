// LaTeX3-derived definitions are adapted for Baren and remain under LPPL-1.3c-or-later.
// Originals: l3int and l3prg in l3kernel 2025-01-18.
// See Notices/LaTeX-command-format.md.
extension EngineJob {
    func expandExplIntegerStepError() throws {
        throw fail("Integer step cannot be zero")
    }

    static let explIntegerFunctionDefinitions = #"""
    \ExplSyntaxOn
    \let\int_value:w\number
    \let\__int_eval:w\tex_numexpr:D
    \let\__int_eval_end:\tex_relax:D
    \let\if_int_compare:w\tex_ifnum:D
    \let\__int_sep:\right
    \use:nn{\cs_new_eq:NN\exp_stop_f:}{~}
    \long\def\prg_break:#1\prg_break_point:{}
    \prg_set_conditional:Npnn\int_compare:nNn#1#2#3{p,T,F,TF}{
      \if_int_compare:w\__int_eval:w#1#2\__int_eval:w#3\__int_eval_end:
        \prg_return_true:\else:\prg_return_false:\fi:}
    \long\def\int_max:nn#1#2{
      \int_value:w\exp_after:wN\__int_maxmin:wwN
      \int_value:w\__int_eval:w#1\exp_after:wN\__int_sep:
      \int_value:w\__int_eval:w#2\__int_sep:>\exp_stop_f:}
    \long\def\int_min:nn#1#2{
      \int_value:w\exp_after:wN\__int_maxmin:wwN
      \int_value:w\__int_eval:w#1\exp_after:wN\__int_sep:
      \int_value:w\__int_eval:w#2\__int_sep:<\exp_stop_f:}
    \long\def\__int_maxmin:wwN#1\__int_sep:#2\__int_sep:#3{
      \if_int_compare:w#1#3#2~#1\else:#2\fi:}
    \long\def\int_step_function:nnnN#1#2#3{
      \exp_after:wN\__int_step:w
      \int_value:w\__int_eval:w#1\exp_after:wN\__int_sep:
      \int_value:w\__int_eval:w#2\exp_after:wN\__int_sep:
      \int_value:w\__int_eval:w#3\__int_sep:}
    \long\def\__int_step:w#1\__int_sep:#2\__int_sep:#3\__int_sep:#4{
      \int_compare:nNnTF{#2}>\c_zero_int{\__int_step:Nw>}{
        \if_meaning:w0#2\exp_after:wN\use_ii:nn\fi:
        \use_none:n{\baren@zerointstep\prg_break:}\__int_step:Nw<}
      #1\__int_sep:{#2}{#3}{#4}\prg_break_point:}
    \long\def\__int_step:Nw#1#2\__int_sep:#3#4#5{
      \if_int_compare:w#2#1#4\exp_stop_f:\prg_break:n\fi:
      #5{#2}\exp_after:wN\__int_step:Nw\exp_after:wN#1
      \int_value:w\__int_eval:w#2+#3\__int_sep:{#3}{#4}{#5}}
    \long\def\int_step_function:nN{\int_step_function:nnnN\c_one_int\c_one_int}
    \long\def\int_step_function:nnN#1{\int_step_function:nnnN{#1}\c_one_int}
    \let\int_step_tokens:nn\int_step_function:nN
    \let\int_step_tokens:nnn\int_step_function:nnN
    \let\int_step_tokens:nnnn\int_step_function:nnnN
    % Inline iteration retains the kernel's shared counter, live definition
    % setter, generated protected callback, and mapping cleanup boundary.
    \protected\long\def\int_step_inline:nn{\int_step_inline:nnnn{1}{1}}
    \protected\long\def\int_step_inline:nnn#1{\int_step_inline:nnnn{#1}{1}}
    \protected\long\def\int_step_inline:nnnn{
      \int_gincr:N\g__kernel_prg_map_int
      \exp_args:NNc\__int_step:NNnnnn\cs_gset_protected:Npn
        {__int_map_\int_use:N\g__kernel_prg_map_int :w}}
    \protected\long\def\__int_step:NNnnnn#1#2#3#4#5#6{
      #1#2##1{#6}
      \int_step_function:nnnN{#3}{#4}{#5}#2
      \prg_break_point:Nn\scan_stop:{\int_gdecr:N\g__kernel_prg_map_int}}
    \ExplSyntaxOff
    """#

    static let explAlignmentGroupDefinitions = #"""
    \ExplSyntaxOn
    % l3prg: the skipped brace changes alignment depth. Its opposite
    % is read as character code zero and never opens a TeX group.
    \group_begin:
      \catcode`\^^@=2~
      \cs_new:Npn\group_align_safe_begin:{\exp:w\if_false:{\fi:`^^@\exp_stop_f:}
      \catcode`\^^@=1~
      \cs_new:Npn\group_align_safe_end:{\exp:w`^^@\if_false:}\fi:\exp_stop_f:}
    \group_end:
    \ExplSyntaxOff
    """#
}
