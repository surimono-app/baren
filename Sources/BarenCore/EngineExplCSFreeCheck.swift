// LaTeX3-derived definitions are adapted for Baren and remain under LPPL-1.3c-or-later.
// Originals: l3basics.dtx, l3token.dtx, and l3msg.dtx in l3kernel 2025-01-18.
// See Notices/LaTeX-command-format.md.
extension EngineJob {
    static let explCSFreeCheckDefinitions = #"""
    \ExplSyntaxOn
    \let\token_to_str:N\string
    \let\token_to_meaning:N\meaning
    \let\tex_romannumeral:D\romannumeral
    \long\def\cs_to_str:N{
      \tex_romannumeral:D
        \if:w\token_to_str:N\ \__cs_to_str:w\fi:
        \exp_after:wN\__cs_to_str:N\token_to_str:N}
    \long\def\__cs_to_str:N#1{\c_zero_int}
    \long\def\__cs_to_str:w#1\__cs_to_str:N{
      -\int_value:w\fi:\exp_after:wN\c_zero_int}
    \protected\long\def\__kernel_chk_if_free_cs:N#1{
      \cs_if_free:NF#1{
        \msg_error:nnee{kernel}{command-already-defined}
          {\token_to_str:N#1}{\token_to_meaning:N#1}}}
    \protected\long\def\__kernel_chk_if_free_cs:c{
      \exp_args:Nc\__kernel_chk_if_free_cs:N}
    % Keep the established diagnostic wording while retaining the current
    % message definition and handler as the original extension points.
    \msg_new:nnn{kernel}{command-already-defined}
      {Control~sequence~already~defined:~#1}
    \ExplSyntaxOff
    """#

    static let explMacroSpecDefinitions = #"""
    \ExplSyntaxOn
    % Split the current meaning as characters. Delimiters from detokenize
    % must have category 12, including the letters of "macro:".
    \let\cs_meaning:N\meaning
    \long\def\cs_meaning:c#1{
      \if_cs_exist:w#1\cs_end:\exp_after:wN\use_i:nn
      \else:\exp_after:wN\use_ii:nn\fi:
      {\exp_args:Nc\cs_meaning:N{#1}}{\tl_to_str:n{undefined}}}
    \let\token_to_meaning:c\cs_meaning:c
    \use:e{
      \exp_not:n{\long\def\__token_if_macro_p:w#1}
      \tl_to_str:n{ma}\exp_not:n{#2}\tl_to_str:n{:}\exp_not:n{#3\s__token_stop}}
      {\str_if_eq:nnTF{#2}{cro}}
    \use:e{
      \exp_not:n{\long\def\token_if_macro:NTF#1}
      {\exp_not:n{\exp_after:wN\__token_if_macro_p:w\token_to_meaning:N#1}
        \tl_to_str:n{ma:}\exp_not:N\s__token_stop}}
    \long\def\token_if_macro:NT#1#2{\token_if_macro:NTF#1{#2}{}}
    \long\def\token_if_macro:NF#1#2{\token_if_macro:NTF#1{}{#2}}
    \long\def\token_if_macro_p:N#1{\token_if_macro:NTF#1\c_true_bool\c_false_bool}
    \use:e{
      \exp_not:n{\long\def\__kernel_prefix_arg_replacement:wN#1}
      \tl_to_str:n{macro:}\exp_not:n{#2->#3\s__kernel_stop#4}}
      {#4{#1}{#2}{#3}}
    \long\def\cs_prefix_spec:N#1{
      \token_if_macro:NTF#1{
        \exp_after:wN\__kernel_prefix_arg_replacement:wN
          \token_to_meaning:N#1\s__kernel_stop\use_i:nnn}{\scan_stop:}}
    \long\def\cs_parameter_spec:N#1{
      \token_if_macro:NTF#1{
        \exp_after:wN\__kernel_prefix_arg_replacement:wN
          \token_to_meaning:N#1\s__kernel_stop\use_ii:nnn}{\scan_stop:}}
    \long\def\cs_replacement_spec:N#1{
      \token_if_macro:NTF#1{
        \exp_after:wN\__kernel_prefix_arg_replacement:wN
          \token_to_meaning:N#1\s__kernel_stop\use_iii:nnn}{\scan_stop:}}
    \ExplSyntaxOff
    """#
}
