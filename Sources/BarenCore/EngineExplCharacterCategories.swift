// LaTeX3-derived definitions are adapted for Baren and remain under LPPL-1.3c-or-later.
// Original: l3token.dtx in l3kernel 2025-01-18.
// See Notices/LaTeX-command-format.md.
extension EngineJob {
    // Earlier format fragments install the setters they need during startup.
    // Fill in the remaining pairs without replacing any of those definitions.
    // Keep the argument intact for the current general setter.
    static let explCharacterCategoryDefinitions = #"""
    \ExplSyntaxOn
    \cs_new_protected:Npn\char_set_catcode_escape:N#1{\char_set_catcode:nn{`#1}{0}}
    \cs_new_protected:Npn\char_set_catcode_group_begin:N#1{\char_set_catcode:nn{`#1}{1}}
    \cs_new_protected:Npn\char_set_catcode_group_end:N#1{\char_set_catcode:nn{`#1}{2}}
    \cs_new_protected:Npn\char_set_catcode_end_line:N#1{\char_set_catcode:nn{`#1}{5}}
    \cs_new_protected:Npn\char_set_catcode_parameter:N#1{\char_set_catcode:nn{`#1}{6}}
    \cs_new_protected:Npn\char_set_catcode_ignore:N#1{\char_set_catcode:nn{`#1}{9}}
    \cs_new_protected:Npn\char_set_catcode_comment:N#1{\char_set_catcode:nn{`#1}{14}}
    \cs_new_protected:Npn\char_set_catcode_invalid:N#1{\char_set_catcode:nn{`#1}{15}}
    \cs_new_protected:Npn\char_set_catcode_escape:n#1{\char_set_catcode:nn{#1}{0}}
    \cs_new_protected:Npn\char_set_catcode_group_begin:n#1{\char_set_catcode:nn{#1}{1}}
    \cs_new_protected:Npn\char_set_catcode_group_end:n#1{\char_set_catcode:nn{#1}{2}}
    \cs_new_protected:Npn\char_set_catcode_math_toggle:n#1{\char_set_catcode:nn{#1}{3}}
    \cs_new_protected:Npn\char_set_catcode_alignment:n#1{\char_set_catcode:nn{#1}{4}}
    \cs_new_protected:Npn\char_set_catcode_end_line:n#1{\char_set_catcode:nn{#1}{5}}
    \cs_new_protected:Npn\char_set_catcode_parameter:n#1{\char_set_catcode:nn{#1}{6}}
    \cs_new_protected:Npn\char_set_catcode_math_superscript:n#1{\char_set_catcode:nn{#1}{7}}
    \cs_new_protected:Npn\char_set_catcode_math_subscript:n#1{\char_set_catcode:nn{#1}{8}}
    \cs_new_protected:Npn\char_set_catcode_ignore:n#1{\char_set_catcode:nn{#1}{9}}
    \cs_new_protected:Npn\char_set_catcode_space:n#1{\char_set_catcode:nn{#1}{10}}
    \cs_new_protected:Npn\char_set_catcode_letter:n#1{\char_set_catcode:nn{#1}{11}}
    \cs_new_protected:Npn\char_set_catcode_other:n#1{\char_set_catcode:nn{#1}{12}}
    \cs_new_protected:Npn\char_set_catcode_comment:n#1{\char_set_catcode:nn{#1}{14}}
    \cs_new_protected:Npn\char_set_catcode_invalid:n#1{\char_set_catcode:nn{#1}{15}}
    \ExplSyntaxOff
    """#
}
