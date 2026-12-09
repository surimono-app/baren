# Page goal and page shrink fixtures

This family preserves 26 distinct original-engine inputs. Running both the standard and DVI profiles produces 52 profile observations; it does not increase the input denominator.

| Original result and Baren scope | Inputs |
| --- | ---: |
| Original-valid inputs in the implemented finite scope | 18 |
| Original-valid inputs with explicit unsupported boundaries | 3 |
| Inputs rejected by the original engine | 5 |
| Total distinct inputs | 26 |

The first 17 inputs preserve the R37 page-shrink and page-goal observations. Seven further inputs cover paragraph-start glue, empty paragraphs, assignments from internal boxes, pending glue when standard output resumes, two explicit boundaries, and topskip shrink in empty clearpage and right-column output. Two final inputs preserve the original box-callback effects during direct shipout as explicit unsupported boundaries. All earlier inputs and observations remain unchanged.

`expected.json` pins each input SHA-256, the original exit status, exact trace, diagnostics, and original LaTeX/l3kernel source hashes. The original runtime must use the logical profile path `/tmp/baren-reference/039/profile` and format SHA-256 `c7f8ac067a11418aac3b0b64c808facca6aca1b01df0a8d546716d39a0099835`. A relocated verified profile can be mounted at that path in a private namespace. Do not replace the format check or regenerate expectations from Baren output.

## Scope and boundaries

The positive inputs cover direct assignments and reads of `pagegoal` and `pageshrink`, saved aliases, grouping and `globaldefs`, `afterassignment`, contribution timing, output snapshots, and reset. Assigning `pageshrink` changes breakpoint evaluation while preserving the actual glue nodes used to pack the output box.

Five preserved positive inputs use direct `shipout` from a single-column explicit output routine. This finite path ships an already packed `box` or `copy` at the backend origin, preserves delayed-operation ownership, and does not substitute standard `@outputpage`, add class heads, or advance the LaTeX page counter. Reader page overrides, nonempty box callbacks or unsupported shipout hooks, nonstandard backend origins, pending assignment callbacks, and nonzero `globaldefs` remain explicit boundaries. General custom output, nonempty native-page handoff, and complete longtable documents are not accepted by this family.

Page-counter preservation refers to the live TeX register and trace/write observations. The existing Classic DVI exporter still writes a serial physical-page number into BOP counter0; this family does not establish byte-for-byte DVI equality or equality of the complete BOP counter array.

`pagegoal/boundary/insertion-only.tex` is valid in the original engine. Baren rejects assignment before the first ordinary box on a native page containing only insertions; this is tracked separately from original-invalid input. The five original-invalid inputs cover arithmetic assignment targets, dimension overflow, and infinite shrink in vertical or paragraph glue.

`shipout/boundary/everyhbox.tex` and `everyvbox.tex` are also original-valid. The original first-page backend declarations create observable boxes: these inputs report two hbox callbacks or one vbox callback between the before/after messages. The finite adapter conservatively rejects nonempty box callbacks instead of omitting them.

The neighboring `page-state-scope` directory contains one supplementary original scope regression. It checks that a local assignment in the empty clearpage entry is restored before the right column physically ships, and that the final empty clearpage leaves one dead cycle. Its Swift test runs both profiles; this supplementary input is separate from the 26-input external-verifier denominator.

## Verification

Use one identified Native/Wasm compiler pair and the pinned original profile:

```sh
python3 Tools/verify_page_state_primitives.py \
  --cli /path/to/baren \
  --wasm /path/to/baren.wasm \
  --texmf-dist /tmp/baren-reference/039/profile \
  --keep /path/to/fresh-page-state-work
```

The verifier runs the unchanged article inputs in both compiler profiles, compares original traces and DVI glyph/rule positions at 0 sp with structure checks, and compares the complete Native/Wasm document and auxiliary data. Rejection cases also require full diagnostic parity after only the executable prefix and known entry-file relocation are normalized. It reports supported valid cases, unsupported valid cases, and original rejections separately. A successful family result is finite-feature evidence, not acceptance of a complete longtable manuscript or the Reader contract for direct shipout.
