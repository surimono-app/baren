// LaTeX3-derived value protection is adapted for Baren under LPPL-1.3c-or-later.
// Original: l3expan in l3kernel 2025-01-18.
// See Notices/LaTeX-command-format.md.
extension EngineJob {
    static let explUnbracedValues = #"""
    \ExplSyntaxOn
    % Read the value before invoking the receiver, preserving the braces
    % and expandable tokens within the value but adding no outer group.
    \long\def\exp_last_unbraced:NV#1#2{
      \exp_after:wN#1\tex_expanded:D{\baren@expNV\__kernel_exp_not:w#2}}
    \long\def\exp_last_unbraced:Nv#1#2{
      \exp_after:wN#1\tex_expanded:D{
        \exp_after:wN\baren@expNV\exp_after:wN\__kernel_exp_not:w\cs:w#2\cs_end:}}
    \ExplSyntaxOff
    """#

    static let explProtectedValueDefinitions = #"""
    \ExplSyntaxOn
    % Extract the current variable value once, then use the saved unexpanded
    % primitive so nested control sequences remain unexpanded in an edef.
    \long\def\exp_not:V#1{\baren@expNV\__kernel_exp_not:w#1}
    \long\def\exp_not:v#1{
      \exp_after:wN\baren@expNV\exp_after:wN\__kernel_exp_not:w\cs:w#1\cs_end:}
    \ExplSyntaxOff
    """#
}
