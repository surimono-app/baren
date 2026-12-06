// LaTeX3-derived definitions are adapted for Baren and remain under LPPL-1.3c-or-later.
// Original: l3file.dtx in l3kernel 2025-01-18, generated as expl3-code.tex.
// See Notices/LaTeX-command-format.md for upstream sources and maintenance.
extension EngineJob {
    static let explIODefinitions = #"""
    \ExplSyntaxOn
    \let\tex_immediate:D\immediate
    \let\tex_write:D\write
    \let\tex_newlinechar:D\newlinechar
    % Preserve the pinned format's integer identities without allocating slots.
    \countdef\c_log_iow=34~\c_log_iow=-1~
    \mathchardef\c_term_iow=16~
    \protected\long\def\__kernel_iow_with:Nnn#1#2{
      \int_compare:nNnTF{#1}={#2}
        {\use:n}
        {\__iow_with:oNnn{\int_use:N#1}#1{#2}}}
    \protected\long\def\__iow_with:nNnn#1#2#3#4{
      \int_set:Nn#2{#3}
      #4
      \int_set:Nn#2{#1}}
    \cs_generate_variant:Nn\__iow_with:nNnn{o}
    \protected\long\def\iow_now:Nn#1#2{
      \__kernel_iow_with:Nnn\tex_newlinechar:D{`\^^J}
        {\tex_immediate:D\tex_write:D#1{\exp_not:n{#2}}}}
    \cs_generate_variant:Nn\iow_now:Nn{Ne,Nx}
    \protected\long\def\iow_log:n{\iow_now:Nn\c_log_iow}
    \protected\long\def\iow_log:e{\iow_now:Ne\c_log_iow}
    \cs_generate_variant:Nn\iow_log:n{x}
    \protected\long\def\iow_term:n{\iow_now:Nn\c_term_iow}
    \protected\long\def\iow_term:e{\iow_now:Ne\c_term_iow}
    \cs_generate_variant:Nn\iow_term:n{x}
    \def\iow_newline:{^^J}
    \ExplSyntaxOff
    """#
}
