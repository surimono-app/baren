// LaTeX-derived definitions are adapted for Baren and remain under LPPL-1.3c-or-later.
// See Notices/LaTeX-command-format.md for original sources, changes, and maintenance.
extension EngineJob {
    // Encoding selection changes text-command dispatch independently of the
    // physical font. hyperref uses PU/PD1 this way while building PDF strings.
    // Keep these as macros: packages save, redefine and inspect their meanings.
    static let fontEncodingDefinitions: String = {
        var definitions = #"""
        \def\@@enc@update{%
          \expandafter\let\csname\cf@encoding-cmd\endcsname\@changed@cmd
          \expandafter\let\csname\f@encoding-cmd\endcsname\@current@cmd
          \default@T
          \csname T@\f@encoding\endcsname
          \csname D@\f@encoding\endcsname
          \let\enc@update\relax
          \let\cf@encoding\f@encoding}
        \let\enc@update\@@enc@update
        \def\@current@cmd#1{%
          \ifx\protect\@typeset@protect
            \@inmathwarn#1%
          \else\noexpand#1\expandafter\@gobble\fi}
        \def\@changed@cmd#1#2{%
          \ifx\protect\@typeset@protect
            \@inmathwarn#1%
            \expandafter\ifx\csname\cf@encoding\string#1\endcsname\relax
              \expandafter\ifx\csname ?\string#1\endcsname\relax
                \expandafter\def\csname ?\string#1\endcsname{\TextSymbolUnavailable#1}%
              \fi
              \global\expandafter\let\csname\cf@encoding\string#1\expandafter\endcsname
                \csname ?\string#1\endcsname
            \fi
            \csname\cf@encoding\string#1\expandafter\endcsname
          \else\noexpand#1\fi}
        \def\TextSymbolUnavailable#1{\@latex@error{Command \protect#1 unavailable in encoding \cf@encoding}\@eha}
        \def\@inmathwarn#1{\ifmmode\@latex@warning{Command \protect#1 invalid in math mode}\fi}
        """#
        for encoding in formatEncodings + ["?"] {
            definitions += "\n\\expandafter\\let\\csname " + encoding + "-cmd\\endcsname\\@changed@cmd"
        }
        return definitions
    }()

    func updateEncodingRequest() {
        let name = sameMeaning(controlToken("f@encoding"), controlToken("cf@encoding")) ? "relax" : "@@enc@update"
        assign(.control("enc@update"), getMeaning(controlToken(name)) ?? .alias(.control(name)), global: false)
    }
}
