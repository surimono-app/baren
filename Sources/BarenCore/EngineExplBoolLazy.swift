// LaTeX3-derived definitions are adapted for Baren and remain under LPPL-1.3c-or-later.
// Originals: l3prg, l3quark, l3names and l3token in l3kernel 2025-01-18.
// See Notices/LaTeX-command-format.md for original sources and maintenance.
extension EngineJob {
    static let explBoolLazyDefinitions = #"""
    \ExplSyntaxOn
    \let\if_predicate:w\ifodd
    \long\def\bool_if_p:n#1{\baren@boolexpr{#1}\c_true_bool\c_false_bool}
    \prg_set_conditional:Npnn\bool_if:n#1{T,F,TF}{
      \if_predicate:w\bool_if_p:n{#1}
        \prg_return_true:\else:\prg_return_false:\fi:}
    \prg_new_conditional:Npnn\bool_lazy_and:nn#1#2{p,T,F,TF}{
      \if_predicate:w
        \bool_if:nTF{#1}{\bool_if_p:n{#2}}{\c_false_bool}
        \prg_return_true:\else:\prg_return_false:\fi:}
    \prg_new_conditional:Npnn\bool_lazy_or:nn#1#2{p,T,F,TF}{
      \if_predicate:w
        \bool_if:nTF{#1}{\c_true_bool}{\bool_if_p:n{#2}}
        \prg_return_true:\else:\prg_return_false:\fi:}
    \ExplSyntaxOff
    """#

    static let explPredicateDefinitions = #"""
    \ExplSyntaxOn
    \quark_new:N\q__bool_recursion_tail
    \quark_new:N\q__bool_recursion_stop
    \long\def\__bool_use_i_delimit_by_q_recursion_stop:nw#1#2\q__bool_recursion_stop{#1}
    \long\def\__bool_if_recursion_tail_stop_do:nn#1{
      \tl_if_empty:oTF
        {\__bool_if_recursion_tail:w{}#1{}?!\q__bool_recursion_tail??!}
        {\__bool_use_i_delimit_by_q_recursion_stop:nw}{\use_none:n}}
    \long\def\__bool_if_recursion_tail:w#1\q__bool_recursion_tail#2?#3?!{#1#2}
    \long\def\bool_lazy_all_p:n#1{\__bool_lazy_all:n#1\q__bool_recursion_tail\q__bool_recursion_stop}
    \prg_new_conditional:Npnn\bool_lazy_all:n#1{T,F,TF}{
      \if_predicate:w\bool_lazy_all_p:n{#1}
        \prg_return_true:\else:\prg_return_false:\fi:}
    \long\def\__bool_lazy_all:n#1{
      \__bool_if_recursion_tail_stop_do:nn{#1}{\c_true_bool}
      \bool_if:nF{#1}{\__bool_use_i_delimit_by_q_recursion_stop:nw{\c_false_bool}}
      \__bool_lazy_all:n}
    \long\def\bool_lazy_any_p:n#1{\__bool_lazy_any:n#1\q__bool_recursion_tail\q__bool_recursion_stop}
    \prg_new_conditional:Npnn\bool_lazy_any:n#1{T,F,TF}{
      \if_predicate:w\bool_lazy_any_p:n{#1}
        \prg_return_true:\else:\prg_return_false:\fi:}
    \long\def\__bool_lazy_any:n#1{
      \__bool_if_recursion_tail_stop_do:nn{#1}{\c_false_bool}
      \bool_if:nT{#1}{\__bool_use_i_delimit_by_q_recursion_stop:nw{\c_true_bool}}
      \__bool_lazy_any:n}

    \let\tex_ifmmode:D\ifmmode \let\if_mode_math:\tex_ifmmode:D
    \prg_new_conditional:Npnn\mode_if_math:{p,T,F,TF}{
      \if_mode_math:\prg_return_true:\else:\prg_return_false:\fi:}
    \let\tex_ifhmode:D\ifhmode \let\if_mode_horizontal:\tex_ifhmode:D
    \prg_new_conditional:Npnn\mode_if_horizontal:{p,T,F,TF}{
      \if_mode_horizontal:\prg_return_true:\else:\prg_return_false:\fi:}
    \let\tex_ifvmode:D\ifvmode \let\if_mode_vertical:\tex_ifvmode:D
    \prg_new_conditional:Npnn\mode_if_vertical:{p,T,F,TF}{
      \if_mode_vertical:\prg_return_true:\else:\prg_return_false:\fi:}
    \let\tex_ifinner:D\ifinner \let\if_mode_inner:\tex_ifinner:D
    \prg_new_conditional:Npnn\mode_if_inner:{p,T,F,TF}{
      \if_mode_inner:\prg_return_true:\else:\prg_return_false:\fi:}

    \let\tex_ifcat:D\ifcat \let\if_catcode:w\tex_ifcat:D
    \let\c_catcode_letter_token a \let\c_catcode_other_token 1
    \prg_new_conditional:Npnn\token_if_letter:N#1{p,T,F,TF}{
      \if_catcode:w\exp_not:N#1\c_catcode_letter_token
        \prg_return_true:\else:\prg_return_false:\fi:}
    \prg_new_conditional:Npnn\token_if_other:N#1{p,T,F,TF}{
      \if_catcode:w\exp_not:N#1\c_catcode_other_token
        \prg_return_true:\else:\prg_return_false:\fi:}

    \let\tex_penalty:D\penalty \let\tex_raise:D\raise
    \let\tex_hfil:D\hfil \let\tex_cr:D\cr
    \ExplSyntaxOff
    """#
}
