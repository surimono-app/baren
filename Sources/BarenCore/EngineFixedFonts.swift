// LaTeX-derived definitions are adapted for Baren and remain under LPPL-1.3c-or-later.
// See Notices/LaTeX-command-format.md for original sources, changes, and maintenance.
// latex.ltx (2024-11-01 PL2): a fixed NFSS declaration saves the physical
// font selected now. Invoking that control later must not change NFSS's
// requested family, size, baseline, or the selected font in an outer group.
extension EngineJob {
    static let fixedFontDefinitions = #"""
    \newif\ifmath@fonts \math@fontstrue
    \def\baren@declarefixedtextfont#1#2#3#4#5#6{%
      \begingroup
        \math@fontsfalse
        \every@math@size{}%
        \fontsize{#6}\z@
        \usefont{#2}{#3}{#4}{#5}%
        \baren@capturefixedtextfont{#1}%
      \endgroup}
    """#

    func expandFixedTextFontDeclaration() throws {
        try checkGlobalDefinitionsSupport(for: "DeclareFixedFont")
        guard fontProfile == .computerModern else {
            throw fail("Fixed NFSS text fonts require the computer-modern font profile")
        }
        // Let the ordinary non-long macro scan all six arguments and execute
        // its assignments. This preserves hooks, redefined usefont, and the
        // first assignment which consumes a pending afterassignment token.
        try push([controlToken("baren@declarefixedtextfont")])
    }

    func captureFixedTextFont() throws {
        try checkGlobalDefinitionsSupport(for: "DeclareFixedFont")
        // The final original operation is global/expandafter/let/the/font.
        // These primitives are not interpreted by this compact capture path;
        // do not silently ignore a document's replacement of that protocol.
        for name in ["global", "expandafter", "let", "the", "font"] {
            guard primitiveName(controlToken(name)) == name else {
                throw fail("Fixed font capture with a redefined \\" + name + " is unsupported")
            }
        }
        let tokens = try argument(allowParagraph: false)
        guard tokens.count == 1 else { throw fail("Expected one fixed font control sequence") }
        let target = try definitionTarget(tokens[0])
        if state.font.isNull {
            assign(target, .alias(.control("nullfont")), global: true)
        } else {
            let selected = try selectedTextFont()
            _ = try physicalFont(selected.name)
            assign(target, .textFont(FontInstance(name: selected.name, size: selected.size)), global: true)
        }
        try finishAssignment()
    }
}
