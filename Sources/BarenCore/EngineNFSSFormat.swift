// LaTeX-derived definitions are adapted for Baren and remain under LPPL-1.3c-or-later.
// See Notices/LaTeX-command-format.md for original sources, changes, and maintenance.
extension EngineJob {
    // The public pickup and definition stages of ltfssbas.dtx must be
    // ordinary macros. A package can inspect them with ifx, take let copies
    // or append a group around its own hook in separate assignments.
    static let pickupFontDefinitions = #"""
    \def\pickup@font{\expandafter\ifx\font@name\relax\define@newfont\fi}
    \def\define@newfont{%
      \begingroup
        \let\typeout\@font@info
        \escapechar\m@ne
        \expandafter\expandafter\expandafter
           \split@name\expandafter\string\font@name\@nil
        \try@load@fontshape
        \expandafter\ifx
           \csname\curr@fontshape\endcsname\relax
          \wrong@fontshape\else
          \extract@font\fi
      \endgroup}
    """#

    // The format enumerates encoding defaults in declaration order. Packages
    // can inspect or replace these macros before any physical font is loaded.
    // Capture the native loader's meaning before exposing an ordinary macro.
    // Expanding that macro once can then prepend/append package code without
    // capturing a self-reference to the newly defined public name. Saved let
    // aliases retain their meaning; implicit acquisition is a separate path.
    static let fontSubstitutionDefinitions = #"""
    \let\baren@fontshapeloader\try@load@fontshape
    \def\try@load@fontshape{\baren@fontshapeloader}
    \let\delayed@f@adjustment\@empty
    \def\maybe@load@fontshape{\begingroup\let\typeout\@font@info\try@load@fontshape\endgroup}
    \newif\if@forced@series
    \expandafter\def\csname series@m@bx\endcsname{{bx}{b}}
    \def\merge@font@series@without@substitution#1{%
      \expandafter\expandafter\expandafter\merge@font@series@without@substitution@
        \csname series@\f@series @#1\endcsname{#1}\@nil}
    \def\merge@font@series@without@substitution@#1#2#3\@nil{%
      \def\reserved@a{#3}%
      \ifx\reserved@a\@empty\set@target@series{#2}%
      \else\set@target@series{#1}\fi}
    \let\delayed@merge@font@series\merge@font@series@without@substitution
    \def\set@target@series#1{\edef\f@series{#1}%
      \series@maybe@drop@one@m\f@series\f@series}
    \def\series@maybe@drop@one@m#1{%
      \expandafter\series@maybe@drop@one@m@x\expandafter{#1}}
    \def\series@maybe@drop@one@m@x#1#2{%
      \def\in@@##1,#1,{}%
      \series@check@toks\expandafter{\in@@
        ,ulm,elm,lm,slm,mm,sbm,bm,ebm,ubm,muc,mec,mc,msc,msx,mx,mex,mux,{}{},#1,}%
      \edef\in@@{\the\series@check@toks}%
      \ifx\in@@\@empty\edef#2{#1}%
      \else\edef#2{\expandafter\series@drop@one@m #1m\series@drop@one@m}\fi}
    \toksdef\series@check@toks=15
    \def\series@drop@one@m#1m#2m#3\series@drop@one@m{#1#2}
    \def\@fontenc@load@list{\@elt{T1,OT1}}
    \def\default@family{cmr}\def\default@series{m}\def\default@shape{n}
    \let\cdp@elt\relax
    \def\cdp@list{\cdp@elt{OML}{cmm}{m}{it}\cdp@elt{OMS}{cmsy}{m}{n}%
      \cdp@elt{OT1}{cmr}{m}{n}\cdp@elt{T1}{cmr}{m}{n}\cdp@elt{TS1}{cmr}{m}{n}%
      \cdp@elt{OMX}{cmex}{m}{n}\cdp@elt{U}{cmr}{m}{n}}
    \def\baren@addencoding#1{\def\cdp@elt{\noexpand\cdp@elt}%
      \xdef\cdp@list{\cdp@list\cdp@elt{#1}{\default@family}{\default@series}{\default@shape}}}
    \def\baren@substitution#1#2#3#4{\global\@namedef{D@#1}{%
      \def\default@family{#2}\def\default@series{#3}\def\default@shape{#4}}}
    \baren@substitution{OML}{cmm}{m}{it}\baren@substitution{OMS}{cmsy}{m}{n}
    \baren@substitution{TS1}{cmr}{m}{n}\baren@substitution{OMX}{cmex}{m}{n}\baren@substitution{U}{cmr}{m}{n}
    \def\DeclareFontSubstitution#1#2#3#4{\baren@checkpreamble
      \expandafter\ifx\csname T@#1\endcsname\relax
        \errmessage{Unknown font encoding: #1}%
      \else
        \begingroup
          \edef\reserved@a{#1}\toks@{}%
          \def\cdp@elt##1##2##3##4{\def\reserved@b{##1}%
            \ifx\reserved@a\reserved@b\addto@hook\toks@{\cdp@elt{##1}{#2}{#3}{#4}}%
            \else\addto@hook\toks@{\cdp@elt{##1}{##2}{##3}{##4}}\fi}%
          \cdp@list\xdef\cdp@list{\the\toks@}%
        \endgroup
        \baren@substitution{#1}{#2}{#3}{#4}%
      \fi}
    \def\baren@documentfontdefaults{%
      \fontencoding\encodingdefault
      \edef\f@family{\familydefault}%
      \edef\f@series{\seriesdefault}%
      \edef\f@shape{\shapedefault}}
    """# + preloadedTypewriterDefinitions + preloadedShapeDefinitions(preloadedUprightRomanShapes)

    // ltfssini.dtx / ltfntcmd.dtx and fonttext.ltx, as generated in the
    // pinned latex.ltx. The ordinary helpers preserve local definitions,
    // ifx meaning comparisons and observable hook order. The private entry
    // programs are used by the finite non-Japanese roman and typewriter
    // body adapters. Other declaration scopes keep explicit effect guards.
    static let bodySeriesDefaultDefinitions = #"""
    \long\def\bfdefault{b\@empty}\long\def\mddefault{m\@empty}
    \let\bfdefault@previous\bfdefault\let\mddefault@previous\mddefault
    \def\bfseries@rm{bx}\def\bfseries@sf{bx}\def\bfseries@tt{bx}
    \let\bfseries@rm@kernel\bfseries@rm
    \let\bfseries@sf@kernel\bfseries@sf
    \let\bfseries@tt@kernel\bfseries@tt
    \def\mdseries@rm{m}\def\mdseries@sf{m}\def\mdseries@tt{m}
    \def\not@math@alphabet#1#2{%
      \relax\ifmmode
        \@latex@error{Command \noexpand#1invalid in math mode}%
          {Please \ifx#2\relax define a new math alphabet^^J%
           if you want to use a special font in math mode%
           \else use the math alphabet \noexpand#2instead of the #1command\fi.}%
      \fi}
    \def\expand@font@defaults{%
      \edef\rmdef@ult{\rmdefault}%
      \edef\sfdef@ult{\sfdefault}%
      \edef\ttdef@ult{\ttdefault}%
      \series@maybe@drop@one@m\bfdefault\bfdef@ult
      \series@maybe@drop@one@m\mddefault\mddef@ult
      \UseHook{expand@font@defaults}}
    \def\maybe@update@bfseries@defaults{%
      \ifx\bfdefault\bfdefault@previous\else
        \expandafter\def\expandafter\bfdefault\expandafter{\bfdefault\@empty}%
        \let\bfdefault@previous\bfdefault
        \let\bfseries@rm\bfdef@ult
        \let\bfseries@sf\bfdef@ult
        \let\bfseries@tt\bfdef@ult
        \UseHook{bfseries/defaults}%
      \fi}
    \def\maybe@update@mdseries@defaults{%
      \ifx\mddefault\mddefault@previous\else
        \expandafter\def\expandafter\mddefault\expandafter{\mddefault\@empty}%
        \let\mddefault@previous\mddefault
        \let\mdseries@rm\mddef@ult
        \let\mdseries@sf\mddef@ult
        \let\mdseries@tt\mddef@ult
        \UseHook{mdseries/defaults}%
      \fi}
    \def\baren@body@bfseries{%
      \not@math@alphabet\bfseries\mathbf
      \expand@font@defaults
      \maybe@update@bfseries@defaults
      \ifx\f@family\rmdef@ult\fontseries\bfseries@rm
      \else\ifx\f@family\sfdef@ult\fontseries\bfseries@sf
      \else\ifx\f@family\ttdef@ult\fontseries\bfseries@tt
      \else\fontseries\bfdefault\fi\fi\fi
      \UseHook{bfseries}\selectfont}
    \def\baren@body@mdseries{%
      \not@math@alphabet\mdseries\relax
      \expand@font@defaults
      \maybe@update@mdseries@defaults
      \ifx\f@family\rmdef@ult\fontseries\mdseries@rm
      \else\ifx\f@family\sfdef@ult\fontseries\mdseries@sf
      \else\ifx\f@family\ttdef@ult\fontseries\mdseries@tt
      \else\fontseries\mddefault\fi\fi\fi
      \UseHook{mdseries}\selectfont}
    """#

    // fonttext.ltx inputs t1cmtt.fd at format creation. These declarations
    // must already be visible to the first family hook. Adapted from the
    // standard t1cmtt.fd under LPPL-1.3c-or-later.
    static let t1TypewriterDefinitions = #"""
    \begingroup
    \long\def\EC@ttfamily#1#2#3#4#5{%
      \DeclareFontShape{#1}{#2}{#3}{#4}%
      {<5><6><7><8>#50800<9><10><10.95><12><14.4><17.28><20.74><24.88><29.86><35.83>genb*#5}{}}
    \DeclareFontFamily{T1}{cmtt}{\hyphenchar\font\m@ne}
    \EC@ttfamily{T1}{cmtt}{m}{n}{ectt}
    \EC@ttfamily{T1}{cmtt}{m}{sl}{ecst}
    \EC@ttfamily{T1}{cmtt}{m}{it}{ecit}
    \EC@ttfamily{T1}{cmtt}{m}{sc}{ectc}
    \DeclareFontShape{T1}{cmtt}{bx}{n}{<->ssub*cmtt/m/n}{}
    \DeclareFontShape{T1}{cmtt}{bx}{it}{<->ssub*cmtt/m/it}{}
    \endgroup
    \def\baren@body@ttfamily{%
       \not@math@alphabet\ttfamily\mathtt
       \prepare@family@series@update{tt}\ttdefault
       \UseHook{ttfamily}%
       \selectfont}
    """#

    // The family-dependent part of the kernel's init@series@setup.
    // Execute it after begindocument/before so the last preamble choice
    // wins. Keep the original one-step expansion and meaning checks.
    static let initialFamilySeries = #"""
    \def\baren@init@family@series{%
      \ifx\bfseries@rm@kernel\bfseries@rm
        \expandafter\in@\expandafter{\rmdefault}{cmr,cmss,cmtt,lcmss,lcmtt,lmr,lmss,lmtt}%
        \ifin@\else\def\bfseries@rm{b}\fi\fi
      \ifx\bfseries@sf@kernel\bfseries@sf
        \expandafter\in@\expandafter{\sfdefault}{cmr,cmss,cmtt,lcmss,lcmtt,lmr,lmss,lmtt}%
        \ifin@\else\def\bfseries@sf{b}\fi\fi
      \ifx\bfseries@tt@kernel\bfseries@tt
        \expandafter\in@\expandafter{\ttdefault}{cmr,cmss,cmtt,lcmss,lcmtt,lmr,lmss,lmtt}%
        \ifin@\else\def\bfseries@tt{b}\fi\fi}
    """#

    // Appended after all older format chunks so their source locations stay
    // stable. These ltfssini/ltfntcmd definitions preserve ordered shape
    // merging for the finite non-Japanese OT1/cmtt n/it body path.
    static let bodyTypewriterShapeDefinitions = #"""
    \expandafter\def\csname shape@n@it\endcsname{{it}{sl}}
    \expandafter\def\csname shape@n@up\endcsname{{n}{}}
    \expandafter\def\csname shape@it@up\endcsname{{n}{}}
    \def\merge@font@shape@without@substitution#1{%
      \expandafter\expandafter\expandafter\merge@font@shape@without@substitution@
        \csname shape@\f@shape @#1\endcsname{#1}\@nil}
    \def\merge@font@shape@without@substitution@#1#2#3\@nil{%
      \def\reserved@a{#3}%
      \ifx\reserved@a\@empty\edef\f@shape{#2}%
      \else\edef\f@shape{#1}\fi}
    \let\delayed@merge@font@shape\merge@font@shape@without@substitution
    \long\def\itdefault{it}\long\def\updefault{up}
    \long\def\sldefault{sl}
    \expandafter\def\csname shape@n@sl\endcsname{{sl}{it}}
    \expandafter\def\csname shape@it@sl\endcsname{{sl}{it}}
    \expandafter\def\csname shape@sl@it\endcsname{{it}{sl}}
    \expandafter\def\csname shape@sl@up\endcsname{{n}{}}
    \def\baren@body@slshape{\not@math@alphabet\slshape\relax
      \fontshape\sldefault\selectfont}
    \def\baren@body@itshape{\not@math@alphabet\itshape\mathit
      \fontshape\itdefault\selectfont}
    \def\baren@body@upshape{\not@math@alphabet\upshape\relax
      \fontshape\updefault\selectfont}
    """#

    // ltfssbas.dtx and ltfssini.dtx: retry a missing italic small-caps
    // face with substitution enabled, preserving the kernel scratch macros.
    static let smallCapsMergeDefinitions = #"""
    \expandafter\def\csname shape@it@sc\endcsname{{scit}{scsl}}
    \def\merge@font@shape#1{%
      \expandafter\expandafter\expandafter\merge@font@shape@
        \csname shape@\f@shape @#1\endcsname{#1}\@nil}
    \def\merge@font@shape@#1#2#3\@nil{%
      \def\reserved@a{#3}%
      \ifx\reserved@a\@empty
        \edef\f@shape{#2}%
      \else
        \edef\reserved@a{\f@encoding/\f@family/\f@series/#1}%
        \ifcsname\reserved@a\endcsname
          \edef\f@shape{#1}%
        \else
          \ifcsname\f@encoding/\f@family/\f@series/#2\endcsname
            \edef\f@shape{#2}%
          \else
            \edef\f@shape{#3}%
          \fi
          \@font@shape@subst@warning
        \fi
      \fi}
    \def\@font@shape@subst@warning{%
      \edef\reserved@b{\curr@fontshape}%
      \ifx\reserved@a\reserved@b\else
        \@font@warning{Font shape `\reserved@a' undefined\MessageBreak
                       using `\reserved@b' instead}%
      \fi}
    """#

    // The original format exposes these roman shape programs before a class
    // is read. Keep their observable control meanings without replacing the
    // established callback-free stock-face resolver with a declared face.
    // Values are adapted from ot1cmr.fd under LPPL-1.3c-or-later.
    private static let preloadedUprightRomanShapes = [
        "OT1/cmr/m/n": "<5><6><7><8><9><10><12>gen*cmr<10.95>cmr10<14.4>cmr12<17.28><20.74><24.88>cmr17",
        "OT1/cmr/bx/n": "<5><6><7><8><9>gen*cmbx<10><10.95>cmbx10<12><14.4><17.28><20.74><24.88>cmbx12"
    ]

    private static let preloadedItalicRomanShapes = [
        "OT1/cmr/m/it": "<5><6><7>cmti7<8>cmti8<9>cmti9<10><10.95>cmti10<12><14.4><17.28><20.74><24.88>cmti12"
    ]
    static let preloadedRomanAcquisitionShapes = preloadedUprightRomanShapes.merging(preloadedItalicRomanShapes) { existing, _ in existing }
    static let preloadedRomanItalicDefinitions = preloadedShapeDefinitions(preloadedItalicRomanShapes)

    // ot1cmss.fd is already part of the LaTeX format. The repeated name
    // in bx/n matters because the complete size rule names a TeX macro.
    static let boldSansSpecification = "<5><6><7><8><9>cmssbx10<10><10.95><12><14.4><17.28><20.74><24.88>cmssbx10"
    static let preloadedSansAcquisitionShapes = [
        "OT1/cmss/m/n": "<5><6><7><8>cmss8<9>cmss9<10><10.95>cmss10<12><14.4>cmss12<17.28><20.74><24.88>cmss17",
        "OT1/cmss/bx/n": boldSansSpecification
    ]

    static let preloadedSansDefinitions = preloadedShapeDefinitions(preloadedSansAcquisitionShapes)

    // Adapted from ltfssini.dtx. Family hooks see the
    // new NFSS fields and the previous physical font until selectfont.
    static let bodyFamilyDefinitions = #"""
    \def\@meta@family@list{\@elt{rm}\@elt{sf}\@elt{tt}}
    \def\prepare@family@series@update#1#2{%
     \if@forced@series
       \fontfamily#2%
     \else
       \expand@font@defaults
       \let\target@series@value\@empty
       \def\target@meta@family@value{#1}%
       \expandafter\edef\csname ??def@ult\endcsname{\f@family}%
       \let\@elt\update@series@target@value
          \@meta@family@list
          \@elt{??}%
       \let\@elt\relax
       \fontfamily#2%
       \ifx\target@series@value\@empty
       \else
         \ifx \f@series\target@series@value
         \else
           \maybe@load@fontshape
           \series@maybe@drop@one@m\target@series@value\f@series
         \fi
       \fi
     \fi
    }
    \def\update@series@target@value#1{%
      \def\reserved@a{#1}%
      \ifx\target@meta@family@value\reserved@a
      \else
        \expandafter\ifx\csname#1def@ult\endcsname\f@family
          \let\@elt\@gobble
          \expandafter\let\expandafter\reserved@b
                          \csname mdseries@\target@meta@family@value\endcsname
          \expandafter\let\expandafter\reserved@c
                          \csname bfseries@\target@meta@family@value\endcsname
          \expandafter\series@maybe@drop@one@m
              \csname mdseries@#1\endcsname\reserved@d
          \ifx\reserved@d\f@series
                                          \let\target@series@value\reserved@b
          \else
            \expandafter\series@maybe@drop@one@m
               \csname bfseries@#1\endcsname\reserved@d
            \ifx\reserved@d\f@series
                                          \let\target@series@value\reserved@c
          \else\ifx\f@series\mddef@ult    \let\target@series@value\reserved@b
          \else\ifx\f@series\bfdef@ult    \let\target@series@value\reserved@c
          \fi\fi\fi\fi
        \fi
      \fi
    }
    \def\baren@body@rmfamily{%
       \not@math@alphabet\rmfamily\mathrm
       \prepare@family@series@update{rm}\rmdefault
       \UseHook{rmfamily}%
       \selectfont}
    \def\baren@body@sffamily{%
       \not@math@alphabet\sffamily\mathsf
       \prepare@family@series@update{sf}\sfdefault
       \UseHook{sffamily}%
       \selectfont}
    """#

    private static func preloadedShapeDefinitions(_ shapes: [String: String]) -> String {
        shapes.sorted { $0.key < $1.key }.map { descriptor, specification in
            "\\expandafter\\edef\\csname " + descriptor + "\\endcsname{"
                + "\\expandafter\\noexpand\\csname " + specification + "\\endcsname}"
                + "\\expandafter\\def\\csname " + specification + "\\endcsname{}"
        }.joined(separator: "\n")
    }

    // fonttext.ltx loads ot1cmtt.fd into the LaTeX format before a class or
    // package is read. Keep those declarations observable to packages such as
    // bold-extra, including the unsupported physical faces: declaring a shape
    // does not mean its font has been selected or can be rendered.
    static let preloadedTypewriterDefinitions = #"""
    \DeclareFontFamily{OT1}{cmtt}{\hyphenchar\font\m@ne}
    \DeclareFontShape{OT1}{cmtt}{m}{n}{<5><6><7><8>cmtt8<9>cmtt9<10><10.95>cmtt10<12><14.4><17.28><20.74><24.88>cmtt12}{}
    \DeclareFontShape{OT1}{cmtt}{m}{it}{<5><6><7><8><9><10><10.95><12><14.4><17.28><20.74><24.88>cmitt10}{}
    \DeclareFontShape{OT1}{cmtt}{m}{sl}{<5><6><7><8><9><10><10.95><12><14.4><17.28><20.74><24.88>cmsltt10}{}
    \DeclareFontShape{OT1}{cmtt}{m}{sc}{<5><6><7><8><9><10><10.95><12><14.4><17.28><20.74><24.88>cmtcsc10}{}
    \DeclareFontShape{OT1}{cmtt}{m}{ui}{<->ssub*cmtt/m/it}{}
    \DeclareFontShape{OT1}{cmtt}{bx}{n}{<->ssub*cmtt/m/n}{}
    \DeclareFontShape{OT1}{cmtt}{bx}{it}{<->ssub*cmtt/m/it}{}
    \DeclareFontShape{OT1}{cmtt}{bx}{sl}{<->ssub*cmtt/m/n}{}
    \DeclareFontShape{OT1}{cmtt}{bx}{ui}{<->ssub*cmtt/m/it}{}
    """#

    // TS1 coverage is a family property. A declaration can precede any
    // selection of that font. The format's global, late-bound definitions
    // remain visible to package code via \csname encoding:family\endcsname.
    static let encodingSubsetDefinitions: String = {
        let commands = #"""
        \def\DeclareEncodingSubset#1#2{\DeclareEncodingSubset@aux{#1}#2*\DeclareEncodingSubset@aux}
        \def\DeclareEncodingSubset@aux#1#2*#3\DeclareEncodingSubset@aux#4{%
          \expandafter\ifx\expandafter X\detokenize{#3}X%
            \@DeclareEncodingSubset{#1}{#2}{#4}%
          \else
            \@DeclareEncodingSubset{#1}{#2LF}{#4}%
            \@DeclareEncodingSubset{#1}{#2TLF}{#4}%
            \@DeclareEncodingSubset{#1}{#2OsF}{#4}%
            \@DeclareEncodingSubset{#1}{#2TOsF}{#4}%
          \fi}
        \def\@DeclareEncodingSubset#1#2#3{%
          \@ifundefined{#1:#2}%
            {\@font@info{Setting #2 sub-encoding to #1/#3}}%
            {\@font@info{Changing #2 sub-encoding to #1/#3}}%
          \global\@namedef{#1:#2}{#3}}
        \def\CheckEncodingSubset#1#2#3#4#5{%
          \ifnum #4>%
            \expandafter\ifx\csname #2:\f@family\endcsname\relax
              0\csname #2:?\endcsname
            \else
              \csname #2:\f@family\endcsname
            \fi
          \relax
            \expandafter\@firstoftwo
          \else
            \expandafter\@secondoftwo
          \fi
          {#1{#2}}{#3}#5}
        """#
        // Pinned latex.ltx declarations plus the preloaded TS1/cmr family.
        let families = [
            "ccr cmbr cmtl pxr pxss pxtt qag qbk qcr qcs qhvc qhv qpl qtm qzc txr txss txtt lato-* opensans-* cantarell-* cmr",
            "lmr lmdh lmss lmssq lmvtt lmtt tli",
            "ptmx ptmj ul8 fbb-* Alegreya-* AlegreyaSans-* BaskervilleF-* DejaVuSans-TLF DejaVuSansCondensed-TLF DejaVuSansMono-TLF EBGaramond-* Merriwthr-OsF MerriwthrSans-OsF Montserrat-* MontserratAlternates-* NotoSansMono-TLF NotoSansMono-TOsF Tempora-TLF Tempora-TOsF XCharter-TLF XCharter-TOsF erewhon-*",
            "Arimo-TLF Crlt-* IBMPlexMono-TLF IBMPlexSans-TLF IBMPlexSerif-TLF SourceCodePro-TLF SourceCodePro-TOsF SourceSansPro-* SourceSerifPro-* Tinos-TLF",
            "AccanthisADFStdNoThree-LF Cabin-TLF Caladea-TLF Chivo-* ClearSans-TLF Coelacanth-LF CrimsonPro-* FiraMono-TLF FiraMono-TOsF FiraSans-* Go-TLF GoMono-TLF InriaSans-* InriaSerif-* LibertinusSans-* LibertinusSerif-* LibreBodoni-TLF LibreFranklin-TLF LinguisticsPro-LF LinguisticsPro-OsF LinuxBiolinumT-* LinuxLibertineT-* MintSpirit-* MintSpiritNoTwo-* PTMono-TLF PTSans-TLF PTSansCaption-TLF PTSansNarrow-TLF PTSerif-TLF PTSerifCaption-TLF Raleway-TLF Raleway-TOsF Roboto-* RobotoMono-TLF RobotoSlab-TLF Rosario-* SticksTooText-* UniversalisADFStd-LF",
            "bch futj futs futx pag pbk pcr phv pnc pplj pplx ppl ptm pzc ul9 hls hlst hlct hlh Almndr-OsF Baskervaldx-* Bttr-TLF Cinzel-LF CinzelDecorative-LF Cochineal-* DejaVuSerif-TLF DejaVuSerifCondensed-TLF GilliusADF-LF GilliusADFCond-LF GilliusADFNoTwo-LF GilliusADFNoTwoCond-LF OldStandard-TLF PlyfrDisplay-TLF PlyfrDisplay-TOsF TheanoDidot-TLF TheanoDidot-TOsF TheanoModern-TLF TheanoModern-TOsF TheanoOldStyle-TLF TheanoOldStyle-TOsF charssil-TLF",
            "dayroms dayrom Crimson-TLF LibertinusSerifDisplay-LF LinuxLibertineDisplayT-* LinuxLibertineMonoT-LF LinuxLibertineMonoT-TLF Ovrlck-LF",
            "ComicNeue-TLF ComicNeueAngular-TLF CormorantGaramond-* Heuristica-TLF Heuristica-TOsF IMFELLEnglish-TLF LibreBskrvl-TLF LibreCsln-* Lbstr-LF Mrcls-LF NotoSans-* NotoSerif-* Quattro-LF QuattroSans-LF Frm-LF",
            "augie put uag ugq hlx hlce hlcn hlcw hlcf LibertinusMono-TLF",
            "? zi4 AlgolRevived-TLF",
        ]
        var lines = [commands]
        for (level, names) in families.enumerated() {
            for family in names.split(separator: " ") {
                let variants = family.hasSuffix("*")
                    ? ["LF", "TLF", "OsF", "TOsF"].map { String(family.dropLast()) + $0 }
                    : [String(family)]
                for variant in variants {
                    lines.append(#"\@namedef{TS1:\#(variant)}{\#(level)}"#)
                }
            }
        }
        return lines.joined(separator: "\n")
    }()

    // Keep the original OT1 accent as the non-composite fallback. Install
    // its encoding dispatcher when a class actually declares a composite.
    static let textCompositeDefinitions = #"""
        \def\DeclareTextAccent#1#2#3{\DeclareTextCommand#1{#2}{\add@accent{#3}}}
        \def\add@accent#1{\baren@declaredaccent{#1}}
        \def\@tabacckludge#1{%
          \@ifundefined{\f@encoding\@backslashchar#1}{%
            \@ifundefined{baren@stock@\f@encoding\@backslashchar#1}{%
              \@ifundefined{?\@backslashchar#1}{\errmessage{Text accent unavailable in the selected encoding}}%
                {\csname ?\@backslashchar#1\endcsname}}%
              {\csname baren@stock@\f@encoding\@backslashchar#1\endcsname}}%
            {\csname\f@encoding\@backslashchar#1\endcsname}}
        \let\a\@tabacckludge
        \def\@latex@info#1{\GenericInfo{\@spaces\@spaces\@spaces}{LaTeX Info: #1}}
        \def\DeclareTextCompositeCommand#1#2#3#4{%
          \baren@checkpreamble
          \@ifundefined{#2\string#1}{%
            \@ifundefined{baren@stock@#2\string#1}{}{%
              \DeclareTextCommand#1{#2}[1]{\csname baren@stock@#2\string#1\endcsname{##1}}}}{}%
          \expandafter\let\expandafter\reserved@a\csname#2\string#1\endcsname
          \ifx\reserved@a\relax
           \DeclareTextCommand#1{#2}{%
             \@latex@error{\string#1 undeclared in encoding #2}\@eha}%
           \@latex@info{Composite with undeclared \string#1 in encoding #2}%
           \expandafter\let\expandafter\reserved@a\csname#2\string#1\endcsname
          \fi
          \expandafter\expandafter\expandafter\ifx
          \expandafter\@car\reserved@a\relax\relax\@nil \@text@composite \else
              \edef\reserved@b##1{%
                 \def\expandafter\noexpand
                    \csname#2\string#1\endcsname####1{%
                    \noexpand\@text@composite
                       \expandafter\noexpand\csname#2\string#1\endcsname
                       ####1\noexpand\@empty\noexpand\@text@composite
                       {##1}}}%
              \expandafter\reserved@b\expandafter{\reserved@a{##1}}%
           \fi
           \expandafter\def\csname\expandafter\string\csname
              #2\endcsname\string#1-\string#3\@empty\endcsname{#4}%
          }
        \def\@text@composite#1#2#3\@text@composite{%
           \expandafter\@text@composite@x
              \csname\string#1-\string#2\endcsname}
        \def\@text@composite@x#1{%
           \ifx#1\relax
              \expandafter\@secondoftwo
           \else
              \expandafter\@firstoftwo
           \fi
           #1}
        \catcode\z@=11\relax
        \def\DeclareTextComposite#1#2#3#4{%
           \def\reserved@a{\DeclareTextCompositeCommand#1{#2}{#3}}%
           \bgroup
              \lccode\z@#4%
              \lowercase{%
           \egroup
              \reserved@a ^^@}}
        \catcode\z@=15\relax
        """#
}
