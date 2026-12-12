// LaTeX-derived definitions are adapted for Baren and remain under LPPL-1.3c-or-later.
// Original: lttab and lterror in LaTeX2e 2024-11-01 patch level 2.
// See Notices/LaTeX-command-format.md.
extension EngineJob {
    // Use the format's real alignment templates inside the math and box
    // scanners. Keep the compact and Japanese table adapters independent.
    static let textTabularDefinitions = #"""
    \def\baren@endformattabular{\crcr\egroup\egroup $\egroup}
    \def\baren@formattabular{\let\@halignto\@empty\@tabular}
    \expandafter\let\csname endtabular*\endcsname=\endtabular
    \@namedef{tabular*}#1{%
      \setlength\dimen@{#1}%
        \edef\@halignto{to\the\dimen@}\@tabular}
    \def\extracolsep#1{\tabskip #1\relax}
    \def\@tabular{\leavevmode \hbox \bgroup \baren@tabularmath\let\@acol\@tabacol
       \let\@classz\@tabclassz
       \let\@classiv\@tabclassiv \let\\\@tabularcr\@tabarray}
    \def\@tabarray{\m@th\@ifnextchar[\@array{\@array[c]}}
    \def\@array[#1]#2{%
      \if #1t\vtop \else \if#1b\vbox \else \vcenter \fi\fi
      \bgroup
      \setbox\@arstrutbox\hbox{%
        \vrule \@height\arraystretch\ht\strutbox
               \@depth\arraystretch \dp\strutbox
               \@width\z@}%
      \@mkpream{#2}%
      \edef\@preamble{%
        \ialign \noexpand\@halignto
          \bgroup \@arstrut \@preamble \tabskip\z@skip \cr}%
      \let\@startpbox\@@startpbox \let\@endpbox\@@endpbox
      \let\tabularnewline\\%
        \let\par\@empty
        \let\@sharp##%
        \set@typeset@protect
        \lineskip\z@skip\baselineskip\z@skip
        \ifhmode \@preamerr\z@ \@@par\fi
        \@preamble}
    \def\cline#1{\@cline#1\@nil}
    \def\@cline#1-#2\@nil{%
      \omit
      \@multicnt#1%
      \advance\@multispan\m@ne
      \ifnum\@multicnt=\@ne\@firstofone{&\omit}\fi
      \@multicnt#2%
      \advance\@multicnt-#1%
      \advance\@multispan\@ne
      \leaders\hrule\@height\arrayrulewidth\hfill
      \cr
      \noalign{\vskip-\arrayrulewidth}}
    """#

    // Build the original alignment token list. Material packing and output
    // remain the responsibility of the caller and the ordinary TeX engine.
    static let arrayPreambleDefinitions = #"""
    \protected\def\@arraycr{%
      ${\ifnum0=`}\fi\@ifstar\@xarraycr\@xarraycr}
    \def\@xarraycr{\@ifnextchar[\@argarraycr{\ifnum0=`{\fi}${}\cr}}
    \def\@argarraycr[#1]{%
      \ifnum0=`{\fi}${}\ifdim #1>\z@ \@xargarraycr{#1}\else
       \@yargarraycr{#1}\fi}
    \protected\def\@tabularcr{%
      {\ifnum0=`}\fi\@ifstar\@xtabularcr\@xtabularcr}
    \def\@xtabularcr{\@ifnextchar[\@argtabularcr{\ifnum0=`{\fi}\cr}}
    \def\@argtabularcr[#1]{%
      \ifnum0=`{\fi}%
        \ifdim #1>\z@
          \unskip\@xargarraycr{#1}%
        \else
          \@yargarraycr{#1}%
        \fi}
    \def\@xargarraycr#1{\@tempdima #1\advance\@tempdima \dp \@arstrutbox
       \vrule \@height\z@ \@depth\@tempdima \@width\z@ \cr}
    \def\@yargarraycr#1{\cr\noalign{\@vspace@calcify{#1}}}
    \long\def\multicolumn#1#2#3{\multispan{#1}\begingroup
      \@mkpream{#2}%
      \def\@sharp{#3}\set@typeset@protect
      \let\@startpbox\@@startpbox\let\@endpbox\@@endpbox
      \@arstrut \@preamble\hbox{}\endgroup\ignorespaces}
    \def\multispan{\omit\@multispan}
    \def\@multispan#1{%
      \@multicnt#1\relax
      \loop\ifnum\@multicnt>\@ne \sp@n\repeat}
    \def\sp@n{\span\omit\advance\@multicnt\m@ne}
    \def\@startpbox#1{\vtop\bgroup \setlength\hsize{#1}\@arrayparboxrestore}
    \def\@endpbox{\@finalstrut\@arstrutbox\par\egroup\hfil}
    \let\@@startpbox=\@startpbox
    \let\@@endpbox=\@endpbox
    \def\@xexnoop #1\@@{}
    \def\@expast#1{\@xexpast #1*0x\@@}
    \def\@xexpast#1*#2#3#4\@@{%
      \edef\reserved@a{#1}%
      \@tempcnta#2\relax
      \ifnum\@tempcnta>\z@
        \@whilenum\@tempcnta>\z@\do
           {\edef\reserved@a{\reserved@a#3}\advance\@tempcnta \m@ne}%
        \let\reserved@b\@xexpast
      \else
        \let\reserved@b\@xexnoop
      \fi
      \expandafter\reserved@b\reserved@a #4\@@}
    \def\@addamp{%
      \if@firstamp
        \@firstampfalse
      \else
        \edef\@preamble{\@preamble &}%
      \fi}
    \def\@arrayacol{\edef\@preamble{\@preamble \hskip \arraycolsep}}
    \def\@tabacol{\edef\@preamble{\@preamble \hskip \tabcolsep}}
    \def\@ampacol{\@addamp \@acol}
    \def\@acolampacol{\@acol\@addamp\@acol}
    \def\@mkpream#1{\@firstamptrue\@lastchclass6
      \let\@preamble\@empty
      \let\protect\@unexpandable@protect
      \let\@sharp\relax
      \let\@startpbox\relax\let\@endpbox\relax
      \@expast{#1}%
      \expandafter\@tfor \expandafter
        \@nextchar \expandafter:\expandafter=\reserved@a\do
           {\@testpach\@nextchar
        \ifcase \@chclass \@classz \or \@classi \or \@classii \or \@classiii
          \or \@classiv \or\@classv \fi\@lastchclass\@chclass}%
      \ifcase \@lastchclass \@acol
          \or \or \@preamerr \@ne\or \@preamerr \tw@\or \or \@acol \fi}
    \def\@arrayclassz{\ifcase \@lastchclass \@acolampacol \or \@ampacol \or
       \or \or \@addamp \or
       \@acolampacol \or \@firstampfalse \@acol \fi
    \edef\@preamble{\@preamble
      \ifcase \@chnum
         \hfil$\relax\@sharp$\hfil \or $\relax\@sharp$\hfil
        \or \hfil$\relax\@sharp$\fi}}
    \def\@tabclassz{%
      \ifcase\@lastchclass
        \@acolampacol
      \or
        \@ampacol
      \or
      \or
      \or
        \@addamp
      \or
        \@acolampacol
      \or
        \@firstampfalse\@acol
      \fi
      \edef\@preamble{%
        \@preamble{%
          \ifcase\@chnum
            \hfil
            \hskip1sp%
            \ignorespaces\@sharp\unskip\hfil
          \or
            \hskip1sp\ignorespaces\@sharp\unskip\hfil
          \or
            \hfil\hskip1sp\ignorespaces\@sharp\unskip
          \fi}}}
    \def\@classi{%
      \ifcase\@lastchclass
        \@acol\@arrayrule
      \or
        \@addtopreamble{\hskip \doublerulesep}\@arrayrule
      \or
      \or
      \or
        \@arrayrule
      \or
        \@acol\@arrayrule
      \or
        \@arrayrule
      \fi}
    \def\@classii{%
      \ifcase\@lastchclass
      \or
        \@addtopreamble{\hskip .5\arrayrulewidth}%
      \fi}
    \def\@classiii{\ifcase \@lastchclass \@acolampacol \or
       \@addamp\@acol \or
       \or \or \@addamp \or
       \@acolampacol \or \@ampacol \fi}
    \def\@tabclassiv{\@addtopreamble\@nextchar}
    \def\@arrayclassiv{\@addtopreamble{$\@nextchar$}}
    \def\@classv{\@addtopreamble{\@startpbox{\@nextchar}\ignorespaces
    \@sharp\@endpbox}}
    \def\@addtopreamble#1{\edef\@preamble{\@preamble #1}}
    \def\@arrayrule{\@addtopreamble{\hskip -.5\arrayrulewidth
       \vrule \@width \arrayrulewidth\hskip -.5\arrayrulewidth}}
    \def\@testpach#1{\@chclass \ifnum \@lastchclass=\tw@ 4 \else
        \ifnum \@lastchclass=3 5 \else
         \z@ \if #1c\@chnum \z@ \else
                                  \if #1l\@chnum \@ne \else
                                  \if #1r\@chnum \tw@ \else
              \@chclass \if #1|\@ne \else
                        \if #1@\tw@ \else
                        \if #1p3 \else \z@ \@preamerr 0\fi
      \fi  \fi  \fi  \fi  \fi  \fi
    \fi}
    \gdef\@ehc{%
      Try typing \space <return> %
      \space to proceed.\MessageBreak
      If that doesn't work, type \space X <return> \space to quit.}
    \gdef\@ehd{%
      You're in trouble here.  \space\@ehc}
    \gdef\@preamerr#1{%
      \begingroup
        \let\protect\relax
        \@latex@error{\ifcase #1 Illegal character\or
         Missing @-exp\or Missing p-arg\fi\space
         in array arg}\@ehd
      \endgroup}
    """#
}
