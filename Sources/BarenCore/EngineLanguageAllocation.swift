// LaTeX-derived definitions are adapted for Baren and remain under LPPL-1.3c-or-later.
// See Notices/LaTeX-command-format.md for original sources, changes, and maintenance.
// Language-number allocation from the pinned LaTeX kernel, ltalloc.dtx
// (LaTeX Project Public License 1.3c or later). Keep the original assignment
// sequence: callbacks can observe or change count19 between the increment,
// bounds check, allocationnumber assignment, and character definition.
extension EngineJob {
    static let languageAllocationDefinitions = #"""
    \def\newlanguage{\e@alloc\language\chardef{\count19}\m@ne\@cclvi}
    \def\e@alloc#1#2#3#4#5#6{%
      \global\advance#3\@ne
      \e@ch@ck{#3}{#4}{#5}#1%
      \allocationnumber#3\relax
      \global#2#6\allocationnumber
      \wlog{\string#6=\string#1\the\allocationnumber}}%
    \gdef\e@ch@ck#1#2#3#4{%
      \ifnum#1<#2\else
        \ifnum#1=#2\relax
          \global#1\@cclvi
          \ifx\count#4\global\advance#1 10 \fi
        \fi
        \ifnum#1<#3\relax
        \else
          \errmessage{No room for a new \string#4}%
        \fi
      \fi}%
    """#
}
