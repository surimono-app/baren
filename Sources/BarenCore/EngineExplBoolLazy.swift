// LaTeX3-derived definitions are adapted for Baren and remain under LPPL-1.3c-or-later.
// Original: l3prg in l3kernel 2025-01-18.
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
}
