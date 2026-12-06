# Expandable document-command fixtures

These fixtures exercise argument parsing and expansion of LaTeX's public document-command interfaces in `edef` and `write`, including protected and unprotected definitions.

The inputs cover New, Renew, Provide, and Declare expandable document commands; `m/s/o/O/t/d/D/r/R/+` argument forms; group locality; aliases; and defaults referring to other arguments. They do not establish support for every xparse argument form or arbitrary expl3 kernel initialization.

`next-hooks.tex` covers next-use hook registration and removal, additions during execution, re-registration, arguments, reversed hooks, and undeclared hooks. `metadata.tex` exercises named variant generation, expansion, whitespace checks, and ASCII string conversion used by metadata-related packages.

Expected `BAREN:` traces are fixed observations of the upstream implementation. Invalid definitions, missing required delimiters, and paragraphs in short arguments must produce diagnostics rather than being silently accepted. Full package loading and complete document output are separate compatibility questions.
