// LaTeX-derived definitions are adapted for Baren and remain under LPPL-1.3c-or-later.
// See Notices/LaTeX-command-format.md for original sources, changes, and maintenance.
// Baren adaptations of LaTeX base ltdefns.dtx. See Notices/LaTeX-command-format.md.
extension EngineJob {
    // ltspace.dtx. Keep the space factor and an existing word space
    // intact when attaching the skip to the current line.
    static let plainSpaceAdjustment = #"""
    \def\baren@plainadjust#1{%
      \@bsphack
      \vadjust{\@restorepar\@vspace@calcify{#1}\vskip\z@skip}%
      \@esphack}
    """#

    // ltspace.dtx. The zero-skip test expands while TeX is still
    // scanning preceding glue unless that scan has been terminated.
    // For a retained skip the outer builder owns the depth cancellation.
    static let addPenaltyDefinitions = #"""
    \def\baren@starredadjust#1{%
      \@bsphack
      \vadjust{\@restorepar\hrule height\z@\nobreak\@vspace@calcify{#1}\vskip\z@skip}%
      \@esphack}
    \let\baren@nativelistpenalty\addpenalty
    \protected\def\addpenalty#1{%
      \ifhmode\ifinner\@LRmoderr\else\par\fi\fi
      \if@minipage\else\if@nobreak\else
        \ifdim\lastskip=\z@\penalty#1\relax
        \else\baren@nativelistpenalty{#1}\fi
      \fi\fi}
    """#

    // ltlist.dtx. Preserve the public dispatcher so a class can save it and
    // supply a different label or item implementation.
    static let listItemDefinitions = #"""
    \newif\if@inlabel
    \newif\if@newlist
    \newif\if@noparitem
    \newif\if@noitemarg
    \newif\if@nmbrlist
    \skipdef\@rightskip=29 \skipdef\@topsep=35 \skipdef\@topsepadd=36 \skipdef\@outerparskip=37
    \chardef\@labels=34
    \newif\if@noparlist
    \def\@toodeep{\@latex@error{Too deeply nested}\@ehc}
    \def\@noitemerr{\@latex@error{Missing item in list}\@ehc}
    \def\@setpar#1{\def\par{#1}\def\@par{#1}}
    \let\@par\@@par
    \def\@restorepar{\def\par{\@par}}
    \DeclareRobustCommand\llap[1]{\hbox to\z@{\hss#1}}
    \def\list#1#2{%
      \ifnum \@listdepth >5\relax
        \@toodeep
      \else
        \global\advance\@listdepth\@ne
      \fi
      \rightmargin\z@
      \listparindent\z@
      \itemindent\z@
      \csname @list\romannumeral\the\@listdepth\endcsname
      \def\@itemlabel{#1}%
      \let\makelabel\@mklab
      \@nmbrlistfalse
      #2\relax
      \@trivlist
      \parskip\parsep
      \parindent\listparindent
      \advance\linewidth -\rightmargin
      \advance\linewidth -\leftmargin
      \advance\@totalleftmargin \leftmargin
      \parshape \@ne \@totalleftmargin \linewidth
      \ignorespaces}
    \countdef\par@deathcycles=147
    \def\@trivlist{%
      \if@noskipsec \leavevmode \fi
      \@topsepadd \topsep
      \ifvmode
        \advance\@topsepadd \partopsep
      \else
        \unskip \par
      \fi
      \if@inlabel
        \@noparitemtrue
        \@noparlisttrue
      \else
        \if@newlist \@noitemerr \fi
        \@noparlistfalse
        \@topsep \@topsepadd
      \fi
      \advance\@topsep \parskip
      \leftskip \z@skip
      \rightskip \@rightskip
      \parfillskip \@flushglue
      \par@deathcycles \z@
      \@setpar{\if@newlist
                 \advance\par@deathcycles \@ne
                 \ifnum \par@deathcycles >\@m
                   \@noitemerr
                   {\@@par}%
                 \fi
               \else
                 {\@@par}%
               \fi}%
      \global \@newlisttrue
      \@outerparskip \parskip}
    \def\trivlist{%
      \parsep\parskip
      \@nmbrlistfalse
      \@trivlist
      \labelwidth\z@
      \leftmargin\z@
      \itemindent\z@
      \let\@itemlabel\@empty
      \def\makelabel##1{##1}}
    \def\endlist{%
      \global\advance\@listdepth\m@ne
      \endtrivlist}
    \def\endtrivlist{%
      \if@inlabel
        \leavevmode
        \global \@inlabelfalse
      \fi
      \if@newlist
        \@noitemerr
        \global \@newlistfalse
      \fi
      \ifhmode\unskip \par
      \else
        \@inmatherr{\end{\@currenvir}}%
      \fi
      \if@noparlist \else
        \ifdim\lastskip >\z@
          \@tempskipa\lastskip \vskip -\lastskip
          \advance\@tempskipa\parskip \advance\@tempskipa -\@outerparskip
          \vskip\@tempskipa
        \fi
        \@endparenv
      \fi
    }
    \def\@endparenv{%
      \addpenalty\@endparpenalty\addvspace\@topsepadd\@endpetrue}
    \def\@doendpe{\@endpetrue
         \def\par{\@restorepar
                  \clubpenalty\@clubpenalty
                  \@endpefalse
                  \everypar{}\par}%
         \everypar
             {{\setbox\z@\lastbox}%
              \everypar{}\@endpefalse}}
    \newif\if@endpe
    \def\@endpefalse{\global\let\if@endpe\iffalse}
    \def\@endpetrue {%
      \global\let\if@endpe\iftrue
      \ifnum\currentgrouptype =14        % semi-simple group
        \aftergroup\propagate@doendpe
      \else
        \ifnum\currentgrouptype =\z@     % no group: top-level
        \else
          \ifnum\currentgrouptype =\@ne  % simple group
            \aftergroup\propagate@doendpe
         \fi
        \fi
      \fi
    }
    \def\propagate@doendpe{\if@endpe \@doendpe \fi}
    \def\@mklab#1{\hfil #1}
    \def\@nbitem{%
      \@tempskipa\@outerparskip
      \advance\@tempskipa -\parskip
      \addvspace\@tempskipa}
    \def\usecounter#1{\@nmbrlisttrue\def\@listctr{#1}\setcounter{#1}\z@}
    \def\@inmatherr#1{\ifmmode\@latex@error{Command \protect#1 invalid in math mode}\@ehc\fi}
    \def\item{%
      \@inmatherr\item
      \@ifnextchar [\@item{\@noitemargtrue \@item[\@itemlabel]}}
    \def\@donoparitem{%
      \@noparitemfalse
      \global\setbox\@labels\hbox{\hskip -\leftmargin
                                   \unhbox\@labels
                                    \hskip \leftmargin}%
      \if@minipage\else
        \@tempskipa\lastskip
        \vskip -\lastskip
        \advance\@tempskipa\@outerparskip
        \advance\@tempskipa -\parskip
        \vskip\@tempskipa
      \fi}
    \def\@item[#1]{%
      \if@noparitem
        \@donoparitem
      \else
        \if@inlabel
          \indent \par
        \fi
        \ifhmode
          \unskip\unskip \par
        \fi
        \if@newlist
          \if@nobreak
            \@nbitem
          \else
            \addpenalty\@beginparpenalty
            \addvspace\@topsep
            \addvspace{-\parskip}%
          \fi
        \else
          \addpenalty\@itempenalty
          \addvspace\itemsep
        \fi
        \global\@inlabeltrue
      \fi
      \everypar{%
        \@minipagefalse
        \global\@newlistfalse
        \if@inlabel
          \global\@inlabelfalse
          {\setbox\z@\lastbox \ifvoid\z@ \kern-\itemindent \fi}%
          \box\@labels
          \penalty\z@
        \fi
        \if@nobreak
          \@nobreakfalse
          \clubpenalty \@M
        \else
          \clubpenalty \@clubpenalty
          \everypar{}%
        \fi}%
      \if@noitemarg
        \@noitemargfalse
        \if@nmbrlist
          \refstepcounter\@listctr
        \fi
      \fi
      \sbox\@tempboxa{\makelabel{#1}}%
      \global\setbox\@labels\hbox{%
        \unhbox\@labels
        \hskip \itemindent
        \hskip -\labelwidth
        \hskip -\labelsep
        \ifdim \wd\@tempboxa >\labelwidth
          \box\@tempboxa
        \else
          \hbox to\labelwidth {\unhbox\@tempboxa}%
        \fi
        \hskip \labelsep}%
      \ignorespaces}
    \def\makelabel#1{%
      \@latex@error{Lonely \string\item--perhaps a missing
            list environment}\@ehc}
    """#
    static let commandDefinitions = ##"""
    \def\null{\hbox{}}
    \def\nointerlineskip{\prevdepth-\@m\p@}
    \def\normalbaselines{\lineskip\normallineskip\baselineskip\normalbaselineskip\lineskiplimit\normallineskiplimit}
    \def\offinterlineskip{\baselineskip-\@m\p@\lineskip\z@\lineskiplimit\maxdimen}
    \newif\if@pboxsw
    \let\@parboxto\@empty
    \def\bm@c{\hss\unhbox\@tempboxa\hss}
    \def\bm@l{\unhbox\@tempboxa\hss}\let\bm@t\bm@l
    \def\bm@r{\hss\unhbox\@tempboxa}\let\bm@b\bm@r
    \def\bm@s{\unhbox\@tempboxa}
    \DeclareRobustCommand\fbox[1]{%
      \leavevmode
      \setbox\@tempboxa\hbox{%
        \color@begingroup
          \kern\fboxsep{#1}\kern\fboxsep
        \color@endgroup}%
      \@frameb@x\relax}
    \DeclareRobustCommand\framebox{%
      \@ifnextchar(%)
        \@framepicbox{\@ifnextchar[\@framebox\fbox}}%
    \def\@framebox[#1]{%
      \@ifnextchar[%]
        {\@iframebox[#1]}%
        {\@iframebox[#1][c]}}
    \long\def\@iframebox[#1][#2]#3{%
      \leavevmode
      \@begin@tempboxa\hbox{#3}%
        \setlength\@tempdima{#1}%
        \setbox\@tempboxa\hbox to\@tempdima
             {\kern\fboxsep
              \expandafter\ifx\csname bm@#2\endcsname\relax
                \bm@c
                \@latex@warning{Unexpected alignment #2}%
              \else
                \csname bm@#2\endcsname
              \fi
              \kern\fboxsep}%
        \@frameb@x{\kern-\fboxrule}%
      \@end@tempboxa}
    \def\@frameb@x#1{%
      \@tempdima\fboxrule
      \advance\@tempdima\fboxsep
      \advance\@tempdima\dp\@tempboxa
      \hbox{%
        \lower\@tempdima\hbox{%
          \vbox{%
            \hrule\@height\fboxrule
            \hbox{%
              \vrule\@width\fboxrule
              #1%
              \vbox{%
                \vskip\fboxsep
                \box\@tempboxa
                \vskip\fboxsep}%
              #1%
              \vrule\@width\fboxrule}%
            \hrule\@height\fboxrule}%
                              }%
            }%
    }
    \newif\if@in@minipage@env
    \def\minipage{%
      \@ifnextchar[%]
        \@iminipage
        {\@iiiminipage c\relax[s]}}
    \def\@iminipage[#1]{%
      \@ifnextchar[%]
        {\@iiminipage{#1}}%
        {\@iiiminipage{#1}\relax[s]}}
    \def\@iiminipage#1[#2]{%
      \@ifnextchar[%]
        {\@iiiminipage{#1}{#2}}%
        {\@iiiminipage{#1}{#2}[#1]}}
    \def\@iiiminipage#1#2[#3]#4{%
      \leavevmode
      \@pboxswfalse
      \setlength\@tempdima{#4}%
      \def\@mpargs{{#1}{#2}[#3]{#4}}%
      \setbox\@tempboxa\vbox\bgroup
        \color@begingroup
          \hsize\@tempdima
          \textwidth\hsize \columnwidth\hsize
          \if@in@minipage@env
            \ifvoid\@mpfootins\else
              \@latex@warning{Nested minipage:
                footnotes may be misplaced}%
            \fi
          \else
            \@in@minipage@envtrue
          \fi
          \@parboxrestore
          \def\@mpfn{mpfootnote}\def\thempfn{\thempfootnote}\c@mpfootnote\z@
          \let\@footnotetext\@mpfootnotetext
          \let\@listdepth\@mplistdepth \@mplistdepth\z@
          \@minipagerestore
          \@setminipage}
     \let\@minipagerestore=\relax
    \def\endminipage{%
        \par
        \unskip
        \ifvoid\@mpfootins\else
          \vskip\skip\@mpfootins
          \normalcolor
          \footnoterule
          \unvbox\@mpfootins
        \fi
        \@minipagefalse   %% added 24 May 89
      \color@endgroup
      \egroup
      \expandafter\@iiiparbox\@mpargs{\unvbox\@tempboxa}}
    \countdef\@mplistdepth=154
    \def\break{\penalty-\@M}
    \DeclareRobustCommand\makebox{\leavevmode\@ifnextchar(\@makepicbox{\@ifnextchar[\@makebox\mbox}}
    \def\@makebox[#1]{\@ifnextchar[{\@imakebox[#1]}{\@imakebox[#1][c]}}
    \long\def\@imakebox[#1][#2]#3{\@begin@tempboxa\hbox{#3}%
      \setlength\@tempdima{#1}\hbox to\@tempdima{%
        \expandafter\ifx\csname bm@#2\endcsname\relax\bm@c\@latex@warning{Unexpected alignment #2}%
        \else\csname bm@#2\endcsname\fi}\@end@tempboxa}
    \DeclareRobustCommand\parbox{\@ifnextchar[\@iparbox{\@iiiparbox c\relax[s]}}
    \def\@iparbox[#1]{\@ifnextchar[{\@iiparbox{#1}}{\@iiiparbox{#1}\relax[s]}}
    \def\@iiparbox#1[#2]{\@ifnextchar[{\@iiiparbox{#1}{#2}}{\@iiiparbox{#1}{#2}[#1]}}
    \long\def\@iiiparbox#1#2[#3]#4#5{\leavevmode\@pboxswfalse\setlength\@tempdima{#4}%
      \@begin@tempboxa\vbox{\hsize\@tempdima\@parboxrestore#5\@@par}%
      \ifx\relax#2\else\setlength\@tempdimb{#2}\edef\@parboxto{to\the\@tempdimb}\fi
      \if#1b\vbox\else\if#1t\vtop\else\ifmmode\vcenter\else\@pboxswtrue $\vcenter\fi\fi\fi
      \@parboxto{\let\hss\vss\let\unhbox\unvbox
        \expandafter\ifx\csname bm@#3\endcsname\relax\bm@c\@latex@warning{Unexpected alignment #3}%
        \else\csname bm@#3\endcsname\fi}%
      \if@pboxsw\m@th$\fi\@end@tempboxa}
    \dimendef\@ovri=98
    \let\color@begingroup\begingroup
    \def\color@setgroup{\color@begingroup}
    \def\color@endgroup{\endgraf\@endpefalse\endgroup}
    \long\def\@begin@tempboxa#1#2{\begingroup
      \setbox\@tempboxa#1{\color@begingroup#2\color@endgroup}%
      \def\width{\wd\@tempboxa}\def\height{\ht\@tempboxa}\def\depth{\dp\@tempboxa}%
      \let\totalheight\@ovri\totalheight\height\advance\totalheight\depth}
    \let\@end@tempboxa\endgroup
    \DeclareRobustCommand\raisebox[1]{\leavevmode
      \@ifnextchar[{\@rsbox{#1}}{\@irsbox{#1}[]}}
    \def\@rsbox#1[#2]{\@ifnextchar[{\@iirsbox{#1}[#2]}{\@irsbox{#1}[#2]}}
    \long\def\@irsbox#1[#2]#3{\@begin@tempboxa\hbox{#3}%
      \setlength\@tempdima{#1}%
      \ifx\\#2\\\else\setlength\@tempdimb{#2}\fi
      \setbox\@tempboxa\hbox{\raise\@tempdima\box\@tempboxa}%
      \ifx\\#2\\\else\ht\@tempboxa\@tempdimb\fi
      \box\@tempboxa\@end@tempboxa}
    \long\def\@iirsbox#1[#2][#3]#4{\@begin@tempboxa\hbox{#4}%
      \setlength\@tempdima{#1}\setlength\@tempdimb{#2}\setlength\dimen@{#3}%
      \setbox\@tempboxa\hbox{\raise\@tempdima\box\@tempboxa}%
      \ht\@tempboxa\@tempdimb\dp\@tempboxa\dimen@\box\@tempboxa\@end@tempboxa}
    \newif\ifdt@p
    \protected\def\openup{\afterassignment\@penup\dimen@}
    \def\@penup{\advance\lineskip\dimen@\advance\baselineskip\dimen@\advance\lineskiplimit\dimen@}
    \def\baren@inneraddpenalty#1{\if@minipage\else\if@nobreak\else
      \ifdim\lastskip=\z@ \penalty#1\relax
      \else
        \@tempskipb\lastskip
        \begingroup\@tempskipa\@tempskipb
        \advance\@tempskipb\ifdim\prevdepth>\maxdepth\maxdepth\else
          \ifdim\prevdepth=-\@m\p@\z@\else\prevdepth\fi\fi
        \vskip-\@tempskipb\penalty#1%
        \ifdim\@tempskipa=\@tempskipb\else\advance\@tempskipb-\@tempskipa\vskip\@tempskipb\fi
        \vskip\@tempskipa\endgroup
      \fi\fi\fi}
    \def\baren@inneraddvskip#1{\setlength\@tempskipb{#1}%
      \ifdim\lastskip<\@tempskipb\vskip-\lastskip\vskip\@tempskipb
      \else\ifdim\@tempskipb<\z@\ifdim\lastskip<\z@\else
        \advance\@tempskipb\lastskip\vskip-\lastskip\vskip\@tempskipb
      \fi\fi\fi}
    \newcommand\AtBeginEnvironment[2][.]{\AddToHook{env/#2/begin}[#1]}
    \newcommand\AtEndEnvironment[2][.]{\AddToHook{env/#2/end}[#1]}
    \newcommand\BeforeBeginEnvironment[2][.]{\AddToHook{env/#2/before}[#1]}
    \newcommand\AfterEndEnvironment[2][.]{\AddToHook{env/#2/after}[#1]}
    \protected\def\@normalcr{\let\reserved@e\relax\let\reserved@f\relax\@ifstar{\let\reserved@e\vadjust\let\reserved@f\nobreak\@xnewline}\@xnewline}
    \let\\\@normalcr
    \DeclareRobustCommand\newline{\@normalcr\relax}
    \protected\def\@centercr{\ifhmode\unskip\else
      \@latex@error{There's no line here to end}\@ehc\fi
      \par\@ifstar{\nobreak\@xcentercr}\@xcentercr}
    \def\@xcentercr{\addvspace{-\parskip}\@ifnextchar[\@icentercr\ignorespaces}
    \def\@icentercr[#1]{\vskip#1\relax\ignorespaces}
    \protected\def\,{\ifmmode\mskip\thinmuskip\else\ifvmode\expandafter\indent\fi\kern.16667em\fi\relax}
    \let\thinspace\,
    \def\@{\spacefactor\@m{}}
    \DeclareRobustCommand\TeX{T\kern-.1667em\lower.5ex\hbox{E}\kern-.125emX\@}
    \DeclareRobustCommand\LaTeX{L\kern-.36em{\sbox\z@ T%
      \vbox to\ht\z@{\hbox{\glb@settings\fontsize\sf@size\z@\selectfont A}\vss}}%
      \kern-.15em\TeX}
    \let\size@update\relax
    \def\set@fontsize#1#2#3{\baren@fontrequest{#1}{#2}{#3}%
      \def\size@update{%
        \baselineskip\f@baselineskip\relax
        \baselineskip\f@linespread\baselineskip
        \normalbaselineskip\baselineskip
        \setbox\strutbox\hbox{\vrule\@height.7\baselineskip
          \@depth.3\baselineskip\@width\z@}%
        \let\size@update\relax}}
    \def\linespread#1{\set@fontsize{#1}{\f@size}{\f@baselineskip}}
    \long\def\@whilenum#1\do#2{\ifnum#1\relax#2\relax\@iwhilenum{#1\relax#2\relax}\fi}
    \long\def\@iwhilenum#1{\ifnum#1\expandafter\@iwhilenum\else\expandafter\@gobble\fi{#1}}
    \long\def\@whiledim#1\do#2{\ifdim#1\relax#2\@iwhiledim{#1\relax#2}\fi}
    \long\def\@iwhiledim#1{\ifdim#1\expandafter\@iwhiledim\else\expandafter\@gobble\fi{#1}}
    \def\@pkgextension{sty}\def\@clsextension{cls}
    \def\@arrayparboxrestore{\let\if@nobreak\iffalse\let\if@noskipsec\iffalse
      \let\par\@@par\let\-\@dischyph\let\'\@acci\let\`\@accii\let\=\@acciii
      \parindent\z@\parskip\z@skip\everypar{}\linewidth\hsize\@totalleftmargin\z@
      \leftskip\z@skip\rightskip\z@skip\@rightskip\z@skip\parfillskip\@flushglue
      \lineskip\normallineskip\lineskiplimit\normallineskiplimit\baselineskip\normalbaselineskip\sloppy}
    \def\strip@prefix#1>{}
    \begingroup\catcode80=12 \catcode84=12
    \lowercase{\endgroup\def\rem@pt#1.#2PT{#1\ifnum#2>0 .#2\fi}}
    \def\strip@pt{\expandafter\rem@pt\the}
    \def\@makeother#1{\catcode`#1=12\relax}
    \def\@star@or@long#1{%
      \@ifstar
       {\let\l@ngrel@x\relax#1}%
       {\let\l@ngrel@x\long#1}}
    
    \let\l@ngrel@x\relax
    
    \long\def\@argdef#1[#2]#3{%
       \@ifdefinable #1{\@yargdef#1\@ne{#2}{#3}}}
    \long\def\@xargdef#1[#2][#3]#4{%
      \@ifdefinable#1{%
         \expandafter\def\expandafter#1\expandafter{%
              \expandafter
              \@protected@testopt
              \expandafter
              #1%
              \csname\string#1\endcsname
              {#3}}%
           \expandafter\@yargdef
              \csname\string#1\endcsname
               \tw@
               {#2}%
               {#4}}}
    
    \long \def \@yargdef #1#2#3{%
      \ifx#2\tw@
        \def\reserved@b##11{[####1]}%
      \else
        \let\reserved@b\@gobble
      \fi
      \expandafter
        \@yargd@f \expandafter{\number #3}#1%
    }
    \long \def \@yargd@f#1#2{%
      \def \reserved@a ##1#1##2##{%
        \expandafter\def\expandafter#2\reserved@b ##1#1%
        }%
      \l@ngrel@x \reserved@a 0##1##2##3##4##5##6##7##8##9###1%
    }
    \long\def\@reargdef#1[#2]{%
      \@yargdef#1\@ne{#2}}
    """## + "\n" + pictureDefinitions

    // Append new kernel interfaces after the established format source, so
    // existing token locations do not move when an interface is added.
    static let packageCommandDefinitions = #"""
    \def\new@command#1{%
      \@testopt{\@newcommand#1}0}
    \def\@newcommand#1[#2]{%
      \kernel@ifnextchar [{\@xargdef#1[#2]}%
                    {\@argdef#1[#2]}}
    \def\eject{\par\break}
    """#

    // The continuations of ltdefns.dtx's star lookahead. Keep their input
    // live when the first assignment is observable by the caller.
    static let commandDefinitionContinuations = #"""
    \def\renew@command#1{%
      \begingroup \escapechar\m@ne\xdef\@gtempa{{\string#1}}\endgroup
      \expandafter\@ifundefined\@gtempa
         {\@latex@error{Command \string#1 undefined}\@ehc}%
         \relax
      \let\@ifdefinable\@rc@ifdefinable
      \new@command#1}
    \def\provide@command#1{%
      \begingroup
        \escapechar\m@ne\xdef\@gtempa{{\string#1}}%
      \endgroup
      \expandafter\@ifundefined\@gtempa
        {\def\reserved@a{\new@command#1}}%
        {\def\reserved@a{\renew@command\reserved@a}}%
       \reserved@a}%
    \def\declare@robustcommand#1{%
       \ifx#1\@undefined\else\ifx#1\relax\else
          \@latex@info{Redefining \string#1}%
       \fi\fi
       \edef\reserved@a{\string#1}%
       \def\reserved@b{#1}%
       \edef\reserved@b{\expandafter\strip@prefix\meaning\reserved@b}%
       \edef#1{%
          \ifx\reserved@a\reserved@b
             \noexpand\x@protect
             \noexpand#1%
          \fi
          \noexpand\protect
          \expandafter\noexpand\csname
             \expandafter\@gobble\string#1 \endcsname
       }%
       \let\@ifdefinable\@rc@ifdefinable
       \expandafter\new@command\csname
          \expandafter\@gobble\string#1 \endcsname
    }
    """#
}
