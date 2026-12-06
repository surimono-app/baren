// LaTeX3-derived definitions and adapter construction retain LPPL-1.3c-or-later.
// Originals: l3expan.dtx and l3basics.dtx in l3kernel 2025-01-18,
// expl3-code.tex SHA-256 7e765c50730451ddf9f1d4dec8a167ba6a3af567325caacb6a74cde3e1e1cab7.
// See Notices/LaTeX-command-format.md. Reuse the existing protected f
// continuation and romannumeral scanner; f is not full e expansion.
extension EngineJob {
    static let explFExpansionDefinitions = #"""
    \ExplSyntaxOn
    % Keep the original saved primitive tokens in the protection helpers.
    % A newly generated adapter takes one expansion of the current helper.
    \long\def\exp_not:c#1{\exp_after:wN\exp_not:N\cs:w#1\cs_end:}
    \long\def\exp_not:o#1{\__kernel_exp_not:w\exp_after:wN{#1}}
    \long\def\exp_not:e#1{\__kernel_exp_not:w\tex_expanded:D{{#1}}}
    % These adapters are predefined by the original format. They must exist
    % before user code can change exp_not:f and request a function variant.
    \long\def\exp_args:NNf#1#2#3{\exp_after:wN #1\exp_after:wN #2\exp_after:wN {\exp:w \exp_end_continue_f:w #3}}
    \long\def\exp_args:Ncf#1#2#3{\exp_after:wN #1\cs:w #2\exp_after:wN \cs_end: \exp_after:wN {\exp:w \exp_end_continue_f:w #3}}
    \long\def\exp_args:Nnf#1#2#3{\tex_expanded:D {\exp_not:N #1{\exp_not:n {#2}}{\__kernel_exp_not:w \exp_after:wN {\exp:w \exp_end_continue_f:w #3}}}}
    \long\def\exp_args:Nof#1#2#3{\tex_expanded:D {\exp_not:N #1{\__kernel_exp_not:w \exp_after:wN {#2}}{\__kernel_exp_not:w \exp_after:wN {\exp:w \exp_end_continue_f:w #3}}}}
    \long\def\exp_args:Nfo#1#2#3{\tex_expanded:D {\exp_not:N #1{\__kernel_exp_not:w \exp_after:wN {\exp:w \exp_end_continue_f:w #2}}{\__kernel_exp_not:w \exp_after:wN {#3}}}}
    \long\def\exp_args:Nff#1#2#3{\tex_expanded:D {\exp_not:N #1{\__kernel_exp_not:w \exp_after:wN {\exp:w \exp_end_continue_f:w #2}}{\__kernel_exp_not:w \exp_after:wN {\exp:w \exp_end_continue_f:w #3}}}}
    \long\def\exp_args:NNcf#1#2#3#4{\tex_expanded:D {\exp_not:N #1\exp_not:N #2\exp_after:wN \exp_not:N \cs:w #3\cs_end: {\__kernel_exp_not:w \exp_after:wN {\exp:w \exp_end_continue_f:w #4}}}}
    \long\def\exp_args:Nnnf#1#2#3#4{\tex_expanded:D {\exp_not:N #1{\exp_not:n {#2}}{\exp_not:n {#3}}{\__kernel_exp_not:w \exp_after:wN {\exp:w \exp_end_continue_f:w #4}}}}
    \long\def\exp_args:Nnff#1#2#3#4{\tex_expanded:D {\exp_not:N #1{\exp_not:n {#2}}{\__kernel_exp_not:w \exp_after:wN {\exp:w \exp_end_continue_f:w #3}}{\__kernel_exp_not:w \exp_after:wN {\exp:w \exp_end_continue_f:w #4}}}}
    \long\def\exp_args:Noof#1#2#3#4{\tex_expanded:D {\exp_not:N #1{\__kernel_exp_not:w \exp_after:wN {#2}}{\__kernel_exp_not:w \exp_after:wN {#3}}{\__kernel_exp_not:w \exp_after:wN {\exp:w \exp_end_continue_f:w #4}}}}
    \long\def\exp_args:Nffo#1#2#3#4{\tex_expanded:D {\exp_not:N #1{\__kernel_exp_not:w \exp_after:wN {\exp:w \exp_end_continue_f:w #2}}{\__kernel_exp_not:w \exp_after:wN {\exp:w \exp_end_continue_f:w #3}}{\__kernel_exp_not:w \exp_after:wN {#4}}}}

    \ExplSyntaxOff
    """#

    func defineFrontExpansionArgumentAdapter(_ name: TeXToken, bases: [Character], prefix: [Character], last: Int) throws {
        let marker = TeXToken(symbol: .character("#", 6), point: point)
        func parameter(_ number: Int) -> [TeXToken] { [marker] + symbolList(String(number), point) }
        var call = [controlToken("exp_not:N")] + parameter(1)
        for index in 0...last {
            let argument = parameter(index + 2)
            switch (bases[index], prefix[index]) {
            case ("N", "N"):
                call += [controlToken("exp_not:N")] + argument
            case ("n", "n"):
                call += braceKeyArgument([controlToken("exp_not:n")] + braceKeyArgument(argument))
            case ("N", "c"):
                call += try captureArgumentProtection("c", argument: argument)
            case ("n", "x"):
                call += braceKeyArgument(argument)
            case ("n", let conversion) where "eofVv".contains(conversion):
                call += braceKeyArgument(try captureArgumentProtection(String(conversion), argument: argument))
            default:
                throw fail("Unsupported expl3 variant: " + String(bases) + " to " + String(prefix))
            }
        }
        let usesDefinition = prefix[...last].contains("x")
        let body = [controlToken(usesDefinition ? "use:x" : "tex_expanded:D")] + braceKeyArgument(call)
        try validateBody(body, parameters: last + 2)
        let adapter = TeXMacro(prefix: [], delimiters: Array(repeating: [], count: last + 2), body: body,
                               optionalFirst: nil, isLong: true, isProtected: usesDefinition)
        assign(name.symbol, .macro(adapter), global: true)
    }

    private func captureArgumentProtection(_ conversion: String, argument: [TeXToken]) throws -> [TeXToken] {
        // The original one-go generator takes exactly one expansion of
        // exp_not:<type> now. Its replacement retains the current continuation
        // and saved primitive tokens for use when the adapter is later called.
        let helper = controlToken("exp_not:" + conversion)
        return try scanArgument([helper] + braceKeyArgument(argument)) {
            let first = try take("argument protection helper")
            var replacement: [TeXToken] = []
            if !(try expandOne(first)) { replacement.append(first) }
            var groupDepth = 0
            while let token = try raw() {
                replacement.append(token)
                if token.symbol.category == 1 { groupDepth += 1 }
                if token.symbol.category == 2 { groupDepth -= 1 }
                guard groupDepth >= 0 else { throw fail("Unbalanced group in expl3 argument protection") }
                guard replacement.count <= 250_000 else { throw fail("Argument adapter expansion is too large") }
            }
            // Primitive replacements such as string can turn an opening
            // brace into an ordinary character while leaving its closing
            // brace. A direct host registration must not bypass the original
            // definition scanner's group validation.
            guard groupDepth == 0 else { throw fail("Unbalanced group in expl3 argument protection") }
            return replacement
        }
    }
}
