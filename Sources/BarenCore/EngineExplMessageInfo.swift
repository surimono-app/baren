// LaTeX3-derived definitions are adapted for Baren and remain under LPPL-1.3c-or-later.
// Original: l3msg.dtx in l3kernel 2025-01-18.
// See Notices/LaTeX-command-format.md.
extension EngineJob {
    // Information messages use the existing virtual log stream. The same
    // catalog lookup and argument preparation still run for hidden messages.
    // Only the log write is subject to the module route.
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
        {\baren@deliverinfo{#1}{#2}{\iow_log:e{Package~#1~Info:~\use:c{\c__msg_text_prefix_tl#1/#2}{#3}{#4}{#5}{#6}}}}
        {\errmessage{LaTeX~Error:~Unknown~message~'#2'~for~module~'#1'.}}}
    \ExplSyntaxOff
    """#

    // l3msg looks for the most specific module on the path module/name.
    // Carry the inherited delivery action while consuming slash-delimited
    // components. The last component names the message, never a module.
    // An explicit info action masks a parent; removal restores inheritance.
    static let explMessageRedirectDefinitions = #"""
    \ExplSyntaxOn
    \prop_new:N\l__msg_redirect_info_prop
    \protected\long\def\msg_redirect_module:nnn#1#2#3{
      \str_if_eq:nnTF{#2}{info}
        {\tl_if_empty:nTF{#3}
           {\prop_remove:Nn\l__msg_redirect_info_prop{/#1}}
           {\str_case:nnF{#3}{
              {info}{\prop_put:Nnn\l__msg_redirect_info_prop{/#1}{info}}
              {none}{\prop_put:Nnn\l__msg_redirect_info_prop{/#1}{none}}}
              {\errmessage{Unsupported~expl3~message~redirection~target}}}}
        {\errmessage{Unsupported~expl3~message~redirection~class}}}
    \protected\long\def\baren@routeinfo#1#2#3/#4\s__msg_stop{
      \tl_if_empty:nTF{#4}{#2}{
        \prop_if_in:NnTF\l__msg_redirect_info_prop{#1/#3}
          {\str_if_eq:eeTF{\prop_item:Nn\l__msg_redirect_info_prop{#1/#3}}{none}
             {\baren@routeinfo{#1/#3}{\use_none:n}}
             {\baren@routeinfo{#1/#3}{\use:n}}}
          {\baren@routeinfo{#1/#3}{#2}}
        #4\s__msg_stop}}
    \protected\long\def\baren@deliverinfo#1#2{
      \prop_if_empty:NTF\l__msg_redirect_info_prop
        {\use:n}
        {\baren@routeinfo{}{\use:n}#1/#2/\s__msg_stop}}
    \ExplSyntaxOff
    """#
}
