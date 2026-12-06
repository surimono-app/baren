// LaTeX3-derived definitions are adapted for Baren and remain under LPPL-1.3c-or-later.
// Originals: l3tl and l3clist in l3kernel 2025-01-18.
// See Notices/LaTeX-command-format.md.
extension EngineJob {
    static let explClistDefinitions = #"""
    \ExplSyntaxOn
    % Use the saved primitive, including the original assignment-hook timing.
    \protected\long\def\tl_clear:N#1{\tex_let:D#1=~\c_empty_tl}
    \cs_generate_variant:Nn\tl_clear:N{c}
    \cs_generate_variant:Nn\tl_gclear:N{c}
    \protected\long\def\tl_clear_new:N#1{\tl_if_exist:NTF#1{\tl_clear:N#1}{\tl_new:N#1}}
    \cs_generate_variant:Nn\tl_clear_new:N{c}
    % The N aliases capture their definitions here. The c aliases capture
    % wrappers which still call the current token-list N definitions.
    \let\clist_clear:N\tl_clear:N
    \let\clist_clear:c\tl_clear:c
    \let\clist_gclear:N\tl_gclear:N
    \let\clist_gclear:c\tl_gclear:c
    \let\clist_clear_new:N\tl_clear_new:N
    \let\clist_clear_new:c\tl_clear_new:c
    \let\clist_gclear_new:N\tl_gclear_new:N
    \let\clist_gclear_new:c\tl_gclear_new:c
    \cs_generate_variant:Nn\clist_map_inline:Nn{c}
    \ExplSyntaxOff
    """#
}
