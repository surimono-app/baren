// LaTeX-derived definitions are adapted for Baren and remain under LPPL-1.3c-or-later.
// See Notices/LaTeX-command-format.md for original sources, changes, and maintenance.
// Float-related definitions are also described in Notices/LaTeX-float-format.md.
// Pinned format constants and initial values are independently checked against
// pdfLaTeX. A count alias has to share storage with e.g. \count193, including
// assignment, grouping, expansion and arithmetic on either spelling.
extension EngineJob {
    // The older class interface takes a baseline, a legacy font command and
    // the NFSS size. LaTeX passes only the baseline and size to the live selector.
    static let legacySizeDefinitions = #"""
    \def\@setsize#1#2#3#4{\@setfontsize#1{#4}{#2}}
    """#

    static let documentClassHookDefinition = #"""
    \def\@documentclasshook{%
      \ifx\@normalsize\@undefined
        \let\@normalsize\normalsize
      \fi
    }
    """#

    static let loadedVersionDefinition = #"""
    % Run the live version test after the file and its hooks, while its
    % name is still current. Even an empty date is observable: packages
    % such as fontenc temporarily replace the selector for one call.
    \def\baren@checkloadedversion#1{%
      \@ifl@ter\@currext{\@currname}{#1}{}{%
        \@latex@warning@no@line{Requested \@currname.\@currext\space
          version #1 exceeds declared version \csname ver@\@currname.\@currext\endcsname}}}
    """#

    static let mathScriptAliasDefinitions = #"""
    \let\sp=^
    \let\sb=_
    """#

    static let standardClassDefinitions: (beforeTemplates: String, fromTemplates: String) = {
        var source = #"""
        % The pinned format starts with English hyphenation. Language-name
        % metadata is an ordinary macro, independent of the language register.
        \def\languagename{english}
        \def\@ifpackagelater{\@ifl@ter\@pkgextension}
        \def\@ifclasslater{\@ifl@ter\@clsextension}
        \def\IfFormatAtLeastTF{\@ifl@t@r\fmtversion}
        \let\IfPackageAtLeastTF\@ifpackagelater
        \let\IfClassAtLeastTF\@ifclasslater
        \def\IfFileAtLeastTF#1{\expandafter\@ifl@t@r\csname ver@#1\endcsname}
        \def\@ifl@ter#1#2{\expandafter\@ifl@t@r\csname ver@#2.#1\endcsname}
        \def\@ifl@t@r#1#2{%
          \ifnum\expandafter\@parse@version@#1//00\@nil<%
                \expandafter\@parse@version@#2//00\@nil
            \expandafter\@secondoftwo
          \else
            \expandafter\@firstoftwo
          \fi}
        \def\@parse@version@#1{\@parse@version0#1}
        \def\@parse@version#1/#2/#3#4#5\@nil{%
        \@parse@version@dash#1-#2-#3#4\@nil
        }
        \def\@parse@version@dash#1-#2-#3#4#5\@nil{%
          \if\relax#2\relax\else#1\fi#2#3#4 }
        \def\smallskip{\vspace\smallskipamount}\def\medskip{\vspace\medskipamount}\def\bigskip{\vspace\bigskipamount}
        \protected\long\def\par{\baren@formatpar}\let\@@par\par
        \let\endgraf\@@par
        % The native page builder supplies the packed page. Keep its output
        % action in a real, copyable macro so package wrappers and appended
        % state changes execute at each physical page, in the output group.
        \def\@outputpage{\baren@standardoutputpage}
        % Packages capture one expansion of clearpage before wrapping it.
        % A native command under the public name would capture itself and
        % recurse after that name is redefined (for example by wrapfig).
        \def\clearpage{\baren@clearpage}
        \chardef\voidb@x=10 \def\leavevmode{\unhbox\voidb@x}
        \chardef\@ne=1 \chardef\tw@=2 \chardef\@xxxii=32
        \def\nfss@catcodes{\makeatletter
          \catcode32=9\relax\catcode9=9\relax\catcode13=9\relax
          \catcode92=0\relax\catcode123=1\relax\catcode125=2\relax
          \catcode35=6\relax\catcode94=7\relax\catcode37=14\relax
          \@makeother\<\@makeother\>\@makeother\*\@makeother\.
          \@makeother\-\@makeother\/\@makeother\[\@makeother\]
          \@makeother\`\@makeother\'\@makeother\"}
        \mathchardef\@m=1000 \mathchardef\@M=10000
        \mathchardef\@Mi=10001 \mathchardef\@Mii=10002
        \mathchardef\@Miii=10003 \mathchardef\@Miv=10004
        \DeclareRobustCommand\usefont[4]{\fontencoding{#1}\fontfamily{#2}%
          \fontseries{#3}\fontshape{#4}\selectfont\ignorespaces}
        \DeclareRobustCommand\neq{\not=}
        \DeclareRobustCommand\ne{\not=}
        \newif\ifv@ \newif\ifh@
        \DeclareRobustCommand\vphantom{\v@true\h@false\ph@nt}
        \DeclareRobustCommand\hphantom{\v@false\h@true\ph@nt}
        \DeclareRobustCommand\phantom{\v@true\h@true\ph@nt}
        \def\ph@nt{\ifmmode\expandafter\mathpalette\expandafter\mathph@nt
                   \else\expandafter\makeph@nt\fi}
        \def\makeph@nt#1{\setbox\z@\hbox{\color@begingroup#1\color@endgroup}\finph@nt}
        \def\mathph@nt#1#2{\setbox\z@\hbox{$\m@th#1{#2}$}\finph@nt}
        \def\finph@nt{\setbox\tw@\hbox{}%
          \ifv@\ht\tw@\ht\z@ \dp\tw@\dp\z@\fi
          \ifh@\wd\tw@\wd\z@\fi
          \ifvmode\leavevmode\fi\box\tw@}
        \def\ialign{\everycr{}\tabskip\z@skip\halign}
        \skipdef\sp@ce@skip=27
        \def\@vspace@calcify#1{\setlength\sp@ce@skip{#1}\vskip\sp@ce@skip}
        \DeclareRobustCommand\shortstack{\@ifnextchar[\@shortstack{\@shortstack[c]}}
        \def\@shortstack[#1]{\leavevmode\vbox\bgroup
          \baselineskip-\p@\lineskip3\p@
          \let\mb@l\hss\let\mb@r\hss
          \expandafter\let\csname mb@#1\endcsname\relax
          \let\\\@stackcr\@ishortstack}
        \def\@ishortstack#1{\ialign{\mb@l {##}\unskip\mb@r\cr #1\crcr}\egroup}
        \protected\def\@stackcr{\@ifstar\@ixstackcr\@ixstackcr}
        \def\@ixstackcr{\@ifnextchar[\@istackcr{\cr\ignorespaces}}
        \def\@istackcr[#1]{\cr\noalign{\@vspace@calcify{#1}}\ignorespaces}
        \def\DeclareErrorFont#1#2#3#4#5{%
          \xdef\error@fontshape{\noexpand\expandafter\noexpand\split@name\noexpand\string
            \expandafter\noexpand\csname#1/#2/#3/#4/#5\endcsname\noexpand\@nil}%
          \gdef\default@family{#2}\gdef\default@series{#3}\gdef\default@shape{#4}}
        \def\topfraction{.7}\def\bottomfraction{.3}\def\textfraction{.2}
        \def\floatpagefraction{.5}\def\dbltopfraction{.7}\def\dblfloatpagefraction{.5}
        \protected\def\frenchspacing{\sfcode46=1000\sfcode63=1000\sfcode33=1000\sfcode58=1000\sfcode59=1000\sfcode44=1000 }
        \protected\def\nonfrenchspacing{\sfcode46=3000\sfcode63=3000\sfcode33=3000\sfcode58=2000\sfcode59=1500\sfcode44=1250 }
        \let\@texttop\relax\let\@textbottom\relax
        \def\raggedbottom{\baren@raggedbottom\let\@texttop\relax\def\@textbottom{\vskip0pt plus .0001fil}}
        \def\flushbottom{\baren@flushbottom\let\@texttop\relax\let\@textbottom\relax}
        \def\footnoterule{\kern-3pt\hrule\@width2in\kern2.6pt}
        \DeclareRobustCommand\sloppy{\tolerance 9999\emergencystretch 3em\hfuzz .5\p@\vfuzz\hfuzz}
        \protected\def\fussy{\emergencystretch\z@\tolerance 200\hfuzz .1\p@\vfuzz\hfuzz}
        \def\@seccntformat#1{\csname the#1\endcsname\quad}
        \def\nfss@text#1{{\mbox{#1}}}
        \DeclareRobustCommand\textbf[1]{\baren@textfont{\bfseries}{#1}}
        \DeclareRobustCommand\textmd[1]{\baren@textfont{\mdseries}{#1}}
        \DeclareRobustCommand\textnormal[1]{\baren@textfont{\normalfont}{#1}}
        \let\nocorr\relax \def\nocorrlist{,.}
        \DeclareRobustCommand\emph[1]{\baren@textfont{\em}{#1}}
        \DeclareRobustCommand\textit[1]{\baren@textfont{\itshape}{#1}}
        \DeclareRobustCommand\textsl[1]{\baren@textfont{\slshape}{#1}}
        % textsc is installed by DeclareTextFontCommand during format setup.
        \DeclareRobustCommand\textup[1]{\baren@textfont{\upshape}{#1}}
        \protected\def\enspace{\ifvmode\indent\fi\kern.5em }
        \def\removelastskip{\ifdim\lastskip=\z@\else\vskip-\lastskip\fi}
        \def\@input#1{\InputIfFileExists{#1}{}{\typeout{No file #1.}}}
        \chardef\@tempboxa=30
        \chardef\@outputbox=49 \chardef\@leftcolumn=50 \chardef\@holdpg=51
        \chardef\@cclv=255 \mathchardef\@cclvi=256
        \def\newsavebox#1{\@ifdefinable{#1}{\newbox#1}}
        \long\def\sbox#1#2{\setbox#1\hbox{{#2}}}
        \def\@hangfrom#1{\setbox\@tempboxa\hbox{{#1}}\hangindent\wd\@tempboxa\noindent\box\@tempboxa}
        \def\@xsect#1{\@tempskipa#1\relax\ifdim\@tempskipa>\z@
          \par\nobreak\vskip\@tempskipa\@afterheading
          \else\@nobreakfalse\global\@noskipsectrue
            \everypar{\if@noskipsec\global\@noskipsecfalse\baren@removeindent
              \clubpenalty\@M\begingroup\baren@beginrunintitle\@svsechd\baren@endrunintitle\endgroup\unskip
              \@tempskipa#1\relax\hskip-\@tempskipa
              \else\clubpenalty\@clubpenalty\everypar{}\fi}\fi\ignorespaces}
        \def\baren@afterheadingpar{\if@nobreak\@nobreakfalse\clubpenalty\@M
            \if@afterindent\else\baren@removeindent\fi
            \else\clubpenalty\@clubpenalty\everypar{}\fi}
        \newif\if@noskipsec \@noskipsectrue
        \def\@nobreakfalse{\global\let\if@nobreak\iffalse}
        \def\@nobreaktrue{\global\let\if@nobreak\iftrue}
        \@nobreakfalse
        \newif\if@afterindent
        \def\@afterindenttrue{\let\if@afterindent\iftrue\baren@afterindenttrue}
        \def\@afterindentfalse{\let\if@afterindent\iffalse\baren@afterindentfalse}
        \@afterindenttrue
        \def\nobreak{\penalty10000 }
        \protected\def\allowbreak{\penalty0 }
        \protected\def\raggedright{\let\\\@centercr\@rightskip\@flushglue\rightskip\@rightskip
          \finalhyphendemerits=\z@\leftskip\z@skip\parindent\z@}
        \protected\def\raggedleft{\let\\\@centercr\rightskip\z@skip\leftskip\@flushglue
          \finalhyphendemerits=\z@\parindent\z@\parfillskip\z@skip}
        \def\flushleft{\trivlist\raggedright\item\relax}\def\endflushleft{\endtrivlist}
        \def\flushright{\trivlist\raggedleft\item\relax}\def\endflushright{\endtrivlist}
        \let\sectionmark\@gobble\let\subsectionmark\@gobble
        \let\subsubsectionmark\@gobble\let\paragraphmark\@gobble\let\subparagraphmark\@gobble
        \def\mathpalette#1#2{\mathchoice
          {#1\displaystyle{#2}}{#1\textstyle{#2}}{#1\scriptstyle{#2}}{#1\scriptscriptstyle{#2}}}
        \def\@nnil{\@nil}
        \long\def\@for#1:=#2\do#3{\expandafter\def\expandafter\@fortmp\expandafter{#2}%
          \ifx\@fortmp\@empty\else\expandafter\baren@forstart\expandafter{#2}{#1}{#3}\fi}
        \long\def\baren@forstart#1#2#3{\baren@forstep#2{#3}#1,\@nil,\baren@forstop}
        \long\def\baren@forstep#1#2#3,#4\baren@forstop{\def#1{#3}%
          \ifx#1\@nnil\expandafter\@gobble\else\expandafter\@firstofone\fi
            {#2\baren@forstep#1{#2}#4\baren@forstop}}
        \def\@expandtwoargs#1#2#3{%
        \protected@edef\reserved@a{\noexpand#1{#2}{#3}}\reserved@a}
        \def\@options{\ProcessOptions*}
        \let\baren@processoptions\ProcessOptions
        \def\ProcessOptions{%
          \let\ds@\@empty
          \protected@edef\@curroptions{\@ptionlist{\@currname.\@currext}}%
          \baren@processoptions}
        \let\baren@requirepackagewithoptions\RequirePackageWithOptions
        \def\RequirePackageWithOptions{%
          \AtEndOfPackage{\expandafter\let
            \csname unprocessedoptions-\@currname.\@currext\endcsname\relax}%
          \baren@requirepackagewithoptions}
        \let\@unprocessedoptions\@undefined
        \def\@@unprocessedoptions{%
          \ifx\@currext\@pkgextension
            \protected@edef\@curroptions{\@ptionlist{\@currname.\@currext}}%
            \@for\CurrentOption:=\@curroptions\do{%
              \ifx\CurrentOption\@empty\else\@unknownoptionerror\fi}%
          \fi}
        \@onlypreamble\@unprocessedoptions
        \@onlypreamble\@@unprocessedoptions
        % The tail of load@onefile@withoptions after InputIfFileExists returns.
        % These ordinary tokens keep marker assignments, end-hook execution,
        % legacy acknowledgement and cleanup in the original kernel order.
        \def\baren@finishloadedfile{%
          \expandafter\let\csname unprocessedoptions-\@currname.\@currext\endcsname
            \@@unprocessedoptions
          \csname\@currname.\@currext-h@@k\endcsname
          \expandafter\let\csname\@currname.\@currext-h@@k\endcsname\@undefined
          \ifx\@unprocessedoptions\relax
            \let\@unprocessedoptions\@undefined
          \else
            \csname unprocessedoptions-\@currname.\@currext\endcsname
          \fi
          \expandafter\let\csname unprocessedoptions-\@currname.\@currext\endcsname\@undefined
          \ifx\@currext\@pkgextension
            \UseOneTimeHook{package/\@currname/after}%
            \UseHook{package/after}%
          \else
            \ifx\@currext\@clsextension
              \UseOneTimeHook{class/\@currname/after}%
              \UseHook{class/after}%
            \fi
          \fi}
        \def\@fileswith@pti@ns#1[#2]#3[#4]{%
          \ifx#1\@clsextension
            \ifx\@classoptionslist\relax
              \protected@xdef\@classoptionslist{\zap@space#2 \@empty}%
              \gdef\@raw@classoptionslist{#2}%
              \def\reserved@a{%
                \@onefilewithoptions#3[{#2}][{#4}]#1%
                \@documentclasshook}%
            \else
              \def\reserved@a{%
                \@onefilewithoptions#3[{#2}][{#4}]#1}%
            \fi
          \else
            \def\reserved@b##1,{%
              \ifx\@nnil##1\relax\else
                \ifx\@nnil##1\@nnil\else
                 \noexpand\@onefilewithoptions##1[{\unexpanded{#2}}][{#4}]%
                 \noexpand\@pkgextension
                \fi
                \expandafter\reserved@b
              \fi}%
              \edef\reserved@a{\zap@space#3 \@empty}%
              \edef\reserved@a{\expandafter\reserved@b\reserved@a,\@nnil,}%
          \fi
          \reserved@a}
        \let\@@fileswith@pti@ns\@fileswith@pti@ns
        \def\@badrequireerror#1[#2]#3[#4]{%
          \@latex@error
            {\noexpand\RequirePackage or \noexpand\LoadClass
                 in Options Section}%
            {The \@cls@pkg\space `\@currname' is defective.\MessageBreak
             It attempts to load `#3' in the options section, i.e.,\MessageBreak
             between \noexpand\DeclareOption and \string\ProcessOptions.}}
        \@onlypreamble\@fileswith@pti@ns
        \@onlypreamble\@@fileswith@pti@ns
        \@onlypreamble\@badrequireerror
        \let\@declaredoptions\@empty
        \let\CurrentOption\@empty
        \long\def\@declareoption#1#2{%
          \xdef\@declaredoptions{\@declaredoptions,#1}%
          \toks@{#2}%
          \expandafter\edef\csname ds@#1\endcsname{\the\toks@}}
        \long\def\@defdefault@ds#1{%
          \toks@{#1}%
          \edef\default@ds{\the\toks@}}
        \let\@unusedoptionlist\@empty
        \def\@remove@eq@value#1=#2\@nil{\baren@trimspaces{#1}}
        \def\@removeelement#1#2#3{%
          \def\reserved@a##1,#1,##2\reserved@a{##1,##2\reserved@b}%
          \def\reserved@b##1,\reserved@b##2\reserved@b{%
            \ifx,##1\@empty\else##1\fi}%
          \edef#3{\expandafter\reserved@b\reserved@a,#2,\reserved@b,#1,\reserved@a}}
        \def\@use@ption{%
          \@expandtwoargs\@removeelement
             {\expandafter\@remove@eq@value\CurrentOption=\@nil}%
          \@unusedoptionlist\@unusedoptionlist
          \csname ds@\detokenize\expandafter{\CurrentOption}\endcsname}
        \@onlypreamble\@use@ption
        \def\remove@to@nnil#1\@nnil{}
        \def\in@#1#2%
         {%
           \begingroup
             \def\in@@##1#1{}%
             \toks@\expandafter{\in@@#2{}{}#1}%
             \edef\in@@{\the\toks@}%
           \expandafter\endgroup
           \ifx\in@@\@empty
             \in@false
           \else
             \in@true
           \fi
         }
        \newif\ifin@
        \def\@@line{\hb@xt@\hsize}
        \DeclareRobustCommand\leftline[1]{\@@line{#1\hss}}
        \DeclareRobustCommand\rightline[1]{\@@line{\hss#1}}
        \DeclareRobustCommand\centerline[1]{\@@line{\hss#1\hss}}
        \DeclareRobustCommand\rlap[1]{\hb@xt@\z@{#1\hss}}
        \def\@car#1#2\@nil{#1}
        \def\@cdr#1#2\@nil{#2}
        \long\def\@carcube#1#2#3#4\@nil{#1#2#3}
        \chardef\active=13
        \newif\if@firstamp
        \def\strut{\relax\ifmmode\copy\strutbox\else\unhcopy\strutbox\fi}
        \chardef\@arstrutbox=38
        \dimendef\maxdimen=10 \maxdimen=16383.99999pt
        \long\def\@forloop#1,#2,#3\@@#4#5{\def#4{#1}\ifx #4\@nnil \else
               #5\def#4{#2}\ifx #4\@nnil \else#5\@iforloop #3\@@#4{#5}\fi\fi}
        \long\def\@iforloop#1,#2\@@#3#4{\def#3{#1}\ifx #3\@nnil
               \expandafter\@fornoop \else
              #4\relax\expandafter\@iforloop\fi#2\@@#3{#4}}
        \long\def\@fornoop#1\@@#2#3{}
        \def\@onelevel@sanitize#1{\edef#1{\expandafter\strip@prefix\meaning#1}}
        \def\@tfor#1:={\@tf@r#1 }
        \long\def\@tf@r#1#2\do#3{\def\@fortmp{#2}\ifx\@fortmp\space\else
            \@tforloop#2\@nil\@nil\@@#1{#3}\fi}
        \long\def\@tforloop#1#2\@@#3#4{\def#3{#1}\ifx #3\@nnil
               \expandafter\@fornoop \else
              #4\relax\expandafter\@tforloop\fi#2\@@#3{#4}}
        \long\def\@break@tfor#1\@@#2#3{\fi\fi}
        \def\CheckCommand{\@ifstar{\baren@checkcommand{\newcommand*}}{\baren@checkcommand{\newcommand}}}
        \def\baren@checkcommand#1#2#3#{\baren@checkbody{#1}{#2}{#3}}
        \long\def\baren@checkbody#1#2#3#4{%
          \let\reserved@a\relax
          \expandafter\let\csname\string\reserved@a\endcsname\relax
          #1\reserved@a#3{#4}%
          \@ifundefined{\string\reserved@a}{\baren@checkeq#2\reserved@a}%
            {\expandafter\baren@checkeq\csname\string#2\expandafter\endcsname
              \csname\string\reserved@a\endcsname}}
        \def\baren@checkeq#1#2{\ifx#1#2\else
          \@latex@warning@no@line{Command \noexpand#1 has changed.\MessageBreak Check if current package is valid}\fi}
        \@onlypreamble\CheckCommand
        \def\hline{\noalign{\ifnum0=`}\fi\hrule\@height\arrayrulewidth
          \futurelet\reserved@a\@xhline}
        \def\@xhline{\ifx\reserved@a\hline
                       \vskip\doublerulesep
                       \vskip-\arrayrulewidth
                     \fi
              \ifnum0=`{\fi}}
        \protected\def\SuspendTagging#1{\csname tag_suspend:n\endcsname{#1}}
        \protected\def\ResumeTagging#1{\csname tag_resume:n\endcsname{#1}}
        \expandafter\let\csname tag_suspend:n\endcsname\@gobble
        \expandafter\let\csname tag_resume:n\endcsname\@gobble
        \def\UseExpandableTaggingSocket#1{%
          \ifcsname c__socket_tagsupport/#1_args_int\endcsname
            \expandafter\@firstoftwo\else\expandafter\@secondoftwo\fi
          {\ifcase\csname c__socket_tagsupport/#1_args_int\endcsname
             \expandafter\@empty\or\expandafter\@gobble\or\expandafter\@secondoftwo
             \else\expandafter\ERRORusetaggingsocket\fi}{\ERRORusetaggingsocket}}
        \protected\def\UseTaggingSocket{\UseExpandableTaggingSocket}
        \def\@addtopreamble#1{\edef\@preamble{\@preamble #1}}
        \def\@ampacol{\@addamp \@acol}
        \def\@acolampacol{\@acol\@addamp\@acol}
        \def\@arstrut{\relax\ifmmode\copy\@arstrutbox\else\unhcopy\@arstrutbox\fi}
        \long\def\@whilesw#1\fi#2{#1#2\@iwhilesw{#1#2}\fi\fi}
        \long\def\@iwhilesw#1\fi{#1\expandafter\@iwhilesw
                 \else\@gobbletwo\fi{#1}\fi}
        \def\arraystretch{1}
        \def\@currenvir{document}
        \def\@expl@sys@load@backend@@{}
        """#
        // In the untagged LaTeX format each socket still consumes its declared arguments.
        let tagSockets = [
            (0, ["para/restore", "recordtarget", "toc/leaders/before", "toc/leaders/after", "tbl/cell/begin",
                 "tbl/cell/end", "tbl/row/begin", "tbl/row/end", "tbl/pcell/begin", "tbl/pcell/end",
                 "tbl/init", "tbl/init/celldata", "tbl/finalize", "tbl/restore/celldata", "tbl/hmode/begin",
                 "tbl/hmode/end", "tbl/vmode/begin", "tbl/vmode/end", "tbl/longtable/init",
                 "tbl/longtable/finalize", "tbl/longtable/head", "tbl/longtable/foot", "tbl/leaders/begin",
                 "tbl/leaders/end", "float/hmode/begin", "float/hmode/end", "float/begin", "float/end",
                 "caption/end", "caption/label/begin", "caption/label/end"]),
            (1, ["toc/contentsline/before", "toc/contentsline/after", "toc/starttoc/before",
                 "toc/starttoc/after", "tbl/colspan", "caption/begin"]),
        ]
        var sockets = socketDefinitions + "\n"
        for (arity, names) in tagSockets {
            for name in names {
                sockets += "\n\\NewSocket{tagsupport/\(name)}{\(arity)}"
            }
        }
        let counters = [
            ("@chclass",160,0), ("@lastchclass",161,0), ("@chnum",162,0), ("@multicnt",166,0),
            ("@lowpenalty",193,0), ("@medpenalty",194,0), ("@highpenalty",195,0),
            ("@beginparpenalty",145,0), ("@endparpenalty",146,0), ("@itempenalty",144,0),
            ("interfootnotelinepenalty",23,100), ("@secpenalty",168,-300), ("@clubpenalty",135,150), ("col@number",178,1),
            ("@topnum",179,0), ("@dbltopnum",180,0), ("@botnum",181,0), ("@colnum",182,0),
            ("c@topnumber",185,2), ("c@bottomnumber",186,1), ("c@totalnumber",187,3), ("c@dbltopnumber",188,2),
            ("c@secnumdepth",169,0), ("c@tocdepth",170,0), ("c@equation",140,0),
            ("c@enumi",149,0), ("c@enumii",150,0), ("c@enumiii",151,0), ("c@enumiv",152,0),
            ("c@footnote",172,0), ("c@mpfootnote",173,0)
        ]
        for (name, number, initial) in counters {
            source += "\n\\countdef\\\(name)=\(number) \\\(name)=\(initial) "
            if name.hasPrefix("c@") {
                let bare = name.dropFirst(2)
                source += "\\def\\theH\(bare){\\the\\value{\(bare)}}"
                source += "\\def\\the\(bare){\\@arabic\\\(name)}\\def\\p@\(bare){}\\def\\cl@\(bare){}"
            }
        }
        let beforeTemplates = [
            source,
            floatDefinitions,
            floatAllocationDefinitions,
            listItemDefinitions,
            commandDefinitions,
            arrayPreambleDefinitions,
            footnoteDefinitions,
            japaneseMathAlphabetDefinitions,
            explSyntaxDefinitions,
            explMeaningCopyDefinitions,
            explExistenceDefinitions,
            explQuarkDefinitions,
            explVariableDefinitions,
            explClistDefinitions,
            explEqualityDefinitions,
            explExpansionDefinitions,
            explCSFreeDefinitions,
            explCSFreeCheckDefinitions,
            explIntegerAssignmentDefinitions,
            explMuSkipDefinitions,
            explStringAssignmentDefinitions,
            explFloatingPointStorageDefinitions,
            explProtectedValueDefinitions,
            explIODefinitions,
            explIntegerFunctionDefinitions,
            explClistMutationDefinitions,
            explFileDefinitions,
            explKeyQueryDefinitions,
            explKeyPropertyDefinitions,
            explMessageErrorDefinitions,
            explMessageInfoDefinitions,
            explWarningDefinitions,
            explNoValuePredicateDefinitions,
            explBoolLazyDefinitions,
            explIntegerChainComparisonDefinitions,
            explKeyValueParserDefinitions,
            templateParserSupportDefinitions,
        ].joined(separator: "\n")
        let fromTemplates = [
            templateDeclarationDefinitions,
            templateRuntimeSupportDefinitions,
            templateCodeDefinitions,
            templateInstanceDefinitions,
            emptyCustomClearPageDefinitions,
            makeColumnDefinitions,
            templateKeyApplicationDefinitions,
            explMetaKeyDefinitions,
            explFExpansionDefinitions,
            sockets,
            referenceSocketDefinitions,
            formatInitializationDefinitions,
        ].joined(separator: "\n")
        return (beforeTemplates, fromTemplates)
    }()

    func cancelHeadingEveryPar() {
        if sameMeaning(controlToken("if@nobreak"), controlToken("iftrue")) {
            assign(.control("if@nobreak"), .alias(.control("iffalse")), global: true)
            state.tokenLists[12] = []
        }
    }

    var hasPendingRunIn: Bool {
        document && sameMeaning(controlToken("if@noskipsec"), controlToken("iftrue"))
    }

    // The standard newpage macro starts any pending run-in paragraph before
    // it ejects the page. clearpage and cleardoublepage use the same step.
    func sectionAwarePageBreak(_ command: TeXToken) throws {
        // The live lineno paragraph command emits the final numbering
        // penalty. A layout-only flush would lose it on an implicit \par.
        let numberLastLine = document && state.lineNumberOutputAt != nil &&
            isDefined(.control("linenumberpar")) && sameMeaning(controlToken("par"), controlToken("linenumberpar"))
        if hasPendingRunIn {
            var tokens = [controlToken("leavevmode"), controlToken("global"), controlToken("@noskipsecfalse")]
            if numberLastLine { tokens.append(controlToken("par")) }
            try push(tokens + [controlToken("baren@pagebreak"), command])
        } else if numberLastLine || (document && sameMeaning(controlToken("if@endpe"), controlToken("iftrue"))) {
            // Kernel page breaks end a pending list continuation, even in
            // vertical mode. Let its local \par restore the regular indent.
            try push([controlToken("par"), controlToken("baren@pagebreak"), command])
        } else {
            try performPageBreak(command)
        }
    }

    // Record the actual empty hbox in the event stream before newpage.
    // Checking after the paragraph flush loses the distinction between
    // an insertion in vertical mode and one followed by an empty \noindent.
    private func prepareHeadingClear(at source: SourcePoint) throws {
        guard document, tracksColumnShipouts, state.customOutputAt == nil else { return }
        try advanceLayoutProbe()
        if pageProbe?.needsHeadingBoxBeforeClear == true { emit(.emptyBox(source)) }
    }

    func performPageBreak(_ command: TeXToken) throws {
        if command.symbol.name == "cleardoublepage" { try checkColumnClearpageMeaning() }
        if explicitOutput.hasPending {
            _ = try queueExplicitOutputNode(.glue(TeXGlue(stretch: .init(amountSP: 65_536, order: 1))), at: command.point)
            _ = try buildExplicitOutput(at: command.point, adding: .penalty(-10_000))
        }
        if document && pageProfileActive { emit(.floatColumnLimits(try floatColumnLimits())) }
        cancelHeadingEveryPar()
        let name = command.symbol.name
        if name != "newpage" { try prepareHeadingClear(at: command.point) }
        if name != "newpage", try state.customOutputAt != nil || needsLiveColumnStart() {
            // Resolve earlier contributions before the two adjacent output
            // penalties can share registers. No unrelated newpage may borrow
            // the following clearpage's lifetime.
            guard customClearPageSelection == nil else { throw fail("Nested custom clearpage output is unsupported") }
            try advanceLayoutProbe()
            let selection = CustomClearPageSelection()
            customClearPageSelection = selection
            defer { customClearPageSelection = nil }
            emitPageBreak(.clearLead(isDouble: name == "cleardoublepage", usesCustomSelection: true))
            try flushCurrentOutput(at: command.point)
            guard !selection.active else { throw fail("A custom clearpage retained its waiting floats") }
            if name == "cleardoublepage", sameMeaning(controlToken("if@twoside"), controlToken("iftrue")),
               try currentPage().isMultiple(of: 2) {
                if state.customOutputAt == nil {
                    throw fail("A blank verso with a changed @startcolumn is unsupported")
                }
                throw fail("A blank verso with a custom output routine is unsupported")
            }
        } else if name == "cleardoublepage" && sameMeaning(controlToken("if@twoside"), controlToken("iftrue")) {
            guard hasEmptyBoxHook(Self.everyVBoxRegister) else {
                throw fail("Box callbacks in a two-sided native cleardoublepage are unsupported")
            }
            // pLaTeX's horizontal output routine suppresses the blank
            // verso's head and folio. The LaTeX kernel keeps the current style.
            emit(engineProfile.isJapanese ? .clearToOddPageWithEmptyVerso : .clearToOddPage)
        } else {
            emitPageBreak(name == "newpage"
                ? .standalone : .clearLead(isDouble: name == "cleardoublepage", usesCustomSelection: false))
            if name != "newpage" { try flushCurrentOutput(at: command.point) }
        }
        try resetParagraphShape()
    }

    var inTwoColumns: Bool {
        sameMeaning(controlToken("if@twocolumn"), controlToken("iftrue"))
    }

    func columnMeasure(textWidth: Int64, two: Bool) -> Int64 {
        two ? (textWidth - state.dimensions["columnsep", default: 0]) / 2 : textWidth
    }

    func selectColumns(two: Bool) throws {
        try checkColumnClearpageMeaning()
        let heading = try two ? option() : nil
        if heading != nil, !document { throw fail("Full-width column heading before document body") }
        if document {
            cancelHeadingEveryPar()
            try prepareHeadingClear(at: point)
            emitPageBreak(.columnSwitch(toTwo: two))
        }
        try flushCurrentOutput(at: point)
        // Finish the old sheet while its output routine is active. The
        // class's initial column selection also executes a clearpage. Its
        // empty output must not pick up later preamble redefinitions.
        let resetQuotas = tracksColumnQuotas
        if !document || tracksColumnShipouts || resetQuotas { try advanceLayoutProbe() }
        usesColumnGeometry = true
        // The LaTeX column output routine starts paragraphs fully justified.
        // Built-in demonstration classes retain their historical ragged layout.
        state.paragraph.usesLineSettings = true
        for i in saved.indices { saved[i].paragraph.usesLineSettings = true }
        emit(.paragraphParameters(state.paragraph))
        let width = columnMeasure(textWidth: state.dimensions["textwidth", default: 0], two: two)
        emit(.columnWidth(two ? width : nil))
        for name in ["columnwidth", "hsize", "linewidth"] {
            try setDimension(name, width, global: true)
        }
        // The Japanese formats allocate col@number four slots earlier.
        // The LaTeX slot addresses @colnum (the float quota) there.
        guard case .countRegister(let columnNumber)? = getMeaning(controlToken("col@number")) else {
            throw fail("Column switching requires a col@number count register")
        }
        // The kernel sets the widths and switches globally, but assigns
        // \col@number in the current group.
        try writeCount(columnNumber, value: two ? 2 : 1, global: false)
        assign(.control("if@twocolumn"), .alias(.control(two ? "iftrue" : "iffalse")), global: true)
        // Both commands call \@floatplacement even when clearing the old
        // column did not ship anything (for example on an empty page).
        // With a heading, \@topnewpage waits until the inner group closes.
        if resetQuotas && heading == nil { emitFloatDefaults(resetCurrent: true) }
        if heading == nil { try refreshPlainSeriesWidth() }
        tracksColumnShipouts = two
        if two { assign(.control("if@firstcolumn"), .alias(.control("iftrue")), global: true) }
        if let heading {
            // The kernel collects the optional argument in a full-width
            // inner vertical box before either body column is contributed.
            emit(.beginColumnHeading(point))
            let open = ["begingroup", "hsize", "textwidth", "@parboxrestore", "col@number", "@ne", "relax"]
            try push(open.map(controlToken) + heading + ["par", "endgroup", "baren@endcolumnheading"].map(controlToken))
        }
    }

    private func checkColumnClearpageMeaning() throws {
        let clear = controlToken("clearpage")
        guard try hasKernelMeaning(clear, named: "clearpage") else {
            throw fail("A redefined clearpage inside native column or double-page switching is unsupported")
        }
        for name in ["baren@clearpage", "newpage"] {
            let token = controlToken(name)
            guard isDefined(token.symbol), sameMeaning(getMeaning(token), nil,
                leftSymbol: token.symbol, rightSymbol: token.symbol) else {
                throw fail("A redefined " + name + " inside native column or double-page switching is unsupported")
            }
        }
    }
}
