# Finite floating-point literals

These inputs were run with pdfTeX 1.40.26, LaTeX 2024-11-01 patch level 2 and l3kernel 2025-01-18 before the corresponding native comparisons. `expected.json` records the original exit code, diagnostic trace, source hashes and each unchanged input hash.

The supported scope is finite scalar literals and their decimal representation. It includes sixteen significant decimal digits with ties-to-even rounding, signed zero, scientific notation, the original token representation, the normalized exponent boundary, grouping and `globaldefs`, protected assignments, saved aliases, current parser/setter/decimal helpers, space aliases and character-code comparisons. Expanded token-list constants are included because real packages use them to prepare numeric values and package metadata.

The explicit exponent is scanned within the TeX integer range before checking the normalized floating-point exponent. A zero keeps its sign even when a valid explicit exponent is far outside the nonzero floating-point range. Rounding uses decimal digits and includes a nonzero digit hundreds of places beyond the retained precision.

General arithmetic, functions, tuples, nonfinite values and configurable overflow/underflow handling remain unsupported. The bounded adapter accepts at most 25,000 expanded literal characters; that resource limit is not a limit of the original floating-point parser. Generic extensible type dispatch is outside this finite-scalar interface.

Classification comes from the recorded original outcome and the verifier's explicit boundaries, not a filename prefix. In particular, converting infinity or NaN to decimal is also rejected by the pinned original engine; underflow is accepted as zero by the original and is explicitly unsupported here.

Run `Tools/verify_expl_fp_literals.py` with `--cli`, `--texmf-dist` and optionally `--wasm`. It repeats the original observations, checks the frozen bytes, compares physical DVI fields for supported inputs, and compares native/Wasm document and auxiliary outputs when a module is supplied. The original article class is used in this comparison; the Swift unit tests substitute a small class to isolate expansion behavior.
