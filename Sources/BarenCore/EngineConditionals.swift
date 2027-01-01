// LaTeX-derived definitions are adapted for Baren and remain under LPPL-1.3c-or-later.
// See Notices/LaTeX-command-format.md for original sources, changes, and maintenance.
// The document profile supplies the small set of format definitions used by
// class option handlers. Build them once with the same primitive evaluator as
// document source. Each subsequent job gets its own copy-on-write dictionaries.
extension EngineJob {
    private struct KernelDefinitions {
        let state: TeXState
        let textTables: [TeXSymbol: TeXMeaning]
        let japaneseOverrides: [TeXSymbol: TeXMeaning]
        let mathAlphabets: MathFontState.Alphabets
        let preambleOnly: [TeXSymbol]
        let hooks: HookRegistry
        let fontDeclarations: NFSSFontDeclarations
    }

    // pLaTeX's plcore.dtx adds a real box after the forced break. An
    // explicit skip on the next line then follows that box, not the break.
    static let japaneseBreakContinuation = ["null", "ignorespaces"]

    private static let kernelConditionals: Result<KernelDefinitions, Error> = Result {
        try JobDeadline.initializeShared { try makeKernelDefinitions(unicodeInput: false) }
    }
    private static let xeKernelConditionals: Result<KernelDefinitions, Error> = Result {
        try JobDeadline.initializeShared { try makeKernelDefinitions(unicodeInput: true) }
    }
    private var selectedKernel: Result<KernelDefinitions, Error> {
        if usesXeTokens || experimentalLuaChunk != nil || state.categories.readsLuaScalars {
            return Self.xeKernelConditionals
        }
        return Self.kernelConditionals
    }

    // Drain one source, including its expansions, before starting the next.
    // Each fragment keeps its own file identity and initial line number.
    private func readFormatFragment(_ reader: TeXReader) throws {
        guard frames.isEmpty else { throw BarenError("Pending input before format fragment") }
        frames.append(TeXFrame(reader, restoreAt: nil))
        while let token = try raw() {
            if try !expandOne(token) { try execute(token) }
        }
        guard frames.isEmpty else { throw BarenError("Incomplete format fragment") }
    }

    private static func makeKernelDefinitions(unicodeInput: Bool) throws -> KernelDefinitions {
        let kernel = EngineJob(project: try ProjectInputs(files: [:]))
        kernel.state.categories["@"] = 11
        for source in coreFormatSources(unicodeInput: unicodeInput) { try kernel.readFormatFragment(source) }
        kernel.installFormatRegistersAndSymbols()
        try kernel.readSupplementaryFormat()
        try kernel.initializeMathVersions()
        for name in ["[", "[ "] {
            let symbol = TeXSymbol.control(name)
            guard case .macro(var opener)? = kernel.state.definitions[symbol] else {
                throw BarenError("Missing display opener: " + name)
            }
            opener.kernelDisplayOpener = name == "[" ? .command : .implementation
            kernel.state.definitions[symbol] = .macro(opener)
        }
        // ifthen saves these as local copies of ref and pageref. Only an
        // actual expansion needs to participate in auxiliary convergence.
        for name in ["@kernel@ref@exp", "@kernel@pageref@exp"] {
            let symbol = TeXSymbol.control(name)
            guard case .macro(var reader)? = kernel.state.definitions[symbol] else {
                throw BarenError("Missing expandable reference reader: " + name)
            }
            reader.readsReferenceRecord = true
            kernel.state.definitions[symbol] = .macro(reader)
        }

        // Keep one common snapshot. The class and Japanese fragments run in
        // order on the same temporary job, each exporting only its own names.
        var base = kernel.state
        let hooks = kernel.hookRegistry
        let textTables = try kernel.readClassTextTables(after: base)
        let japanese = try kernel.readJapaneseOverrides(from: base)

        // Only enable the native shortcut after reading the format. Its
        // binding checks need the finished kernel snapshot.
        let error = TeXSymbol.control("@latex@error")
        guard case .macro(var report)? = base.definitions[error] else {
            throw BarenError("Missing LaTeX error handler")
        }
        report.usesKernelErrorHandler = true
        base.definitions[error] = .macro(report)
        return KernelDefinitions(state: base, textTables: textTables,
                                 japaneseOverrides: japanese,
                                 mathAlphabets: kernel.mathFonts.alphabets,
                                 preambleOnly: kernel.preambleOnly,
                                 hooks: hooks,
                                 fontDeclarations: kernel.fontDeclarations)
    }

