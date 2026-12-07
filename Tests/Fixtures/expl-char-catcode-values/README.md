# Category-code queries and tokenization

These inputs compare the original `char_value_catcode:n` wrapper with pdfTeX using the pinned LaTeX 2024-11-01 and l3kernel 2025-01-18 sources. The query is expandable and long. It uses the current `int_eval:n` and `tex_catcode:D` meanings while `tex_the:D` retains its saved primitive meaning when the public `the` command is replaced.

The package-style save/restore fixture covers the query used by `chemformula` when saving its input categories. Reading a category does not perform an assignment or consume a pending assignment callback. The tests also distinguish already scanned tokens from characters read after a category change; physical DVI comparisons cover newly created spaces, superscripts and control-sequence names.

`expected.json` records input hashes, original exit statuses, traces and errors. The negative character code is rejected by the original engine and is counted separately from successful physical output. Existing category-setting fixtures and their expected results remain unchanged. These small inputs do not establish complete package or manuscript support.
