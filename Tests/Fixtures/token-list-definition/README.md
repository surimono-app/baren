# Token-register-to-definition execution

These 18 fixtures check the token-preserving assignment pattern used by the
final PGF key-space helper. Seven inputs retain previously frozen observations;
eleven add live-definition, assignment-order, expansion-only, parameter-token,
and rejection cases. The denominator is **14 original-valid, trace-only inputs
and 4 original-rejected inputs**.

The valid inputs intentionally produce no pages. Their acceptance requires the
exact original trace, explicitly empty output, and the complete Native/Wasm
document and auxiliary data. This family does not certify glyph coordinates,
physical PDF output, arbitrary PGF key syntax, or full PGFPlots manuscripts.

## Execution rule

In ordinary execution, the compiler may directly perform the two assignments
of a live three-argument macro whose complete replacement has this exact form:

```tex
\storedtoks{#1}\edef#3{\the\storedtoks}
```

The argument scanners remain the ordinary TeX scanners. The first token must
currently mean a numbered token register, and `\edef` and `\the` must retain
their original primitive meanings. Eligibility follows the live replacement
tokens, not the macro name or input filename. Earlier space-trimming helpers,
path splitting, and key handlers continue to run normally.

The direct path avoids constructing a replacement containing the payload and
then scanning that generated group again for the register assignment. It keeps
token categories, groups, protection flags, spelling, and source locations, and
quotes literal parameter tokens as `\the` does inside `\edef`. Newly produced
definition tokens remain subject to the existing allocation cap. The execution,
allocation, frame, cancellation, and input limits are unchanged.

Expansion-only calls, including one-step expansion, retain the original token
stream and do not perform either assignment early. Pending `\afterassignment`,
nonzero `\globaldefs`, prefixes, outer or protected definitions, alignment and
output-packing contexts, and calls near frame/depth limits use the ordinary
path. A changed helper body, changed primitive meaning, invalid destination, or
oversized payload also preserves the original execution and diagnostics.

## Fixture coverage

| Group | Inputs | Observation |
| --- | ---: | --- |
| Existing finite key fixtures | 7 | Empty/default values, relative and absolute paths, grouped delimiters, inner and outer spaces, space categories, helper scope, and live path splitting |
| Live final helper and token register | 2 | Wrapper call count and the current register's retained contents |
| Assignment hook, globaldefs, and one-step expansion | 3 | Intervening assignment effects, group lifetime, and deferred execution |
| Literal parameters and redefined edef | 2 | Parameter quoting and the current primitive meaning |
| Rejected inputs | 4 | Invalid definition target, paragraph in a non-long argument, outer argument, and unknown key |

`expected.json` pins every input byte hash, exact trace, original exit code, and
original error line. Trailing spaces in trace records are significant.

## Original engine and replay

The observations use the fixed reference039 profile at
`/tmp/baren-reference/039/profile`. Its generated format SHA-256 is
`c7f8ac067a11418aac3b0b64c808facca6aca1b01df0a8d546716d39a0099835`.
The expectation file also pins the PGF key and LaTeX source files used by the
reference run. Mount the verified profile at this exact path for replay.

```sh
python3 Tools/verify_token_list_definition.py \
  --cli /path/to/baren \
  --wasm /path/to/baren.wasm \
  --texmf-dist /tmp/baren-reference/039/profile \
  --keep /path/to/new-evidence
```

For the four rejections, the verifier compares the complete Native/Wasm
diagnostic after removing the executable prefixes and normalizing the recorded
fixture entry-path relocation. Error text, line and column, and the complete
call stack remain part of that comparison.

`TokenListDefinitionTests` separately compares the direct and ordinary engine
paths, including token/source-location identity, allocation limits, deferred
execution, and invalid-target side effects. A long-payload case verifies that
actual charged work is removed. Reduced work at a fixed semantic checkpoint
does not imply a runtime speed improvement or completion of manuscripts that
still reach the unchanged execution limit.
