// The default (untagged) kernel targets are ordinary document commands.
// Hyperref may replace them later; this does not create a PDF destination.
// Derived from ltmeta.dtx in the pinned LaTeX format, LPPL-1.3c-or-later.
// See Notices/LaTeX-command-format.md.
// Positive globaldefs has unmodeled document-command helper lifetimes. Keep
// it an explicit boundary, including calls through a saved command alias.
// Check after the first mode operation: that unexpandable token finishes a
// preceding numeric assignment such as \globaldefs=1\MakeLinkTarget{table}.
extension EngineJob {
    static let kernelLinkTargetDefinitions = #"""
    \ExplSyntaxOn
    \NewDocumentCommand\MakeLinkTarget{sO{}m}{%
      \ifvmode
        \special{}%
      \else
        \@savsf\spacefactor
        \smash{}%
        \spacefactor\@savsf
      \fi
      \ifnum\globaldefs>0\relax
        \errmessage{MakeLinkTarget~with~positive~globaldefs~is~unsupported}%
      \fi
      \IfBooleanTF{#1}
        {\tl_gset:Ne\@currentHref{#3}}
        {\int_gincr:N\g__kernel_target_int
         \tl_gset:Ne\@currentHref{target*.\int_use:N\g__kernel_target_int}}
      \UseTaggingSocket{recordtarget}}
    \ExplSyntaxOff
    \NewDocumentCommand\LinkTargetOn{}{}
    \NewDocumentCommand\LinkTargetOff{}{}
    \NewDocumentCommand\NextLinkTarget{m}{}
    """#
}
