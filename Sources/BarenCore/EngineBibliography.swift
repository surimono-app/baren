// LaTeX-derived definitions are adapted for Baren and remain under LPPL-1.3c-or-later.
// See Notices/LaTeX-command-format.md for original sources, changes, and maintenance.
// Numeric BibTeX citations and auxiliary records, adapted from LaTeX base ltbibl.dtx.
extension EngineJob {
    static let bibliographyDefinitions = #"""
    \let\@refundefined\relax
    \def\G@refundefinedtrue{\gdef\@refundefined{\@latex@warning@no@line{There were undefined references}}}
    \def\eminnershape{\upshape}
    \DeclareRobustCommand\em{\ifdim\fontdimen\@ne\font>\z@\eminnershape\else\itshape\fi}
    \let\reset@font\normalfont
    \def\zap@space#1 #2{#1\ifx#2\@empty\else\expandafter\zap@space\fi#2}
    \let\citation\@gobble \let\bibdata\@gobble \let\bibstyle\@gobble
    \def\bibcite#1#2{\expandafter\gdef\csname b@#1\endcsname{#2}}
    \expandafter\let\csname b@*\endcsname\@empty
    \def\@biblabel#1{[#1]}\let\@cite@ofmt\hbox
    \def\@cite#1#2{[{#1\if@tempswa , #2\fi}]}
    \def\baren@citation#1{\if@filesw\immediate\write\@auxout{\string\citation{#1}}\fi
      \baren@checkcitation{#1}}
    \DeclareRobustCommand\cite{\@ifnextchar[{\@tempswatrue\@citex@checkblank}{\@tempswafalse\@citex@checkblank[]}}
    \def\@citex@checkblank[#1]#2{\IfBlankTF{#2}{\@citex[#1]{\space}}{\@citex[#1]{#2}}}
    \def\@citex[#1]#2{\leavevmode\let\@citea\@empty
      \@cite{\@for\@citeb:=#2\do{\@citea\def\@citea{,\penalty\@m\ }%
        \edef\@citeb{\expandafter\@firstofone\@citeb\@empty}%
        \baren@citation{\@citeb}%
        \@ifundefined{b@\@citeb}{\hbox{\reset@font\bfseries ?}}%
          {\@cite@ofmt{\csname b@\@citeb\endcsname}}}}{#1}}
    \def\nocite#1{\baren@atdocument{\baren@nocite{#1}}}
    \def\baren@nocite#1{\@bsphack\@for\@citeb:=#1\do{%
      \edef\@citeb{\expandafter\@firstofone\@citeb\@empty}\baren@citation{\@citeb}}\@esphack}
    \def\bibliography#1{\if@filesw\immediate\write\@auxout{\string\bibdata{\zap@space#1 \@empty}}\fi
      \@input@{\jobname.bbl}}
    \def\bibliographystyle#1{\baren@atdocument{\if@filesw\immediate\write\@auxout{\string\bibstyle{#1}}\fi}}
    \def\bibitem{\@ifnextchar[\@lbibitem\@bibitem}
    \def\@bibitem#1{\item\if@filesw\immediate\write\@auxout
      {\string\bibcite{#1}{\the\value{\@listctr}}}\fi\ignorespaces}
    \def\@lbibitem[#1]#2{\item[\@biblabel{#1}\hfill]\if@filesw
      {\let\protect\noexpand\immediate\write\@auxout{\string\bibcite{#2}{#1}}}\fi\ignorespaces}
    """#

    // Read the key as part of the control name, as \@citex does next. In text
    // é and _ expand differently, or not at all.
    func checkCitation() throws {
        let label = try scanArgument(symbolList("b@", point) + argument() + [controlToken("endcsname")]) {
            let value = try scanControlName(deferBranchAt: nil)
            let end = point
            guard try raw() == nil else { throw fail("Unexpected endcsname in citation key", at: end) }
            return value
        }
        let spelling: TeXToken.Spelling = label.spelling == .single ? .single : .utf8Scalar
        let key = try spellDiagnosticTokens((label.symbol.name ?? "").unicodeScalars.dropFirst(2).map {
            TeXToken(symbol: .character($0, 12), point: point, spelling: spelling)
        })
        guard key.utf8.count <= 1024 else { throw fail("Citation key is too long") }
        refs.used = true
        if key != "*" && !isDefined(label.symbol) && refs.unresolved.insert(key).inserted {
            messages.append("Undefined citation '" + key + "'")
        }
    }
}
