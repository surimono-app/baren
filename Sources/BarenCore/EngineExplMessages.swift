// LaTeX3-derived definitions are adapted for Baren and remain under LPPL-1.3c-or-later.
// Original: l3msg in l3kernel 2025-01-18.
// See Notices/LaTeX-command-format.md for original sources and maintenance.
extension EngineJob {
    // Message arguments are stringified before interpolation. Error delivery
    // uses Baren's diagnostic mechanism; terminal wrapping and redirection
    // classes are not implemented by this bounded error interface.
    static let explMessageErrorDefinitions = #"""
    \ExplSyntaxOn
    \protected\long\def\msg_error:nnnnnn#1#2#3#4#5#6{%
      \use:e{\exp_not:n{\baren@messageerror{#1}{#2}}%
        {\tl_to_str:n{#3}}{\tl_to_str:n{#4}}{\tl_to_str:n{#5}}{\tl_to_str:n{#6}}}}
    \protected\long\def\msg_error:nnnnn#1#2#3#4#5{\msg_error:nnnnnn{#1}{#2}{#3}{#4}{#5}{}}
    \protected\long\def\msg_error:nnnn#1#2#3#4{\msg_error:nnnnnn{#1}{#2}{#3}{#4}{}{}}
    \protected\long\def\msg_error:nnn#1#2#3{\msg_error:nnnnnn{#1}{#2}{#3}{}{}{}}
    \protected\long\def\msg_error:nn#1#2{\msg_error:nnnnnn{#1}{#2}{}{}{}{}}
    \cs_generate_variant:Nn\msg_error:nnn{nnV,nne,nnx}
    \cs_generate_variant:Nn\msg_error:nnnn{nnVV,nnVn,nnnV,nnne,nnnx,nnee,nnxx}
    \cs_generate_variant:Nn\msg_error:nnnnn{nnnee,nnnxx,nneee,nnxxx}
    \cs_generate_variant:Nn\msg_error:nnnnnn{nneeee,nnxxxx}
    \protected\long\def\baren@messageerror#1#2#3#4#5#6{%
      \msg_if_exist:nnTF{#1}{#2}
        {\errmessage{\str_if_eq:nnTF{#1}{LaTeX}{LaTeX}{Package~#1}~Error:~%
          \use:c{\c__msg_text_prefix_tl#1/#2}{#3}{#4}{#5}{#6}}}
        {\errmessage{LaTeX~Error:~Unknown~message~'#2'~for~module~'#1'.}}}
    \ExplSyntaxOff
    """#
}
