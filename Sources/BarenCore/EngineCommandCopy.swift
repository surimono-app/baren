// Adapted from the LaTeX command-copy protocol. LPPL-1.3c-or-later.
// See Notices/LaTeX-command-format.md.
extension EngineJob {
    // The native document-command scanner is not a TeX token sequence
    // that a package can safely expand to examine its first three tokens.
    // Recognize it before the optional-argument wrapper. The remaining
    // kernel and package callbacks run on the ordinary token stream.
    static let commandCopyDefinitions = #"""
    \ExplSyntaxOn
    \let\@expl@str@if@eq@@nnTF\str_if_eq:nnTF
    \let\@expl@cs@to@str@@N\cs_to_str:N
    \ExplSyntaxOff
    \long\def\@gobblethree#1#2#3{}
    \long\def\robust@command@act#1#2#3#4{%
      \robust@command@chk@safe#2%
        {\expandafter\robust@command@act@loop
           \expandafter#2%
             #1{\@nnil\@nnil}%
         \robust@command@act@end}%
        {\robust@command@act@end}%
          {#3}{#4}}%
    \long\def\robust@command@act@loop#1#2{\robust@command@act@loop@aux#1#2}
    \long\def\robust@command@act@loop@aux#1#2#3{%
      \ifx\@nnil#2%
      \else
        #2{#1}%
          {\robust@command@act@do{#3}}%
          {\expandafter\robust@command@act@loop\expandafter#1}%
      \fi}
    \long\def\robust@command@act@do#1%
      \fi#2%
      \robust@command@act@end#3#4{%
      \fi
      #1#4}
    \long\def\robust@command@act@end#1#2{#1#2}
    \long\def\robust@command@chk@safe#1{%
      \begingroup
        \escapechar=`\\
      \expandafter\endgroup\expandafter
      \robust@command@act@chk@args\meaning#1:->\@nil}
    \def\robust@command@act@chk@args#1:->#2\@nil{%
      \@expl@str@if@eq@@nnTF{#1}{macro}%
        {\@firstoftwo}%
        {\@expl@str@if@eq@@nnTF{#1}{\protected macro}%
          {\@firstoftwo}%
          {\@secondoftwo}}}
    \def\NewCommandCopy{%
      \declare@commandcopy
        {\@firstofone}%
        {\@firstoftwo\@notdefinable}}
    \def\RenewCommandCopy{%
      \declare@commandcopy
        {\@latex@error{Command \@backslashchar\reserved@a\space undefined}\@ehc
         \@firstofone}%
        {\@firstofone}}
    \def\DeclareCommandCopy{%
      \declare@commandcopy
        {\@firstofone}%
        {\@firstofone}}
    \long\def\declare@commandcopy#1#2#3#4{%
      \edef\reserved@a{\@expl@cs@to@str@@N#3}%
      \@ifundefined\reserved@a{#1}{#2}%
        {\declare@commandcopy@do{#3}{#4}}}
    \long\def\declare@commandcopy@do#1#2{%
      \robust@command@act
        \@declarecommandcopylisthook#2%
        \declare@commandcopy@let{#1#2}}
    \def\@declarecommandcopylisthook{%
      {\baren@ifdocumentcommand \baren@copy@document}%
      {\@if@DeclareRobustCommand \@copy@DeclareRobustCommand}%
      {\@if@newcommand \@copy@newcommand}}
    \long\def\declare@commandcopy@let#1#2{\let#1=#2\relax}
    \long\def\@if@DeclareRobustCommand#1{%
      \begingroup
        \escapechar=`\\
        \edef\reserved@a{\string#1}%
        \edef\reserved@b{\detokenize{#1}}%
        \xdef\@gtempa{%
          \ifx\reserved@a\reserved@b
             \noexpand\x@protect
             \noexpand#1%
          \fi
          \noexpand\protect
          \expandafter\noexpand\csname\@expl@cs@to@str@@N#1 \endcsname}%
      \endgroup
      \ifx\@gtempa#1\relax
        \expandafter\@firstoftwo
      \else
        \expandafter\@secondoftwo
      \fi}
    \long\def\@copy@DeclareRobustCommand#1#2{%
      \begingroup
        \escapechar=`\\
        \edef\reserved@a{\string#1}%
        \edef\reserved@b{\detokenize{#1}}%
        \edef\reserved@a{%
      \endgroup
      \def\noexpand#1{%
        \ifx\reserved@a\reserved@b
           \noexpand\x@protect
           \noexpand#1%
        \fi
        \noexpand\protect
        \expandafter\noexpand\csname\@expl@cs@to@str@@N#1 \endcsname}%
      \noexpand\copy@kernel@robust@command
        \expandafter\noexpand\csname\@expl@cs@to@str@@N#1 \endcsname
        \expandafter\noexpand\csname\@expl@cs@to@str@@N#2 \endcsname}%
      \reserved@a}
    \long\def\copy@kernel@robust@command#1#2{%
      \robust@command@chk@safe#2%
        {\@if@newcommand#2%
           {\@copy@newcommand}%
           {\declare@commandcopy@let}}
        {\declare@commandcopy@let}%
      #1#2}
    \long\def\@if@newcommand#1{%
      \edef\reserved@a{%
        \noexpand\@protected@testopt
        \noexpand#1%
        \expandafter\noexpand\csname\@backslashchar\@expl@cs@to@str@@N#1\endcsname}%
      \edef\reserved@b{%
        \unexpanded\expandafter\expandafter\expandafter
          {\expandafter\@carcube#1{}{}{}\@nil}}%
      \ifx\reserved@a\reserved@b
        \expandafter\@firstoftwo
      \else
        \expandafter\@secondoftwo
      \fi}
    \long\def\@copy@newcommand#1#2{%
      \edef#1{\noexpand\@protected@testopt
        \noexpand#1%
        \expandafter\noexpand\csname\@backslashchar\@expl@cs@to@str@@N#1\endcsname
        \unexpanded\expandafter\expandafter\expandafter
          {\expandafter\@gobblethree#2}}%
      \expandafter
      \let\csname\@backslashchar\@expl@cs@to@str@@N#1\expandafter\endcsname
          \csname\@backslashchar\@expl@cs@to@str@@N#2\endcsname}
    \long\def\baren@copy@document#1#2{%
      \expandafter\let\csname\@expl@cs@to@str@@N#1 code\expandafter\endcsname
        \csname\@expl@cs@to@str@@N#2 code\endcsname
      \baren@copydocumentwrapper{#1}{#2}}
    """#

    // The kernel hook has copied the implementation with an ordinary
    // local let. Redirect just the scanner's forwarding token, retaining
    // the declared argument specification and its original defaults.
    func copyDocumentWrapper() throws {
        let name = try argument()
        guard name.count == 1 else { throw fail("Expected a single command name") }
        let destination = try definitionTarget(name[0])
        let source = try argument()
        guard source.count == 1, case .macro(var wrapper)? = getMeaning(source[0]),
              wrapper.isDocumentCommandWrapper, !wrapper.body.isEmpty else {
            throw fail("Expected a document command to copy")
        }
        var tokens = try wrapper.body.tokens(in: self)
        tokens[0] = controlToken((destination.name ?? "") + " code")
        wrapper.body = TeXMacroBody(tokens)
        wrapper.isDocumentCommandWrapper = true
        assign(destination, .macro(wrapper), global: false)
    }
}
