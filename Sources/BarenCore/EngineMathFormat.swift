// LaTeX-derived definitions are adapted for Baren and remain under LPPL-1.3c-or-later.
// See Notices/LaTeX-kernel-math.md for original sources, changes, and maintenance.
extension EngineJob {
    // Keep supplementary bindings in a separate format input. Inserting
    // names into the sorted base block shifts unrelated source locations.
    static let supplementarySymbolDefinitions: String = {
        var lines = [#"\def\^^M{\ }\def\^^I{\ }"#, #"\def\lbrack{[}\def\rbrack{]}"#]
        for (name, symbol) in MathSymbol.circledOperators.sorted(by: { $0.key < $1.key }) {
            lines.append("\\mathchardef\\" + name + "=" + String(symbol.code) + "\\relax")
        }
        for arrow in MathDelimiterCode.verticalArrows {
            let code = String(arrow.value, radix: 16, uppercase: true)
            lines.append("\\protected\\def\\" + arrow.name + "{\\delimiter\"3" + code + " }")
        }
        lines.append(#"""
        \let\math@bgroup\bgroup
        \def\math@egroup#1{#1\egroup}
        \let\@@math@bgroup\math@bgroup \let\@@math@egroup\math@egroup
        \def\@fontswitch#1#2{\ifmmode
          \let\math@bgroup\relax
          \def\math@egroup{\let\math@bgroup\@@math@bgroup\let\math@egroup\@@math@egroup}%
          #2\relax\else#1\fi}
        """#)
        lines.append(#"\protected\def\leavevmode@ifvmode{\ifvmode\expandafter\indent\fi}"#)
        lines.append(#"\def\n@space{\nulldelimiterspace\z@ \m@th}"#)
        for (size, height) in [("big", "8.5"), ("Big", "11.5"), ("bigg", "14.5"), ("Bigg", "17.5")] {
            lines.append(#"\DeclareRobustCommand\\#(size)[1]{\leavevmode@ifvmode{\hbox{$\left#1\vbox to\#(height)\p@{}\right.\n@space$}}}"#)
            for (suffix, atom) in [("l", "mathopen"), ("m", "mathrel"), ("r", "mathclose")] {
                lines.append(#"\DeclareRobustCommand\\#(size)\#(suffix){\\#(atom)\\#(size)}"#)
            }
        }
        for (name, symbol) in MathSymbol.binaryAndRelationSymbols.sorted(by: { $0.key < $1.key }) {
            lines.append("\\mathchardef\\" + name + "=" + String(symbol.code) + "\\relax")
        }
        lines.append(#"\DeclareRobustCommand\stackrel[2]{\mathrel{\mathop{#2}\limits^{#1}}}"#)
        // Protected macros preserve the old meaning under \let when a
        // package redeclares a delimiter. The character | stays single.
        for pair in MathDelimiterCode.formatDelimiters {
            let kind = MathDelimiterCode.atomClass(for: pair.name)
            let code = String(pair.value, radix: 16, uppercase: true)
            lines.append("\\protected\\def\\" + pair.name + "{\\delimiter\"" + String(kind.rawValue) + code + " }")
        }
        lines.append(#"\let\|\Vert"#)
        // Bare mathop leaves the placement of limits to the current style.
        for name in ["lim", "max", "min", "sup", "inf", "det", "Pr", "gcd"] {
            lines.append(#"\DeclareRobustCommand\\#(name){\mathop{\operator@font \#(name)}}"#)
        }
        for suffix in ["sup", "inf"] {
            lines.append(#"\DeclareRobustCommand\lim\#(suffix){\mathop{\operator@font lim\,\#(suffix)}}"#)
        }
        return lines.joined(separator: "\n")
    }()

    // Names and 15-bit codes from the standard LaTeX CM math setup. Keeping
    // robust macros as actual token lists lets packages inspect their meaning
    // and save or redefine the original commands with the usual TeX operations.
    static let formatMathDefinitions: String = {
        let hexadecimal = Array("0123456789ABCDEF").map(String.init).joined(separator: #"\or "#)
        var lines = [fontSubstitutionDefinitions, fontEncodingDefinitions, textCompositeDefinitions, declaredTextFontDefinitions, #"\def\hexnumber@#1{\ifcase\number#1 "# + hexadecimal + #"\fi}"#]
        lines.append(##"\chardef\%=37 \chardef\&=38 \chardef\#=35"##)
        // The original format reserves these registers before user input.
        // Keep their identities without running allocation during bootstrap.
        lines.append(#"""
        \ExplSyntaxOn
        \mathchardef\e@alloc@top=32767
        \def\newmuskip{\e@alloc\muskip\muskipdef{\count13}\m@ne\e@alloc@top}
        \muskipdef\c_zero_muskip=10 \c_zero_muskip=0mu
        \muskipdef\c_max_muskip=11 \c_max_muskip=16383.99999mu
        \muskipdef\l_tmpa_muskip=12 \muskipdef\l_tmpb_muskip=13
        \muskipdef\g_tmpa_muskip=14 \muskipdef\g_tmpb_muskip=15
        \muskipdef\l__template_tmp_muskip=16 \count13=16
        \ExplSyntaxOff
        """#)
        lines += [#"\countdef\interdisplaylinepenalty=139 \interdisplaylinepenalty=100 \chardef\sixt@@n=16"#,
                  #"\def\newhelp#1#2{\newtoks#1#1\expandafter{\csname#2\endcsname}}"#,
                  #"\def\equation{$$\refstepcounter{equation}}\def\endequation{\eqno\hbox{\@eqnnum}$$\@ignoretrue}"#,
                  #"\def\@eqnnum{{\normalfont\normalcolor(\theequation)}}"#,
                  #"\let\default@T\@empty \let\default@M\@empty"#,
                  #"\def\DeclareFontEncodingDefaults#1#2{\ifx\relax#1\else\gdef\default@T{#1}\fi\ifx\relax#2\else\gdef\default@M{#2}\fi}"#]
        lines += [#"\newif\if@eqnsw \@eqnswtrue \def\nonumber{\global\@eqnswfalse}"#]
        // Class files replace these opening and closing macros. The starred
        // environment resolves the current definitions when it executes.
        lines.append(#"""
        \countdef\@eqcnt=141 \countdef\@eqpen=142
        \def\eqnarray{%
           \stepcounter{equation}%
           \def\@currentlabel{\p@equation\theequation}%
           \def\@currentcounter{equation}%
           \global\@eqnswtrue
           \m@th
           \global\@eqcnt\z@
           \tabskip\@centering
           \let\\\@eqncr
           $$\everycr{}\halign to\displaywidth\bgroup
               \hskip\@centering$\displaystyle\tabskip\z@skip{##}$\@eqnsel
              &\global\@eqcnt\@ne\hskip \tw@\arraycolsep \hfil${##}$\hfil
              &\global\@eqcnt\tw@ \hskip \tw@\arraycolsep
                 $\displaystyle{##}$\hfil\tabskip\@centering
              &\global\@eqcnt\thr@@ \hb@xt@\z@\bgroup\hss##\egroup
                 \tabskip\z@skip
              \cr
        }
        \def\endeqnarray{%
              \@@eqncr
              \egroup
              \global\advance\c@equation\m@ne
           $$\@ignoretrue
        }
        \let\@eqnsel=\relax
        \def\nonumber{\global\@eqnswfalse}
        \protected\def\@eqncr{%
           {\ifnum0=`}\fi
           \@ifstar{%
              \global\@eqpen\@M\@yeqncr
           }{%
              \global\@eqpen\interdisplaylinepenalty \@yeqncr
           }%
        }
        \def\@yeqncr{\@testopt\@xeqncr\z@skip}
        \def\@xeqncr[#1]{%
           \ifnum0=`{\fi}%
           \@@eqncr
           \noalign{\penalty\@eqpen\vskip\jot\@vspace@calcify{#1}}%
        }
        \def\@@eqncr{\let\reserved@a\relax
            \ifcase\@eqcnt \def\reserved@a{& & &}\or \def\reserved@a{& &}%
             \or \def\reserved@a{&}\else
               \let\reserved@a\@empty
               \@latex@error{Too many columns in eqnarray environment}\@ehc\fi
             \reserved@a \if@eqnsw\@eqnnum\stepcounter{equation}\fi
             \global\@eqnswtrue\global\@eqcnt\z@\cr}
        \let\@seqncr=\@eqncr
        \@namedef{eqnarray*}{\protected\def\@eqncr{\nonumber\@seqncr}\eqnarray}
        \@namedef{endeqnarray*}{\nonumber\endeqnarray}
        """#)
        for (name, index) in mathFamilies.sorted(by: { $0.value < $1.value }) {
            lines.append("\\chardef\\sym" + name + "=" + String(index) + "\\relax")
        }
        lines += [#"\def\math@version{normal}"#,
                  #"\DeclareRobustCommand\boldmath{\mathversion{bold}}"#,
                  #"\DeclareRobustCommand\unboldmath{\mathversion{normal}}"#]
        lines += [#"\DeclareSymbolFontAlphabet{\mathrm}{operators}"#,
                  #"\DeclareSymbolFontAlphabet{\mathnormal}{letters}"#,
                  #"\DeclareSymbolFontAlphabet{\mathcal}{symbols}"#,
                  #"\DeclareMathAlphabet{\mathbf}{OT1}{cmr}{bx}{n}"#,
                  #"\DeclareMathAlphabet{\mathit}{OT1}{cmr}{m}{it}"#,
                  #"\DeclareMathAlphabet{\mathsf}{OT1}{cmss}{m}{n}"#,
                  #"\DeclareMathAlphabet{\mathtt}{OT1}{cmtt}{m}{n}"#,
                  #"\SetMathAlphabet{\mathit}{bold}{OT1}{cmr}{bx}{it}"#,
                  #"\SetMathAlphabet{\mathsf}{bold}{OT1}{cmss}{bx}{n}"#]
        // Leave allocation as an ordinary macro. The kernel protects
        // \new@mathgroup at document entry, but its \newfam alias survives.
        lines.append(#"\count18=3 \let\mathgroup\fam"# +
                     #"\def\new@mathgroup{\e@alloc\mathgroup\chardef{\count18}\m@ne\e@mathgroup@top}"# +
                     #"\let\newfam\new@mathgroup\@onlypreamble\new@mathgroup"# +
                     #"\def\new@symbolfont#1#2#3#4#5{\baren@newsymbolfont{#1}{#2}{#3}{#4}{#5}}"# +
                     #"\@onlypreamble\new@symbolfont"#)
        lines.append(#"\long\def\loop#1\repeat{\def\iterate{#1\relax\expandafter\iterate\fi}\iterate\let\iterate\relax}\let\repeat=\fi"#)
        lines.append(#"""
        \def\check@mathfonts{%
          \ifx\glb@currsize\f@size\else
            \glb@settings\init@restore@glb@settings
          \fi
          \let\curr@math@size\f@size
          \def\init@restore@glb@settings{\aftergroup\restglb@settings}}
        \let\init@restore@glb@settings\relax
        \def\restglb@settings{\begingroup
          \let\f@size\curr@math@size
          \ifx\glb@currsize\f@size\else\glb@settings\fi\endgroup}
        """#)
        lines.append(#"\chardef\strutbox=11 \let\frozen@everymath\everymath \let\frozen@everydisplay\everydisplay"# +
                     #"\def\defaultscriptratio{.7}\def\defaultscriptscriptratio{.5}"#)
        lines.append(#"\def\operator@font{\mathgroup\symoperators}\def\m@th{\mathsurround\z@}"# +
                     #"\def\choose{\atopwithdelims()}\def\brack{\atopwithdelims[]}\def\brace{\atopwithdelims\{\}}"#)
        for name in ["sin","arcsin","sinh","cos","arccos","cosh","tan","arctan","tanh","cot","coth","sec","csc","log","lg","ln","exp","ker","dim","hom","arg","deg"] {
            lines.append("\\DeclareRobustCommand\\" + name + "{\\mathop{\\operator@font " + name + "}\\nolimits}")
        }
        lines += [#"\def\mathpalette#1#2{\mathchoice{#1\displaystyle{#2}}{#1\textstyle{#2}}{#1\scriptstyle{#2}}{#1\scriptscriptstyle{#2}}}"#,
                  #"\def\mathsm@sh#1#2{\setbox\z@\hbox{$\m@th#1{#2}$}{}\finsm@sh}"#,
                  #"\def\makesm@sh#1{\setbox\z@\hbox{\color@begingroup#1\color@endgroup}\ifvmode\leavevmode\fi\finsm@sh}"#,
                  #"\def\finsm@sh{\ht\z@\z@ \dp\z@\z@ \box\z@}"#]
        lines += [#"\def\@ignoretrue{\global\let\if@ignore\iftrue}\def\@ignorefalse{\global\let\if@ignore\iffalse}\@ignorefalse"#,
                  #"\let\ignorespacesafterend\@ignoretrue"#]
        lines.append(#"\let\@@italiccorr=\/"#)
        lines.append(#"\def\theHequation{\arabic{equation}}"#)
        for (name, symbol) in MathSymbol.baseSymbols.sorted(by: { $0.key < $1.key }) {
            lines.append("\\mathchardef\\" + name + "=" + String(symbol.code) + "\\relax")
        }
        for (name, op) in LargeMathOperator.named.sorted(by: { $0.key < $1.key }) where name != "int" && name != "oint" {
            lines.append("\\mathchardef\\" + name + "=" + String(0x1300 + Int(op.slot)) + "\\relax")
        }
        for (name, accent) in MathAccent.named.sorted(by: { $0.key < $1.key }) {
            let code = (accent.family == 0 ? 0x7000 : 0) + accent.family * 256 + Int(accent.slot)
            let digits = String(code, radix: 16, uppercase: true)
            lines.append("\\DeclareRobustCommand\\" + name + "{\\mathaccent \"" + String(repeating: "0", count: 4-digits.count) + digits + "\\relax}")
        }
        let commands: [(String, String)] = [
            ("joinrel", #"\mathrel{\mkern-3mu}"#), ("relbar", #"\mathrel{\smash-}"#),
            ("Relbar", #"\mathrel{=}"#), ("mapsto", #"\mapstochar\rightarrow"#),
            ("longmapsto", #"\mapstochar\longrightarrow"#), ("iff", #"\;\Longleftrightarrow\;"#),
            ("doteq", #"\mathrel{\mathop{\kern0pt=}\limits^{\textstyle.}}"#),
            ("mathellipsis", #"\mathinner{\ldotp\ldotp\ldotp}"#),
            ("cdots", #"\mathinner{\cdotp\cdotp\cdotp}"#),
            ("vdots", #"\vbox{\baselineskip4\p@ \lineskiplimit\z@ \kern6\p@\hbox{.}\hbox{.}\hbox{.}}"#),
            ("ddots", #"\mathinner{\mkern1mu\raise7\p@\vbox{\kern7\p@\hbox{.}}\mkern2mu\raise4\p@\hbox{.}\mkern2mu\raise\p@\hbox{.}\mkern1mu}"#),
        ]
        for (name, body) in commands { lines.append("\\DeclareRobustCommand\\" + name + "{" + body + "}") }
        lines.append(#"\DeclareRobustCommand\dots{\ifmmode\mathellipsis\else\textellipsis\fi}\let\ldots\dots"#)
        for (name, a, b) in [("longrightarrow","relbar","rightarrow"), ("Longrightarrow","Relbar","Rightarrow"),
                             ("longleftarrow","leftarrow","relbar"), ("Longleftarrow","Leftarrow","Relbar"),
                             ("longleftrightarrow","leftarrow","rightarrow"), ("Longleftrightarrow","Leftarrow","Rightarrow"),
                             ("hookleftarrow","leftarrow","rhook"), ("hookrightarrow","lhook","rightarrow")] {
            lines.append("\\DeclareRobustCommand\\" + name + "{\\" + a + "\\joinrel\\" + b + "}")
        }
        // Both over-arrow commands use the same two-row alignment and
        // select the rule filler by direction.
        for direction in ["left", "right"] {
            lines.append(#"\DeclareRobustCommand\over"# + direction + #"arrow[1]{\vbox{\m@th\ialign{##\crcr\"# + direction
                         + #"arrowfill\crcr\noalign{\kern-\p@\nointerlineskip}$\hfil\displaystyle{#1}\hfil$\crcr}}}"#)
        }
        lines += [#"\DeclareRobustCommand*\cases[1]{\left\{\,\vcenter{\normalbaselines\m@th\ialign{$##\hfil$&\quad{##}\hfil\crcr#1\crcr}}\right.}"#,
                  #"\DeclareRobustCommand*\matrix[1]{\null\,\vcenter{\normalbaselines\m@th\ialign{\hfil$##$\hfil&&\quad\hfil$##$\hfil\crcr\mathstrut\crcr\noalign{\kern-\baselineskip}#1\crcr\mathstrut\crcr\noalign{\kern-\baselineskip}}}\,}"#,
                  #"\DeclareRobustCommand*\pmatrix[1]{\left(\matrix{#1}\right)}"#]
        lines += [#"\def\@lign{\tabskip\z@skip\everycr{}}"#, #"\def\int{\intop\nolimits}"#, #"\def\oint{\ointop\nolimits}"#]
        lines += [#"\def\active@math@prime{^\bgroup\prim@s}{\catcode39=13 \global\let'\active@math@prime}"#,
                  #"\def\prim@s{\prime\futurelet\@let@token\pr@m@s}"#,
                  #"\def\pr@m@s{\ifx'\@let@token\expandafter\pr@@@s\else\ifx^\@let@token\expandafter\expandafter\expandafter\pr@@@t\else\egroup\fi\fi}"#,
                  #"\def\pr@@@s#1{\prim@s}\def\pr@@@t#1#2{#2\egroup}"#]
        return lines.joined(separator: "\n")
    }()

    // Kept as ordinary macros so that packages such as amsmath can replace
    // the display setup without changing the alignment or the row template.
    static let displayLinesDefinitions = #"""
    \def\displ@y{\global\dt@ptrue\openup\jot\m@th
      \everycr{\noalign{\ifdt@p \global\dt@pfalse \ifdim\prevdepth>-1000\p@
          \vskip-\lineskiplimit \vskip\normallineskiplimit \fi
          \else \penalty\interdisplaylinepenalty \fi}}}
    \def\displaylines#1{\displ@y \tabskip\z@skip
      \halign{\hb@xt@\displaywidth{$\@lign\hfil\displaystyle##\hfil$}\crcr
        #1\crcr}}
    """#
}
