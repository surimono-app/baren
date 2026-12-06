# Cross-module meta keys

These new inputs retain observations from pdfTeX with LaTeX 2024-11-01 patch level 2 and l3kernel 2025-01-18. `expected.json` records the exact input hashes and the original DVI-mode exit status, trace, and error lines. Both original DVI and PDF modes were observed separately; normal-input traces and all exit statuses agreed. The PDF engine also prints its standard fatal-output trailer after rejected inputs.

The inputs separate declaration from use, explicit parameter substitution from fixed forwarding, literal module tokens from value expansion, local redefinition, saved/current code meanings, current public definition/parser helpers, active delimiters, nested unknown-key collection, choice state, and recoverable error handlers. The load-time replacement example preserves the pattern used by chemformula without changing or bypassing its error path.

Nonzero `globaldefs` and pending assignment callbacks in the ordinary declaration/application adapter remain explicit boundaries. A declaration helper that changes either state before native validation/default metadata also stops explicitly. Returned-key collection has its own observed state behavior. The malformed-property inputs and attempts to apply a still-required key from its current declaration helper are rejected by the original engine. The verifier keeps original-valid unsupported inputs separate from those original rejections.

The existing Template and key-query input/expectation files are unchanged. Package initialization and complete chemformula formula rendering are separate acceptance conditions.
