// LaTeX-derived definitions are adapted for Baren and remain under LPPL-1.3c-or-later.
// See Notices/LaTeX-command-format.md for original sources, changes, and maintenance.
// Adapted from LaTeX base ltidxglo.dtx / ltspace.dtx. See Notices/LaTeX-command-format.md.
extension EngineJob {
    // A separate source keeps later kernel locations stable for editor navigation.
    static let verticalSpaceDefinitions = #"""
    \let\baren@nativevspace\vspace
    \DeclareRobustCommand\vspace{\@ifstar\@vspacer\@vspace}
    \def\@vspace#1{\baren@nativevspace{#1}}
    \def\@vspacer#1{\baren@nativevspace*{#1}}
    """#

    static let indexDefinitions = ##"""
    \DeclareRobustCommand\hspace{\@ifstar\@hspacer\@hspace}
    \def\@hspace#1{\hskip#1\relax}
    \def\@hspacer#1{\leavevmode\hbox{}\nobreak\@hspace{#1}\hskip\z@skip}
    \DeclareRobustCommand\pagebreak{\@testopt{\@no@pgbk-}4}
    \DeclareRobustCommand\nopagebreak{\@testopt\@no@pgbk4}
    \def\@getpen#1{\ifcase#1 \z@\or\@lowpenalty\or\@medpenalty\or\@highpenalty\else\@M\fi}
    \def\@no@pgbk#1[#2]{\ifvmode\penalty#1\@getpen{#2}%
      \else\@bsphack\vadjust{\penalty#1\@getpen{#2}}\@esphack\fi}
    \dimendef\@savsk=50 \countdef\@savsf=134
    \def\@bsphack{\relax\ifhmode\@savsk\lastskip\@savsf\spacefactor\fi}
    \def\@esphack{\relax\ifhmode\spacefactor\@savsf
      \ifdim\@savsk>\z@\ifdim\lastskip=\z@\nobreak\hskip\z@skip\fi\ignorespaces\fi
      \else\ifvmode\if@nobreak\nobreak\else\if@noskipsec\nobreak\fi\fi\fi\fi}
    \def\@sanitize{\@makeother\ \@makeother\\\@makeother\$\@makeother\&%
      \@makeother\#\@makeother\^\@makeother\_\@makeother\%\@makeother\~}
    \def\index{\@bsphack\begingroup\@sanitize\@index}
    \def\@index#1{\endgroup\@esphack}
    \def\makeindex{\baren@checkpreamble\newwrite\@indexfile
      \immediate\openout\@indexfile=\jobname.idx
      \def\index{\@bsphack\begingroup\@sanitize\@wrindex}%
      \typeout{Writing index file \jobname.idx}\let\makeindex\baren@checkpreamble}
    \def\@wrindex#1{\protected@write\@indexfile{}{\string\indexentry{#1}{\thepage}}%
      \endgroup\@esphack}
    \def\@input@#1{\InputIfFileExists{#1}{}{\typeout{No file #1.}}}
    """##
}
