// LaTeX3-derived definitions are adapted for Baren and remain under LPPL-1.3c-or-later.
// Original: l3msg.dtx in l3kernel 2025-01-18.
// See Notices/LaTeX-command-format.md.
extension EngineJob {
    // Information messages use the existing virtual log stream. The same
    // bounded catalog and argument preparation rules as errors apply here;
    // terminal wrapping and message redirection remain outside this port.
    static let explMessageInfoDefinitions = #"""
    \ExplSyntaxOn
    \protected\long\def\msg_info:nnnnnn#1#2#3#4#5#6{
      \use:e{\exp_not:n{\baren@messageinfo{#1}{#2}}
        {\tl_to_str:n{#3}}{\tl_to_str:n{#4}}{\tl_to_str:n{#5}}{\tl_to_str:n{#6}}}}
    \protected\long\def\msg_info:nnnnn#1#2#3#4#5{\msg_info:nnnnnn{#1}{#2}{#3}{#4}{#5}{}}
    \protected\long\def\msg_info:nnnn#1#2#3#4{\msg_info:nnnnnn{#1}{#2}{#3}{#4}{}{}}
    \protected\long\def\msg_info:nnn#1#2#3{\msg_info:nnnnnn{#1}{#2}{#3}{}{}{}}
    \protected\long\def\msg_info:nn#1#2{\msg_info:nnnnnn{#1}{#2}{}{}{}{}}
    \cs_generate_variant:Nn\msg_info:nnn{nnV,nne,nnx}
    \cs_generate_variant:Nn\msg_info:nnnn{nnVV,nnVn,nnnV,nnne,nnnx,nnee,nnxx}
    \protected\long\def\baren@messageinfo#1#2#3#4#5#6{
      \msg_if_exist:nnTF{#1}{#2}
        {\iow_log:e{Package~#1~Info:~\use:c{\c__msg_text_prefix_tl#1/#2}{#3}{#4}{#5}{#6}}}
        {\errmessage{LaTeX~Error:~Unknown~message~'#2'~for~module~'#1'.}}}
    \ExplSyntaxOff
    """#
}