    private static func coreFormatSources(unicodeInput: Bool) -> [TeXReader] {
        let definitions = ##"""
        \let\@typeset@protect\relax\def\set@typeset@protect{\let\protect\@typeset@protect}
        \let\protect\relax
        \def\@unexpandable@protect{\noexpand\protect\noexpand}
        \def\restore@protect{\let\protect\@@protect}
        \def\protected@edef{\let\@@protect\protect\let\protect\@unexpandable@protect\afterassignment\restore@protect\edef}
        \def\protected@xdef{\let\@@protect\protect\let\protect\@unexpandable@protect\afterassignment\restore@protect\xdef}
        \def\x@protect#1{\ifx\protect\@typeset@protect\else\@x@protect#1\fi}
        \def\@x@protect#1\fi#2#3{\fi\protect#1}
        \def\@namedef#1{\expandafter\def\csname#1\endcsname}
        \def\@nameuse#1{\csname#1\endcsname}
        \def\@settopoint#1{\divide#1\p@\multiply#1\p@}
        \countdef\@tempcnta=131 \countdef\@tempcntb=132
        \def\baren@allocate#1#2#3#4{%
          \global\advance\count#1 by 1 %
          \ifnum#1<13 \ifnum\count#1=\count20 \global\count#1=#3 \fi\fi
          \ifnum\count#1<32767 \else\errmessage{Register allocation limit exceeded}\fi
          \allocationnumber=\count#1\relax
          \global#2#4=\allocationnumber\relax}
        \def\newcount{\baren@allocate{10}\countdef{266}}
        \def\newdimen{\baren@allocate{11}\dimendef{256}}
        \def\newskip{\baren@allocate{12}\skipdef{256}}
        \def\newtoks{\baren@allocate{15}\toksdef{0}}
        \count16=1 \count17=2
        \def\baren@newstream#1#2{\global\advance\count#1 by 1 \ifnum\count#1<16 \else\errmessage{No more file streams}\fi
          \allocationnumber=\count#1\relax\global\chardef#2=\allocationnumber\relax}
        \def\newread{\baren@newstream{16}}\def\newwrite{\baren@newstream{17}}
        \countdef\count@=255
        \countdef\m@ne=22 \m@ne=-1
        \def\@empty{}\let\empty\@empty
        \let\MessageBreak\relax
        \def\on@line{ on input line \the\inputlineno}
        \def\@spaces{\space\space\space\space}
        \chardef\@unused=0
        \def\set@display@protect{\let\protect\string}
        \protected\long\def\typeout#1{\begingroup
          \set@display@protect\def\par{^^J^^J}%
          \immediate\write\@unused{#1}\endgroup}
        \DeclareRobustCommand\GenericInfo[2]{\begingroup
          \def\MessageBreak{^^J#1}\set@display@protect
          \immediate\write\m@ne{#2\on@line.}\endgroup}
        \DeclareRobustCommand\GenericWarning[2]{\begingroup
          \def\MessageBreak{^^J#1}\set@display@protect
          \immediate\write\@unused{^^J#2\on@line.^^J}\endgroup}
        \def\PackageWarning#1#2{\GenericWarning{(#1)\@spaces\@spaces\@spaces\@spaces}{Package #1 Warning: #2}}
        \def\PackageWarningNoLine#1#2{\PackageWarning{#1}{#2\@gobble}}
        \def\ClassWarning#1#2{\GenericWarning{(#1) \space\@spaces\@spaces\@spaces}{Class #1 Warning: #2}}
        \def\ClassWarningNoLine#1#2{\ClassWarning{#1}{#2\@gobble}}
        \def\@latex@warning#1{\GenericWarning{\space\space\space\@spaces\@spaces\@spaces}{LaTeX Warning: #1}}
        \def\@latex@warning@no@line#1{\@latex@warning{#1\@gobble}}
        \let\@warning\@latex@warning\let\@@warning\@latex@warning@no@line
        \def\PackageNote#1#2{\GenericWarning{(#1) \@spaces\@spaces\@spaces}{Package #1 Info: #2}}
        \def\PackageNoteNoLine#1#2{\PackageNote{#1}{#2\@gobble}}
        \def\ClassNote#1#2{\GenericWarning{(#1) \space\space\@spaces\@spaces}{Class #1 Info: #2}}
        \def\ClassNoteNoLine#1#2{\ClassNote{#1}{#2\@gobble}}
        \def\@latex@note#1{\GenericWarning{\@spaces\@spaces\@spaces}{LaTeX Info: #1}}
        \def\@latex@note@no@line#1{\@latex@note{#1\@gobble}}
        \def\PackageInfo#1#2{\GenericInfo{(#1) \@spaces\@spaces\@spaces}{Package #1 Info: #2}}
        \def\ClassInfo#1#2{\GenericInfo{(#1) \space\space\@spaces\@spaces}{Class #1 Info: #2}}
        \@namedef{OT1+cmr}{\hyphenchar\font45}\@namedef{OT1+cmss}{\hyphenchar\font45}
        \@namedef{OML+cmm}{\skewchar\font127}\@namedef{OMS+cmsy}{\skewchar\font48}
        \@namedef{OMX+cmex}{}
        \def\@currenvir{document}
        \def\@checkend#1{\def\reserved@a{#1}\ifx\reserved@a\@currenvir\else\@badend{#1}\fi}
        \def\@badend#1{\errmessage{Mismatched end environment: expected \@currenvir, got #1}}
        \def\@badmath{\errmessage{Bad math environment delimiter}}
        \DeclareRobustCommand\[{\ifmmode\@badmath\else$$\fi}
        \DeclareRobustCommand\]{\ifmmode$$\else\@badmath\fi\ignorespaces}
        \def\@thmcounter#1{\noexpand\arabic{#1}}
        \def\@thmcountersep{.}
        \def\newtheorem#1{\@ifnextchar[{\baren@sharedthm{#1}}{\baren@namedthm{#1}}}
        \def\baren@namedthm#1#2{\@ifnextchar[{\baren@parentthm{#1}{#2}}{\baren@plainthm{#1}{#2}}}
        \def\baren@plainthm#1#2{\expandafter\@ifdefinable\csname#1\endcsname{\newcounter{#1}\baren@thmenv{#1}{#1}{#2}}}
        \def\baren@parentthm#1#2[#3]{\expandafter\@ifdefinable\csname#1\endcsname{\newcounter{#1}[#3]
          \global\@namedef{the#1}{\csname the#3\endcsname.\arabic{#1}}\baren@thmenv{#1}{#1}{#2}}}
        \def\baren@sharedthm#1[#2]#3{\@ifundefined{c@#2}{\errmessage{Unknown shared theorem counter}}{
          \expandafter\@ifdefinable\csname#1\endcsname{\global\@namedef{the#1}{\csname the#2\endcsname}\baren@thmenv{#1}{#2}{#3}}}}
        \def\baren@thmenv#1#2#3{\global\@namedef{#1}{\@thm{#2}{#3}}\global\@namedef{end#1}{\@endtheorem}}
        \def\@thm#1#2{\@kernel@refstepcounter{#1}\@ifnextchar[{\@ythm{#1}{#2}}{\@xthm{#1}{#2}}}
        \def\@xthm#1#2{\@begintheorem{#2}{\csname the#1\endcsname}\ignorespaces}
        \def\@ythm#1#2[#3]{\@opargbegintheorem{#2}{\csname the#1\endcsname}{#3}\ignorespaces}
        \def\@begintheorem#1#2{\trivlist\item[\MakeLinkTarget{\@currentcounter}\hskip\labelsep{\bfseries#1\ #2}]\itshape}
        \def\@opargbegintheorem#1#2#3{\trivlist\item[\MakeLinkTarget{\@currentcounter}\hskip\labelsep{\bfseries#1\ #2\ (#3)}]\itshape}
        \def\@endtheorem{\endtrivlist}
        \protected\def\vert{\delimiter"026A30C }\protected\def\Vert{\delimiter"026B30D }
        \DeclareRobustCommand\;{\tmspace+\thickmuskip{.2777em}}
        \toksdef\everymath=13 \toksdef\everydisplay=14 \toksdef\everypar=12
        \chardef\thr@@=3 \countdef\@enumdepth=148 \countdef\@itemdepth=153 \countdef\@listdepth=143
        \def\enumerate{\ifnum\@enumdepth>\thr@@\@toodeep\else\advance\@enumdepth\@ne
          \edef\@enumctr{enum\romannumeral\the\@enumdepth}\expandafter\list\csname label\@enumctr\endcsname
          {\usecounter\@enumctr\def\makelabel##1{\hss\llap{##1}}}\fi}
        \def\itemize{\ifnum\@itemdepth>\thr@@\@toodeep\else\advance\@itemdepth\@ne
          \edef\@itemitem{labelitem\romannumeral\the\@itemdepth}\expandafter\list\csname\@itemitem\endcsname
          {\def\makelabel##1{\hss\llap{##1}}}\fi}
        \def\endlist{\global\advance\@listdepth\m@ne\endtrivlist}
        \let\endenumerate\endlist\let\enditemize\endlist
        \toksdef\every@math@size=16
        \long\def\addto@hook#1#2{#1\expandafter{\the#1#2}}
        \def\@ifl@aded#1#2{\expandafter\ifx\csname ver@#2.#1\endcsname\relax
          \expandafter\@secondoftwo\else\expandafter\@firstoftwo\fi}
        \def\@ifpackageloaded{\@ifl@aded{sty}}\let\IfPackageLoadedTF\@ifpackageloaded
        \def\@ifclassloaded{\@ifl@aded{cls}}\let\IfClassLoadedTF\@ifclassloaded
        \def\newbox#1{\global\advance\count14 1 \ifnum\count14=\insc@unt\global\count14=256 \fi
          \ifnum\count14<\float@count\else\errmessage{Box allocation limit exceeded}\fi
          \allocationnumber=\count14\relax
          \ifnum\allocationnumber<256 \global\chardef#1=\allocationnumber
          \else\global\mathchardef#1=\allocationnumber\fi\relax}
        \def\cf@encoding{}
        \def\rmdefault{cmr}\def\sfdefault{cmss}\def\ttdefault{cmtt}
        \def\@nomath#1{\relax\ifmmode\@font@warning{Command \noexpand#1invalid in math mode}\fi}
        \def\@font@warning#1{\typeout{LaTeX Font Warning: #1}}
        \def\encodingdefault{OT1}\def\familydefault{\rmdefault}\def\seriesdefault{m}\def\shapedefault{n}
        \def\mddefault{m}
        \def\f@encoding{OT1}\def\f@family{cmr}\def\f@series{m}\def\f@shape{n}
        \def\space{ }\def\lq{`}\def\rq{'}
        \def\@reinserts{\ifvoid\footins\else\insert\footins{\unvbox\footins}\fi
          \ifvbox\@kludgeins\insert\@kludgeins{\unvbox\@kludgeins}\fi}
        \chardef\@kludgeins=200 \count14=51 \mathchardef\float@count=32767
        \def\newinsert#1{\@tempswafalse\global\advance\insc@unt -1 %
          \ifnum\count10<\insc@unt\ifnum\count11<\insc@unt\ifnum\count12<\insc@unt\ifnum\count14<\insc@unt
            \@tempswatrue\fi\fi\fi\fi
          \if@tempswa\allocationnumber\insc@unt
          \else\global\advance\insc@unt 1 \baren@insertfloat\fi
          \global\chardef#1\allocationnumber}
        \def\baren@insertfloat{\count@=\numexpr\float@count-1\relax
          \ifnum\count@<266 \errmessage{No room for a new insertion}\fi
          \global\mathchardef\float@count=\count@
          \global\expandafter\mathchardef\csname bx@\the\count@\endcsname=\count@
          \edef\baren@tail{\noexpand\@elt\expandafter\noexpand\csname bx@\the\count@\endcsname}
          \expandafter\baren@takefloat\@freelist\@nil}
        \def\baren@takefloat\@elt#1#2\@nil{\allocationnumber=#1\relax
          \ifnum\allocationnumber>254 \errmessage{No room for a new insertion}\fi
          \gdef\@freelist{#2}\expandafter\g@addto@macro\expandafter\@freelist\expandafter{\baren@tail}}
        \long\def\@ifnextchar#1#2#3{\let\reserved@d=#1\def\reserved@a{#2}\def\reserved@b{#3}\futurelet\@let@token\@ifnch}
        \let\kernel@ifnextchar\@ifnextchar
        \def\@ifnch{\ifx\@let@token\@sptoken\let\reserved@c\@xifnch\else
          \ifx\@let@token\reserved@d\let\reserved@c\reserved@a\else\let\reserved@c\reserved@b\fi\fi\reserved@c}
        \def\baren@spacehelpers#1{\let\@sptoken= #1\def\@xifnch#1{\futurelet\@let@token\@ifnch}}
        \baren@spacehelpers{ }
        \def\@ifstar#1{\@ifnextchar *{\@firstoftwo{#1}}}
        \long\def\@dblarg#1{\kernel@ifnextchar[{#1}{\@xdblarg{#1}}}
        \long\def\@xdblarg#1#2{#1[{#2}]{#2}}
        \long\def\@testopt#1#2{\kernel@ifnextchar[{#1}{#1[{#2}]}}
        \def\@protected@testopt#1{\ifx\protect\@typeset@protect\expandafter\@testopt\else\@x@protect#1\fi}
        \DeclareRobustCommand\title[1]{\gdef\@title{#1}}
        \DeclareRobustCommand*\author[1]{\gdef\@author{#1}}
        \DeclareRobustCommand*\date[1]{\gdef\@date{#1}}
        \DeclareRobustCommand\thanks[1]{\footnotemark\protected@xdef\@thanks{\@thanks\protect\footnotetext[\the\c@footnote]{#1}}}
        \DeclareRobustCommand\and{\end{tabular}\hskip 1em \@plus.17fil\begin{tabular}[t]{c}}
        \def\@date{\today}
        \def\@title{\@latex@error{No \noexpand\title given}\@ehc}
        \def\@author{\@latex@warning@no@line{No \noexpand\author given}}
        \let\@thanks\@empty
        \long\def\g@addto@macro#1#2{\begingroup\toks@\expandafter{#1#2}\xdef#1{\the\toks@}\endgroup}
        \def\AtEndOfPackage{\baren@checkpreamble\expandafter\g@addto@macro\csname\@currname.\@currext-h@@k\endcsname}
        \let\AtEndOfClass\AtEndOfPackage
        \def\@plus{plus}\def\@minus{minus}
        \def\slash{/\penalty\exhyphenpenalty}
        \MakeRobust\slash
        \def\vline{\vrule \@width \arrayrulewidth}
        % Last allocated skip and token registers in the pinned LaTeX format.
        \count10=195 \countdef\insc@unt=20 \insc@unt=200
        \def\cl@@ckpt{\@elt{page}\@elt{equation}\@elt{enumi}\@elt{enumii}\@elt{enumiii}\@elt{enumiv}\@elt{footnote}\@elt{mpfootnote}}
        \def\stepcounter#1{\addtocounter{#1}{1}\begingroup\let\@elt\@stpelt\csname cl@#1\endcsname\endgroup}
        \def\baren@undefinedref{\G@refundefinedtrue\leavevmode\hbox{\reset@font\bfseries ??}}
        \def\@currentlabel{}\def\@currentlabelname{}\def\@currentHref{}\def\@kernel@reserved@label@data{}
        \chardef\@mainaux=1 \chardef\@partaux=2 \let\@auxout\@mainaux
        \long\def\protected@write#1#2#3{\begingroup\let\thepage\relax#2\let\protect\@unexpandable@protect\edef\reserved@a{\write#1{#3}}\reserved@a\endgroup\if@nobreak\ifvmode\nobreak\fi\fi}
        \protected\def\protected@file@percent{}
        \def\contentsline#1#2#3#4{\gdef\@contentsline@destination{#4}\csname l@#1\endcsname{#2}{#3}}
        \protected\def\addvspace#1{\ifhmode\par\fi\if@minipage\else
          \ifdim\lastskip=0pt \vskip#1\relax\else\baren@coalescevspace{#1}\fi\fi}
        \def\hb@xt@{\hbox to}
        \let\normalcolor\relax
        \def\@dottedtocline#1#2#3#4#5{%
          \ifnum#1>\c@tocdepth\else
            \vskip0pt plus.2pt
            {\leftskip#2\relax\rightskip\@tocrmarg\parfillskip-\rightskip
             \parindent#2\relax\@afterindenttrue\interlinepenalty10000\relax
             \leavevmode\@tempdima#3\relax\advance\leftskip\@tempdima
             \null\nobreak\hskip-\leftskip{#4}\nobreak
             \leaders\hbox{\baren@tocmkern{\@dotsep}.\baren@tocmkern{\@dotsep}}\hfill
             \nobreak\hb@xt@\@pnumwidth{\hfil\normalfont\normalcolor#5\kern-1pt\kern1pt}\par}%
          \fi}
        \protected\def\numberline#1{\hb@xt@\@tempdima{#1\hfil}}
        \def\@currentcounter{}
        \def\@stpelt#1{\setcounter{#1}{-1}\stepcounter{#1}}
        \count10=195 \count11=140 \count20=200 \chardef\footins=253 \count\footins=1000 \dimen\footins=8in \skip\footins=\bigskipamount \count12=48 \count15=16 \countdef\allocationnumber=21
        \splittopskip=10pt
        \dimendef\dimen@=0 \dimendef\dimen@i=1 \dimendef\dimen@ii=2
        \toksdef\toks@=0
        \skipdef\skip@=0
        \def\f@size{10}\def\f@baselineskip{13.0pt}
        \def\f@linespread{1}\def\baselinestretch{1}
        \def\@vpt{5}\def\@vipt{6}\def\@viipt{7}\def\@viiipt{8}\def\@ixpt{9}
        \def\@xpt{10}\def\@xipt{10.95}\def\@xiipt{12}\def\@xivpt{14.4}
        \def\@xviipt{17.28}\def\@xxpt{20.74}\def\@xxvpt{24.88}
        \def\@setfontsize#1#2#3{\ifx\protect\@typeset@protect\let\@currsize#1\fi
          \fontsize{#2}{#3}\selectfont}
        \def\linespread#1{\baren@fontrequest{#1}{\f@size}{\f@baselineskip}}
        \long\def\@firstofone#1{#1}
        \let\@iden\@firstofone
        \long\def\@firstoftwo#1#2{#1}
        \long\def\@secondoftwo#1#2{#2}
        % ltmeta.dtx: both tests select the false branch before activation.
        % An explicit DocumentMetadata request still diagnoses.
        \let\IfPDFManagementActiveTF\@secondoftwo
        \let\IfDocumentMetadataTF\@secondoftwo
        \long\def\@gobble#1{}
        \def\filename@parse#1{\let\filename@area\@empty\expandafter\baren@filepath#1/\\}
        \def\baren@filepath#1/#2\\{%
          \ifx\\#2\\%
            \def\reserved@a{\baren@filesimple#1.\\}%
          \else
            \edef\filename@area{\filename@area#1/}%
            \def\reserved@a{\baren@filepath#2\\}%
          \fi\reserved@a}
        \def\baren@filesimple#1.#2\\{%
          \ifx\\#2\\\let\filename@ext\relax\edef\filename@base{#1}%
          \else\baren@filedots{#1}#2\\\fi}
        \def\baren@filedots#1#2.#3\\{%
          \ifx\\#3\\\def\filename@ext{#2}\edef\filename@base{#1}%
          \else\baren@filedots{#1.#2}#3\\\fi}
        \let\@filelist\@gobble
        \def\@addtofilelist#1{\xdef\@filelist{\@filelist,#1}}
        \def\IncludeInRelease#1{%
          \if@includeinrelease\errmessage{Mis-matched IncludeInRelease}\fi
          \@ifnextchar[{\baren@releasedate}{\baren@releasedate[#1]}}
        \def\baren@releasedate[#1]#2#3{%
          \expandafter\ifx\csname\string#2+\@currname+IIR\endcsname\relax
            \expandafter\@firstoftwo\else\expandafter\@secondoftwo\fi
          {\@ifl@t@r\fmtversion{#1}{\@includeinreleasetrue
             \expandafter\let\csname\string#2+\@currname+IIR\endcsname\@empty
           }{\baren@skiprelease}}{\baren@skiprelease}}
        \long\def\baren@skiprelease#1\EndIncludeInRelease{%
          \baren@checkrelease#1\IncludeInRelease\baren@endtag\@nil}
        \long\def\baren@checkrelease#1\IncludeInRelease#2#3\@nil{%
          \ifx\baren@endtag#2\else\errmessage{Nested skipped IncludeInRelease}\fi}
        \def\EndIncludeInRelease{\if@includeinrelease\@includeinreleasefalse
          \else\errmessage{Mis-matched EndIncludeInRelease}\fi}
        \long\def\@gobbletwo#1#2{}
        \def\ps@empty{\let\@mkboth\@gobbletwo\let\@oddhead\@empty\let\@oddfoot\@empty
          \let\@evenhead\@empty\let\@evenfoot\@empty}
        \def\ps@plain{\let\@mkboth\@gobbletwo\let\@oddhead\@empty
          \def\@oddfoot{\reset@font\hfil\thepage\hfil}\let\@evenhead\@empty\let\@evenfoot\@oddfoot}
        \def\newif#1{\count@=\escapechar\escapechar=-1 %
          \let#1\iffalse
          \expandafter\def\csname\expandafter\@gobbletwo\string#1true\endcsname{\let#1\iftrue}%
          \expandafter\def\csname\expandafter\@gobbletwo\string#1false\endcsname{\let#1\iffalse}%
          \escapechar=\count@}
        \def\@ifundefined#1{\ifcsname#1\endcsname
          \expandafter\@firstoftwo\else\expandafter\@secondoftwo\fi
          {\expandafter\ifx\csname#1\endcsname\relax
           \expandafter\@firstoftwo\else\expandafter\@secondoftwo\fi}%
          {\@firstoftwo}}
        \newif\if@compatibility
        \newif\if@twoside
        \let\@classoptionslist\relax
        \def\@ptionlist#1{\@ifundefined{opt@#1}\@empty{\csname opt@#1\endcsname}}
        \def\wlog{\immediate\write\m@ne}
        \newif\if@includeinrelease
        \newif\if@reversemargin
        \newif\if@mparswitch
        \newif\if@twocolumn
        \newif\if@firstcolumn \@firstcolumntrue
        \newif\if@fcolmade
        \newif\if@tempswa
        \newif\if@filesw \@fileswtrue
        """##
        let leaderFills = #"""
        \def\dotfill{\leavevmode\cleaders\hbox to.44em{\hss.\hss}\hfill\kern\z@}
        \def\hrulefill{\leavevmode\leaders\hrule\hfill\kern\z@}
        \MakeRobust\dotfill
        \MakeRobust\hrulefill
        """#
        let shipout = #"""
        \chardef\ShipoutBox=44
        \def\@expl@@@shipout@add@firstpage@material@@Nn#1#2{\AddToHook{shipout/firstpage}{#2}}
        """#
        let textFamilies = #"""
        \DeclareRobustCommand\textrm[1]{\baren@textfont{\rmfamily}{#1}}
        \DeclareRobustCommand\textsf[1]{\baren@textfont{\sffamily}{#1}}
        \DeclareRobustCommand\texttt[1]{\baren@textfont{\ttfamily}{#1}}
        \DeclareRobustCommand\dag{\ifmmode{\dagger}\else\textdagger\fi}
        \DeclareRobustCommand\ddag{\ifmmode{\ddagger}\else\textdaggerdbl\fi}
        """#
        // The skip must be inspected before the penalty becomes the last
        // node. In particular, zero-width stretch (hfil) is removed.
        let lineBreaks = #"""
        \DeclareRobustCommand\linebreak{\@testopt{\@no@lnbk-}4}
        \DeclareRobustCommand\nolinebreak{\@testopt\@no@lnbk4}
        \def\@no@lnbk#1[#2]{%
          \ifvmode\@nolnerr\else
            \@tempskipa\lastskip\unskip
            \penalty#1\@getpen{#2}%
            \ifdim\@tempskipa>\z@\hskip\@tempskipa\ignorespaces\fi
          \fi}
        \def\@getpen#1{\ifcase#1 \z@\or\@lowpenalty\or\@medpenalty\or\@highpenalty\else\@M\fi}
        \def\@nolnerr{\@latex@error{There's no line here to end}\@eha}
        \def\enskip{\hskip.5em\relax}\def\stretch#1{\z@ \@plus #1fill\relax}
        \def\@xnewline{\@ifnextchar[\@newline{\@gnewline\relax}}
        \def\@newline[#1]{\let\reserved@e\vadjust\@gnewline{\@vspace@calcify{#1}}}
        \def\@gnewline#1{\ifvmode\@nolnerr\else
          \unskip\reserved@e{\reserved@f#1}\nobreak\hfil\break\fi}
        """#
        // Templates use token-list replacement during format initialization.
        // Load its prerequisites before the first declaration, in a separate
        // source so the rest of the kernel keeps its saved line numbers.
        let classes = EngineJob.standardClassDefinitions
        let prelude = definitions + "\n" + classes.beforeTemplates
        let listSupport = [
            EngineJob.explAlignmentGroupDefinitions, EngineJob.explTokenListEqualityDefinitions,
            EngineJob.explPredicateDefinitions, EngineJob.explTokenListReplacementDefinitions,
        ].joined(separator: "\n")
        let formatDefinitions = [classes.fromTemplates,
            EngineJob.runningMarkDefinitions, EngineJob.formatMathDefinitions,
            EngineJob.fixedFontDefinitions, EngineJob.indexDefinitions,
            EngineJob.bibliographyDefinitions, EngineJob.includeDefinitions,
            EngineJob.stockVerbatimDefinitions, EngineJob.fileContentsDefinitions,
            unicodeInput ? "" : EngineJob.utf8InputDefinitions, EngineJob.languageAllocationDefinitions,
            EngineJob.referenceRecordKernel, EngineJob.standardOutputStateDefinitions,
            EngineJob.packageCommandDefinitions,
            EngineJob.kernelLinkTargetDefinitions,
            EngineJob.bodySeriesDefaultDefinitions, EngineJob.bodyFontExtractionDefinitions,
            // Append new definitions so existing source maps keep their line numbers.
            EngineJob.displayLinesDefinitions, EngineJob.deferredFloatPageDefinitions,
            EngineJob.addPenaltyDefinitions, EngineJob.marginFloatDefinitions,
            leaderFills, shipout, textFamilies, lineBreaks, EngineJob.explBoxDefinitions,
            EngineJob.explTokenListMappingDefinitions, EngineJob.explSequenceListDefinitions,
            EngineJob.explTokenLookaheadDefinitions, EngineJob.sectionCompositorDefinitions,
            EngineJob.savedSetRefDefinitions, EngineJob.mathScriptAliasDefinitions,
            EngineJob.legacySizeDefinitions, EngineJob.floatNoBreakDefinitions,
            EngineJob.explFileIDDefinitions, EngineJob.explMessageRedirectDefinitions,
            EngineJob.explStringConversionDefinitions, EngineJob.explMacroSpecDefinitions,
            EngineJob.commandCopyDefinitions, EngineJob.contentsWriterDefinitions,
            EngineJob.minipageFootnoteDefinitions, EngineJob.nextFloatColumnDefinitions,
            // Adapted from the LaTeX kernel and OMS encoding (LPPL 1.3c+).
            // Use the ordinary alignment engine so the label observes the
            // alignment's local glue and its callbacks run in row order.
            #"""
            \def\oalign#1{\leavevmode\vtop{\baselineskip\z@skip\lineskip.25ex%
              \ialign{##\crcr#1\crcr}}}
            \def\ooalign{\lineskiplimit-\maxdimen\oalign}
            \DeclareTextCommand{\textcircled}{OMS}[1]{\hmode@bgroup
              \ooalign{\hfil\raise.07ex\hbox{\upshape#1}\hfil\crcr\char13 }\egroup}
            """#,
            EngineJob.japaneseSeriesDefinitions,
            EngineJob.filenameDefinitions, EngineJob.explTokenListItemDefinitions,
            EngineJob.pickupFontDefinitions, EngineJob.floatSuppressionDefinitions, EngineJob.floatOpenerDefinitions,
            EngineJob.plainSpaceAdjustment, EngineJob.deferredHereFloatDefinitions,
            EngineJob.loadedVersionDefinition,
            Self.pageEnlargementDefinitions,
            // Keep earlier kernel source locations stable in diagnostics and runs.
            EngineJob.preloadedSansDefinitions, EngineJob.bodyFamilyDefinitions,
            EngineJob.shipoutCountDefinitions,
            EngineJob.explStringCaseDefinitions,
            EngineJob.explUnbracedValues,
            EngineJob.explStringUseDefinitions,
            EngineJob.expandableReferenceDefinitions,
            EngineJob.rawParagraphDefinitions,
            EngineJob.lrBoxDefinitions,
            EngineJob.smallCapsMergeDefinitions,
            EngineJob.symbolFallbackDefinitions,
            EngineJob.documentClassHookDefinition,
            #"\def\fmtname{LaTeX2e}"#,
            EngineJob.explBoxMovementDefinitions,
            EngineJob.alphabeticCounterDefinitions,
            EngineJob.finalReferenceComparison,
        ].joined(separator: "\n")
        let templateLine = prelude.utf8.reduce(2) { $1 == 10 ? $0 + 1 : $0 }
        return [
            TeXReader(file: "<Baren kernel>", text: prelude),
            TeXReader(file: "<Baren expl3 list support>", text: listSupport),
            TeXReader(file: "<Baren kernel>", text: formatDefinitions, firstLine: templateLine),
            TeXReader(file: "<Baren vertical space>", text: EngineJob.verticalSpaceDefinitions),
            TeXReader(file: "<Baren command definitions>", text: EngineJob.commandDefinitionContinuations),
            // Keep existing kernel token locations stable in diagnostics.
            // A saved robust handler reports the message without prompting
            // for interactive help. Its replacements receive all four arguments.
            TeXReader(file: "<Baren LaTeX errors>", text: #"""
                \DeclareRobustCommand\GenericError[4]{\begingroup
                  \def\MessageBreak{^^J#1}\set@display@protect
                  \errmessage{#2}\endgroup}
                \gdef\@latex@error#1#2{%
                  \GenericError{\space\space\space\@spaces\@spaces\@spaces}%
                    {LaTeX Error: #1}%
                    {See the LaTeX manual or LaTeX Companion for explanation.}{#2}}
                """#),
        ]
    }

    // ltoutput.dtx. Append after the other format sources so their
    // saved token locations stay stable when the command is added.
    private static let pageEnlargementDefinitions = #"""
        \count\@kludgeins=1000 \dimen\@kludgeins=1073741823sp
        \def\enlargethispage{\@ifstar{\@enlargepage{\hbox{\kern\p@}}}{\@enlargepage\@empty}}
        \def\@enlargepage#1#2{%
          \@tempskipa#2\relax
          \ifdim\@tempskipa>.5\maxdimen
            \errmessage{Suggested extra height dangerously large}%
          \else\ifdim\vsize<.5\maxdimen
            \@bsphack\insert\@kludgeins{#1\vskip-\@tempskipa}\@esphack
          \else\errmessage{Page height already too large}\fi\fi}
        """#

    private func installFormatRegistersAndSymbols() {
        for name in ["tex_par:D", "para_raw_end:", "RawParEnd"] {
            assign(.control(name), .alias(.control("par")), global: true)
        }
        assign(.control("para_end:"), meaningForLet(controlToken("par")), global: true)
        var floatList: [TeXToken] = []
        for index in 0..<52 {
            let letter = String(Unicode.Scalar(65 + index % 26)!)
            let token = controlToken("bx@" + String(repeating: letter, count: index < 26 ? 1 : 2))
            assign(token.symbol, .characterConstant(252 - index), global: true)
            floatList += [controlToken("@elt"), token]
        }
        setTokenMacro("@freelist", floatList)
        setTokenMacro("c_novalue_tl", noValueTokens())
        setTokenMacro("@backslashchar", symbolList("\\", point))
        setTokenMacro("@charlb", symbolList("{", point))
        setTokenMacro("@charrb", symbolList("}", point))
        setTokenMacro("@percentchar", symbolList("%", point))
        for name in EncodedTextSymbol.commandNames {
            assign(.control("baren@stock@OT1\\" + name), .alias(.control(name)), global: true)
            // A package can install a PDF-string encoding dispatcher.
            // Keep the original TS1 default for other encodings, while
            // allowing a declared T1 symbol or a new default to win.
            if let symbol = TextCompanion.named[name], PSNFSSCompanion.supportedSlots.contains(symbol.slot),
               availableForDefinition(.control("?\\" + name)) {
                assign(.control("?\\" + name), .alias(.control(name)), global: true)
            }
        }
    }

    private func readSupplementaryFormat() throws {
        // The format saves accent meanings after the encoding dispatch macros
        // exist. Earlier aliases would be undefined and poison output hooks.
        let cork = TeXReader(file: "<Baren T1 format>", text: CorkText.definitions + "\n" +
            #"\let\@acci\'\let\@accii\`\let\@acciii\="#)
        try readFormatFragment(cork)
        // Keep the old format reader and its generated postlude tokens at
        // their existing source points. This bounded extension has its own
        // source identity and is installed after those definitions exist.
        let bodyShapes = TeXReader(file: "<Baren body typewriter shapes>",
                                   text: EngineJob.bodyTypewriterShapeDefinitions)
        try readFormatFragment(bodyShapes)
        try readFormatFragment(TeXReader(file: "<Baren T1 typewriter>", text: EngineJob.t1TypewriterDefinitions))
        try readFormatFragment(TeXReader(file: "<Baren initial family series>", text: EngineJob.initialFamilySeries))
        // A separate fragment leaves the source map of the existing kernel intact.
        try readFormatFragment(TeXReader(file: "<Baren roman italic shapes>",
                                         text: EngineJob.preloadedRomanItalicDefinitions))
        // latex.ltx selects the empty style before any document class.
        // The initial meanings are observable through ifx and renewcommand.
        // Give the setup its own reader to preserve saved source positions.
        let initialStyle = TeXReader(file: "<Baren initial page style>", text: #"\ps@empty"#)
        try readFormatFragment(initialStyle)
        // Keep the earlier kernel, including its generated math definitions,
        // at the same positions in source maps.
        let symbols = TeXReader(file: "<Baren supplementary symbols>", text: EngineJob.supplementarySymbolDefinitions)
        try readFormatFragment(symbols)
        let coverage = TeXReader(file: "<Baren encoding subsets>", text: EngineJob.encodingSubsetDefinitions)
        try readFormatFragment(coverage)
        // Precompile the package hook once, with a separate source map.
        try readFormatFragment(TeXReader(file: "<Baren reference first aid>", text: EngineJob.referenceFirstAid))
        try readFormatFragment(TeXReader(file: "<Baren expl3 function definitions>",
                                         text: EngineJob.explNonLongFunctionDefinitions))
        try readFormatFragment(TeXReader(file: "<Baren expl3 character categories>",
                                         text: EngineJob.explCharacterCategoryDefinitions))
    }

    // Only the external pdfTeX class adapter installs these definitions.
    private func readClassTextTables(after base: TeXState) throws -> [TeXSymbol: TeXMeaning] {
        let tables = TeXReader(file: "<Baren text tables>", text: EngineJob.textTabularDefinitions)
        try readFormatFragment(tables)
        let additions = state.definitions.entries.lazy.filter { base.definitions[$0.key] == nil }
        let textTables = Dictionary(uniqueKeysWithValues: additions.map { ($0.key, $0.value) })
        let names = ["baren@endformattabular", "baren@formattabular", "endtabular*", "tabular*",
                     "extracolsep", "@tabular", "@tabarray", "@array", "cline", "@cline"]
        guard Set(textTables.keys) == Set(names.map(TeXSymbol.control)) else {
            throw BarenError("Overlapping or incomplete text table definitions")
        }
        return textTables
    }

    private func readJapaneseOverrides(from base: TeXState) throws -> [TeXSymbol: TeXMeaning] {
        // Derive both forms from the same kernel definition, keeping the
        // helpers as tokens so local redefinitions still take effect.
        guard case .macro(var newline)? = base.definitions[.control("@gnewline")],
              let closing = newline.body.last, closing.symbol == .control("fi") else {
            throw BarenError("Missing kernel newline conditional")
        }
        try newline.editBody(in: self) { tokens in
            let suffix = Self.japaneseBreakContinuation.map { TeXToken(symbol: .control($0), point: closing.point) }
            tokens.insert(contentsOf: suffix, at: tokens.count - 1)
        }
        try newline.validateDefinition(in: self)
        // Load pLaTeX's column builder outside the common format. Both the
        // installed definitions and native checks must see the same helpers.
        let columns = TeXReader(file: "<Baren Japanese columns>", text: EngineJob.japaneseMakeColumnDefinitions)
        try readFormatFragment(columns)
        var japanese: [TeXSymbol: TeXMeaning] = [.control("@gnewline"): .macro(newline)]
        for name in ["@makecol", "pltx@adjust@wd@outputbox"] {
            let symbol = TeXSymbol.control(name)
            guard case .macro(let macro)? = state.definitions[symbol] else {
                throw BarenError("Missing Japanese output definition: " + name)
            }
            japanese[symbol] = .macro(macro)
        }
        return japanese
    }

    // Character tokens enter a Unicode job as scalars. Installing the
    // octet decoders as well would give byte-range active characters a
    // meaning they do not have in this format. Add each format's active
    // characters and inter-character definitions to the common kernel.
    // The LaTeX allocator adapts ltalloc.dtx (see the LaTeX notices).
    private static let xeLaTeXInputDefinitions = #"""
    \def\newXeTeXintercharclass{%
      \e@alloc\XeTeXcharclass\chardef\xe@alloc@intercharclass\m@ne\e@alloc@intercharclass@top}
    """# + "\n" + unicodeLaTeXActiveCharacters
    private static let unicodeLaTeXActiveCharacters = #"""
    \begingroup\catcode0=13 \catcode95=11 \catcode58=11
    \global\long\def^^@{\msg_expandable_error:nn{kernel}{bad-exp-end-f}}\endgroup
    \begingroup\lccode126=12 \lowercase{\endgroup\def~{\par}}
    \begingroup\lccode126=95 \lowercase{\endgroup\def~{\_}}
    \begingroup\lccode126=173 \lowercase{\endgroup\def~{\-}}
    \begingroup\lccode63=126
    \lowercase{\endgroup\protected\def~{\ifincsname\expandafter?\else\expandafter\nobreakspace\fi}}
    """#
    // Han spacing and the class allocator follow public-domain xetex.ini
    // by Jonathan Kew, with allocation by Enrico Gregorio (2023-11-17).
    private static let xePlainInputDefinitions = #"""
    \def\xe@ch@ck#1#2#3{%
      \ifnum#1<#2\else\errmessage{No room for a new #3}\fi}
    \def\xe@alloc@#1#2#3#4#5{%
      \global\advance#1\@ne
      \xe@ch@ck#1#4#2%
      \allocationnumber#1%
      \global#3#5\allocationnumber
      \wlog{\string#5=\string#2\the\allocationnumber}}
    \def\newXeTeXintercharclass{%
      \xe@alloc@\xe@alloc@intercharclass\XeTeXcharclass\chardef\xe@charclass@boundary}
    \def\xtxHanGlue{\hskip0pt plus 0.1em\relax}
    \def\xtxHanSpace{\hskip0.2em plus 0.2em minus 0.1em\relax}
    \def\nobreak{\penalty\@M}
    \begingroup\lccode126=12 \lowercase{\endgroup\outer\def~{\par}}
    \begingroup\lccode126=26 \lowercase{\endgroup\def~{\not=}}
    \begingroup\lccode126=95
    \lowercase{\endgroup\def~{\leavevmode\kern.06em \vbox{\hrule width.3em}}}
    \def~{\penalty\@M\ }
    """#

    private static let initialFormat: Result<TeXState, Error> = Result {
        try initialFormatState(from: kernelConditionals.get().state)
    }
    // Share the Unicode LaTeX character definitions without loading the
    // pdfTeX octet decoders or XeTeX's class allocator and inter-token state.
    private static let luaInitialFormat: Result<TeXState, Error> = Result {
        try JobDeadline.initializeShared {
            let kernel = EngineJob(project: try ProjectInputs(files: [:]))
            kernel.state = try initialFormatState(from: xeKernelConditionals.get().state)
            kernel.state.categories["@"] = 11
            try kernel.readFormatFragment(TeXReader(file: "<Baren active characters>",
                                                    text: unicodeLaTeXActiveCharacters))
            kernel.state.categories.useXeDefaults(.latex)
            kernel.state.categories.readsLuaScalars = true
            kernel.state.spaceFactorCodes.unicodeDefaults = true
            kernel.state.paragraph.xeCharacterFormat = .latex
            kernel.state.definitions[.active("\r")] = .alias(.control("par"))
            return kernel.state
        }
    }
    private static let xeInitialFormat: Result<TeXState, Error> = Result {
        try JobDeadline.initializeShared { try initialXeState(.plain) }
    }
    private static let xeLaTeXInitialFormat: Result<TeXState, Error> = Result {
        try JobDeadline.initializeShared { try initialXeState(.latex) }
    }

    private static func initialXeState(_ format: XeCharacterFormat) throws -> TeXState {
        let kernel = EngineJob(project: try ProjectInputs(files: [:]))
        kernel.state = try initialFormatState(from: xeKernelConditionals.get().state)
        kernel.state.categories["@"] = 11
        let definitions = format == .latex ? xeLaTeXInputDefinitions : xePlainInputDefinitions
        try kernel.readFormatFragment(TeXReader(file: "<Baren active characters>", text: definitions))
        if format == .plain { kernel.installPlainInterTokens() }
        var state = kernel.state
        // The plain format reserves classes 1...3 for Han spacing.
        // Keep the allocator visible as a real count register so that
        // assignments, aliases and afterassignment can observe it.
        let counter = format.integerRegisters.characterClasses
        let top = format == .plain ? "xe@charclass@boundary" : "e@alloc@intercharclass@top"
        state.definitions[.control("xe@alloc@intercharclass")] = .countRegister(counter)
        state.counts[counter] = format == .plain ? 3 : 0
        state.definitions[.control(top)] = .characterConstant(XeCharacterRun.boundary)
        state.categories.useXeDefaults(format)
        state.definitions[.active("\r")] = .alias(.control("par"))
        if format == .plain { state.definitions[.active("\t")] = nil }
        state.spaceFactorCodes.unicodeDefaults = true
        state.paragraph.xeCharacterFormat = format
        installXePrimitiveNames(in: &state, format: format)
        return state
    }

    private static func initialFormatState(from kernel: TeXState) throws -> TeXState {
        var state = EngineJob.initialState
        state.definitions.fillMissing(from: kernel.definitions)
        state.tokenLists[outputRegister] = try formatOutputRoutine.get()
        state.counts.merge(kernel.counts) { current, _ in current }
        state.numberedDimensions.merge(kernel.numberedDimensions) { current, _ in current }
        state.glues[.numbered(253)] = kernel.glues[.numbered(253)]
        state.glues[.parameter("splittopskip")] = kernel.glues[.parameter("splittopskip")]
        // Preloaded glue constants carry values as well as register names.
        // Each job receives its own value-semantic copy of these registers.
        for (register, value) in kernel.glues {
            switch register {
            case .muNumbered:
                state.glues[register] = value
            case .numbered(let index) where (14...19).contains(index):
                state.glues[register] = value
            default:
                break
            }
        }
        return state
    }

    // Public format control sequences may themselves be redefined. Compare
    // with the installed format, not another mutable control sequence or the
    // primitive-only initialState, when a native implementation needs to know
    // which LaTeX protocol is currently selected. The static queries below
    // are for common LaTeX protocols and the byte decoder's own reference
    // handler. Use selectedKernel for a job's actual set of definitions.
    static func kernelControlMeaning(_ name: String) throws -> TeXMeaning? {
        try kernelConditionals.get().state.definitions[.control(name)]
    }

    // New dimensions follow the format's last dimen (count 11), skipping
    // the region allocated backwards for insertions from count 20.
    func isAllocatedOutputDimension(_ index: Int) throws -> Bool {
        let format = try selectedKernel.get().state
        guard let firstLimit = format.counts[11], Int64(index) > firstLimit,
              Int64(index) <= state.counts[11, default: 0], Self.formatDimensions[index] == nil else { return false }
        return index >= 256 || Int64(index) < state.counts[20, default: 0]
    }

    static let kernelCountRegisters: Result<Set<Int>, Error> = Result {
        Set(try kernelConditionals.get().state.definitions.entries.compactMap { _, meaning -> Int? in
            if case .countRegister(let index) = meaning { return index }
            return nil
        }).union([0])
    }

    func hasKernelMeaning(_ token: TeXToken, named name: String) throws -> Bool {
        let symbol = TeXSymbol.control(name)
        let kernel = try selectedKernel.get()
        let override = engineProfile.isJapanese ? kernel.japaneseOverrides[symbol] : nil
        guard let expected = override ?? kernel.state.definitions[symbol] else {
            throw fail("Missing kernel definition: " + name)
        }
        return sameMeaning(getMeaning(token), expected, leftSymbol: token.symbol, rightSymbol: symbol)
    }

    func installClassTextTables() throws {
        // A pre-class \csname lookup can leave an implicit \relax.
        // A caller's explicit definition (including \let to \relax) wins.
        for (symbol, meaning) in try selectedKernel.get().textTables {
            guard state.definitions[symbol] == nil || state.implicitlyCreatedControls.contains(symbol) else { continue }
            assign(symbol, meaning, global: true)
        }
    }

    func installKernelConditionals() throws {
        if let format = xeCharacterFormat {
            state = try (format == .latex ? Self.xeLaTeXInitialFormat : Self.xeInitialFormat).get()
            emit(.spaceFactorCodes(state.spaceFactorCodes))
            emit(.paragraphParameters(state.paragraph))
        } else if experimentalLuaChunk != nil {
            state = try Self.luaInitialFormat.get()
            emit(.spaceFactorCodes(state.spaceFactorCodes))
            emit(.paragraphParameters(state.paragraph))
        } else {
            state = try Self.initialFormat.get()
        }
        let kernel = try selectedKernel.get()
        if case .macro(let normal)? = state.definitions[.control("mv@normal")] {
            mathFonts.defaults = normal.mathVersionProgram
        }
        if engineProfile.isJapanese {
            for (symbol, meaning) in kernel.japaneseOverrides { assign(symbol, meaning, global: true) }
            assign(.control("e@mathgroup@top"), .characterConstant(256), global: true)
            installJapaneseOutputCounts()
        }
        installShipoutCounters()
        mathFonts.alphabets = kernel.mathAlphabets
        // The begin-document hook disables the registered control sequences,
        // while aliases saved earlier retain their original macro bodies.
        preambleOnly = kernel.preambleOnly
        // Preloaded NFSS declarations carry both their TeX meaning and the
        // physical selection metadata, with a separate copy for each job.
        hookRegistry = kernel.hooks
        hookRegistry.controlNames = controlNames
        fontDeclarations = kernel.fontDeclarations
        state.clock = EngineClock.start()
        state.pdfCreationTime = jobPDFTime
        state.categories.profile = engineProfile
        installExplEngineIdentity()
        if usesXeTokens {
            state.dimensions["pdfpagewidth"] = 0
            state.dimensions["pdfpageheight"] = 0
        } else if engineProfile.usesPDFTeXPrimitives {
            for (alias, original) in PDFTeXIntegerParameters.aliases {
                state.definitions[.control(alias)] = .alias(.control(original))
            }
            for name in PDFTeXMargins.names {
                state.dimensions[name] = 0
                state.definitions[.control("tex_" + name + ":D")] = .alias(.control(name))
            }
            // Absolute sheet dimensions set by the pinned TeX Live pdftexconfig.tex.
            state.dimensions["pdfpagewidth"] = EngineJob.pdfTeXFormatPaper.width
            state.dimensions["pdfpageheight"] = EngineJob.pdfTeXFormatPaper.height
        } else if engineProfile.isJapanese {
            // e-upTeX initializes these two independent driver dimensions to zero.
            state.dimensions["pdfpagewidth"] = 0
            state.dimensions["pdfpageheight"] = 0
        }
    }
}
