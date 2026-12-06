// LaTeX3-derived definitions are adapted for Baren and remain under LPPL-1.3c-or-later.
// Original: l3basics.dtx in l3kernel 2025-01-18.
// See Notices/LaTeX-command-format.md for upstream sources and maintenance.
extension EngineJob {
    static let explExpansionDefinitions = #"""
    \ExplSyntaxOn
    \let\tex_expanded:D\expanded
    % Unlike use:x, this is expandable and performs no temporary assignment.
    \long\def\use:e#1{\tex_expanded:D{#1}}
    \long\def\use:nn#1#2{#1#2}
    \long\def\use_ii_i:nn#1#2{#2#1}
    \long\def\use_none:nn#1#2{}
    \long\def\use_none:nnn#1#2#3{}
    \long\def\use_none:nnnn#1#2#3#4{}
    \long\def\use_none:nnnnn#1#2#3#4#5{}
    \long\def\use_none:nnnnnn#1#2#3#4#5#6{}
    \long\def\use_none:nnnnnnn#1#2#3#4#5#6#7{}
    \long\def\use_none:nnnnnnnn#1#2#3#4#5#6#7#8{}
    \long\def\use_none:nnnnnnnnn#1#2#3#4#5#6#7#8#9{}
    \ExplSyntaxOff
    """#
}
