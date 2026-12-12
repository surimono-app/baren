# Contribution timing on the outer page

The page builder can consume the spacing before a paragraph command even when the command produces no line. The glue remains in the physical list. The register snapshot used for page selection can change independently through a direct assignment to `\pageshrink`.

* `skip-and-par` distinguishes pending skips from processed ones, including a second skip and an assignment in a group.
* `depth-and-kern` follows the held depth after a rule and a final kern waiting for lookahead.
* `inside-paragraph` checks the paragraph skip at entry, after an empty paragraph and during a line.
* `section-and-group` reads the outer totals inside a box and after a heading.
* `at-page-edge` and `repeated-head` check actual page breaks, including headers and footers in a multi-page table.

* `after-float` reads the outer registers from inside the figure, then checks the net in-text skip immediately after placement.
* `returned-glue` and `returned-kern` read the prefix produced by a custom output routine before the next source paragraph.
* `mark-after-kern` checks lookahead through a mark and a special.

Run `Tools/verify_page_contribution_timing.py` with `--cli`, `--texmf-dist` and `--wasm`. The verifier checks the frozen bytes, original traces in scaled points and the positions on every page in the standard and explicit DVI profiles. The reference uses the two-pass physical comparison for table widths. The compact Swift tests use substitute article defaults for the three class-independent timing probes and check the two-page split. This suite does not certify arbitrary output routines or remove the diagnostic for total reads after deferred custom-output contributions.
