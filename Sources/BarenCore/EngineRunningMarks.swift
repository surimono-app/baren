// LaTeX-derived definitions are adapted for Baren and remain under LPPL-1.3c-or-later.
// See Notices/LaTeX-command-format.md for original sources, changes, and maintenance.
// The classic paired running-mark protocol from LaTeX's ltpage.dtx.
// Adapted for Baren's class-zero mark snapshots; LPPL 1.3c or later.
// The modern independent 2e-left/right mark-class API is not implemented here.
extension EngineJob {
    static let runningMarkDefinitions = #"""
    \let\@leftmark\@firstoftwo
    \let\@rightmark\@secondoftwo
    \def\unrestored@protected@xdef{\let\protect\@unexpandable@protect\xdef}
    \DeclareRobustCommand*\markboth[2]{%
      \begingroup
        \let\label\relax \let\index\relax \let\glossary\relax
        \unrestored@protected@xdef\@themark{{#1}{#2}}%
        \@temptokena\expandafter{\@themark}%
        \mark{\the\@temptokena}%
      \endgroup
      \if@nobreak\ifvmode\nobreak\fi\fi}
    \DeclareRobustCommand*\markright[1]{%
      \begingroup
        \let\label\relax \let\index\relax \let\glossary\relax
        \expandafter\@markright\@themark{#1}%
        \@temptokena\expandafter{\@themark}%
        \mark{\the\@temptokena}%
      \endgroup
      \if@nobreak\ifvmode\nobreak\fi\fi}
    \def\@markright#1#2#3{\@temptokena{#1}%
      \unrestored@protected@xdef\@themark{{\the\@temptokena}{#3}}}
    \def\leftmark{\expandafter\@leftmark\botmark\@empty\@empty}
    \def\rightmark{\expandafter\@rightmark\firstmark\@empty\@empty}
    \def\@themark{{}{}}
    """#
}
