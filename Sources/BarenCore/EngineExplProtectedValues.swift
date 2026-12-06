// LaTeX3-derived value protection is adapted for Baren under LPPL-1.3c-or-later.
// Original: l3expan in l3kernel 2025-01-18.
// See Notices/LaTeX-command-format.md.
extension EngineJob {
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
