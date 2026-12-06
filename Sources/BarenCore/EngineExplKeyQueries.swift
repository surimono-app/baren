// LaTeX-derived definitions are adapted for Baren and remain under LPPL-1.3c-or-later.
// See Notices/LaTeX-command-format.md for original sources, changes, and maintenance.
extension EngineJob {
    static let explKeyQueryDefinitions = #"""
    \ExplSyntaxOn
    \long\def\keys_if_exist:nnTF#1#2{\baren@keyexists{#1}{#2}}
    \long\def\keys_if_exist:nnT#1#2{\baren@keyexists{#1}{#2}\use:n\use_none:n}
    \long\def\keys_if_exist:nnF#1#2{\baren@keyexists{#1}{#2}{}}
    \long\def\keys_if_exist_p:nn#1#2{\baren@keyexists{#1}{#2}\c_true_bool\c_false_bool}
    \cs_generate_variant:Nn\keys_if_exist:nnTF{ne}
    \cs_generate_variant:Nn\keys_if_exist:nnT{ne}
    \cs_generate_variant:Nn\keys_if_exist:nnF{ne}
    \cs_generate_variant:Nn\keys_if_exist_p:nn{ne}
    \ExplSyntaxOff
    """#
}
