extension EngineJob {
    // The missing optional-argument marker is a token sequence, not a string.
    // Inspect it without expanding macros or invoking public branch helpers.
    static let explNoValuePredicateDefinitions = #"""
    \ExplSyntaxOn
    \long\def\tl_if_novalue_p:n#1{\baren@novaluepredicate{#1}}
    \ExplSyntaxOff
    """#
}
