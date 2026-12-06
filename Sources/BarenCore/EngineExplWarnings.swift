// LaTeX3-derived definitions are adapted for Baren and remain under LPPL-1.3c-or-later.
// Original: l3msg in l3kernel 2025-01-18.
// See Notices/LaTeX-command-format.md for original sources and maintenance.
extension EngineJob {
    func emitExplWarning() throws {
        guard afterAssignmentToken == nil else {
            throw fail("Pending afterassignment is unsupported for expl3 warnings")
        }
        let text = try diagnosticText(typeout: false, expandWhileScanning: true)
        let previousNewlineCharacter = state.newLineCharacter
        state.newLineCharacter = 10
        defer { state.newLineCharacter = previousNewlineCharacter }
        // Retain the regular transcript byte limit. Canonical warning text is
        // one message; upstream terminal-width wrapping is presentation only.
        try recordTranscript(transcriptLine(text))
    }

    static let explWarningDefinitions = #"""
    \ExplSyntaxOn
    \protected\long\def\msg_warning:nnnnnn#1#2#3#4#5#6{%
      \use:e{\exp_not:n{\baren@messagewarning{#1}{#2}}%
        {\tl_to_str:n{#3}}{\tl_to_str:n{#4}}{\tl_to_str:n{#5}}{\tl_to_str:n{#6}}}}
    \protected\long\def\msg_warning:nnnnn#1#2#3#4#5{\msg_warning:nnnnnn{#1}{#2}{#3}{#4}{#5}{}}
    \protected\long\def\msg_warning:nnnn#1#2#3#4{\msg_warning:nnnnnn{#1}{#2}{#3}{#4}{}{}}
    \protected\long\def\msg_warning:nnn#1#2#3{\msg_warning:nnnnnn{#1}{#2}{#3}{}{}{}}
    \protected\long\def\msg_warning:nn#1#2{\msg_warning:nnnnnn{#1}{#2}{}{}{}{}}
    \cs_generate_variant:Nn\msg_warning:nnn{nnV,nne,nnx}
    \cs_generate_variant:Nn\msg_warning:nnnn{nnVV,nnVn,nnnV,nnne,nnnx,nnee,nnxx}
    \cs_generate_variant:Nn\msg_warning:nnnnn{nnnee,nnnxx,nneee,nnxxx}
    \cs_generate_variant:Nn\msg_warning:nnnnnn{nneeee,nnxxxx}
    \protected\long\def\baren@messagewarning#1#2#3#4#5#6{%
      \msg_if_exist:nnTF{#1}{#2}
        {\baren@emitwarning{\str_if_eq:nnTF{#1}{LaTeX}{LaTeX}{Package~#1}~Warning:~%
          \use:c{\c__msg_text_prefix_tl#1/#2}{#3}{#4}{#5}{#6}}}
        {\errmessage{LaTeX~Error:~Unknown~message~'#2'~for~module~'#1'.}}}
    \ExplSyntaxOff
    """#
}
