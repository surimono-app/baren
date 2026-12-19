// LaTeX-derived definitions are adapted for Baren and remain under LPPL-1.3c-or-later.
// See Notices/LaTeX-command-format.md for original sources, changes, and maintenance.
// Coordinate placement and rectangular picture boxes from the pinned
// LaTeX 2024-11-01 format (ltpictur.dtx and ltboxes.dtx, LPPL 1.3c+).
// Curves and the line/circle font primitives remain diagnosed as unsupported.
extension EngineJob {
    // ltboxes.dtx: move the environment group inside the stored hbox.
    // The delayed closing brace finishes the box before the after hook.
    static let lrBoxDefinitions = #"""
    \def\lrbox#1{%
      \edef\reserved@a{%
        \endgroup\setbox#1\hbox{%
          \begingroup\aftergroup}%
          \def\noexpand\@currenvir{\@currenvir}%
          \def\noexpand\@currenvline{\on@line}}%
      \reserved@a\baren@boxenv\@endpefalse\color@setgroup\ignorespaces}
    \def\endlrbox{\unskip\color@endgroup}
    """#

    static let pictureDefinitions = #"""
    \def\@defaultunits{\afterassignment\remove@to@nnil}
    \def\@defaultunitsset#1#2#3{%
      \@defaultunits#1\dimexpr#2#3\relax\relax\@nnil}
    \long\def\picture#1{\pictur@#1}
    \def\pictur@(#1){%
      \@ifnextchar({\@picture(#1)}{\@picture(#1)(0,0)}}
    \def\@picture(#1,#2)(#3,#4){%
      \@defaultunitsset\@picht{#2}\unitlength
      \@defaultunitsset\@tempdimc{#1}\unitlength
      \setbox\@picbox\hb@xt@\@tempdimc\bgroup
        \@defaultunitsset\@tempdimc{#3}\unitlength
        \hskip -\@tempdimc
        \@defaultunitsset\@tempdimc{#4}\unitlength
        \lower\@tempdimc\hbox\bgroup
          \ignorespaces}
    \def\endpicture{%
      \egroup\hss\egroup
        \ht\@picbox\@picht\dp\@picbox\z@
        \mbox{\box\@picbox}}
    \long\def\put(#1,#2)#3{%
      \@killglue
      \@defaultunitsset\@tempdimc{#2}\unitlength
      \raise\@tempdimc
      \hb@xt@\z@{%
        \@defaultunitsset\@tempdimc{#1}\unitlength
        \kern\@tempdimc
        #3\hss}%
      \ignorespaces}
    \def\multiput(#1,#2)#3{%
      \@defaultunitsset\@xdim{#1}\unitlength
      \@defaultunitsset\@ydim{#2}\unitlength
       \@multiput(}
    \long\def\@multiput(#1,#2)#3#4{%
      \@killglue\@multicnt #3\relax
      \@whilenum \@multicnt >\z@\do
        {\raise\@ydim\hb@xt@\z@{\kern\@xdim #4\hss}%
         \advance\@multicnt\m@ne
         \@defaultunitsset{\advance\@xdim}{#1}\unitlength
         \@defaultunitsset{\advance\@ydim}{#2}\unitlength}%
      \ignorespaces}
    \def\@killglue{\unskip\@whiledim \lastskip >\z@\do{\unskip}}
    \DeclareRobustCommand*\linethickness[1]
       {\@wholewidth #1\relax \@halfwidth .5\@wholewidth \ignorespaces}
    \def\@makepicbox(#1,#2){%
      \@ifnextchar[{\@imakepicbox(#1,#2)}{\@imakepicbox(#1,#2)[]}}
    \long\def\@imakepicbox(#1,#2)[#3]#4{%
      \@defaultunitsset\@tempdimc{#2}\unitlength
      \vbox to\@tempdimc
       {\let\mb@b\vss \let\mb@l\hss\let\mb@r\hss
        \let\mb@t\vss
        \@tfor\reserved@a :=#3\do{%
          \if s\reserved@a
            \let\mb@l\relax\let\mb@r\relax
          \else
            \expandafter\let\csname mb@\reserved@a\endcsname\relax
          \fi}%
        \mb@t
        \@defaultunitsset\@tempdimc{#1}\unitlength
        \hb@xt@\@tempdimc{\mb@l #4\mb@r}%
        \mb@b
        \kern\z@}}
    \DeclareRobustCommand\frame[1]{%
      \leavevmode
      \hbox{%
        \hskip-\@wholewidth
        \vbox{%
          \vskip-\@wholewidth
          \hrule \@height\@wholewidth
          \hbox{%
            \vrule\@width\@wholewidth
            #1%
            \vrule\@width\@wholewidth}%
          \hrule\@height\@wholewidth
          \vskip-\@wholewidth}%
        \hskip-\@wholewidth}}
    \def\@framepicbox(#1,#2){%
      \@ifnextchar[{\@iframepicbox(#1,#2)}{\@iframepicbox(#1,#2)[]}}
    \long\def\@iframepicbox(#1,#2)[#3]#4{%
      \frame{\@imakepicbox(#1,#2)[#3]{#4}}}
    \DeclareRobustCommand\savebox[1]{%
      \@ifnextchar(%)
        {\@savepicbox#1}{\@ifnextchar[{\@savebox#1}{\sbox#1}}}%
    \def\@savebox#1[#2]{%
      \@ifnextchar [{\@isavebox#1[#2]}{\@isavebox#1[#2][c]}}
    \long\def\@isavebox#1[#2][#3]#4{%
      \sbox#1{\@imakebox[#2][#3]{#4}}}
    \def\@savepicbox#1(#2,#3){%
      \@ifnextchar[%]
        {\@isavepicbox#1(#2,#3)}{\@isavepicbox#1(#2,#3)[]}}
    \long\def\@isavepicbox#1(#2,#3)[#4]#5{%
      \sbox#1{\@imakepicbox(#2,#3)[#4]{#5}}}
    \DeclareRobustCommand\usebox[1]{\leavevmode\copy #1\relax}
    """#
}
