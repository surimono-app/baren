# Balanced columns

The command patterns in `ColumnBalanceOutput.swift` are adapted from
[balance 4.3](https://ctan.org/pkg/balance) by Patrick W. Daly, dated
1999-02-23. The reference `balance.sty` has SHA-256
`063690ff413626e220816e86b5b48ab37c169995d9d0a39b2dbf5278718a9163`.
The [preprint distribution](https://ctan.org/pkg/preprint) includes
the original source and documentation.

Baren checks the structure of the active commands. It measures a
forced first-column break, splits the retained nodes, and moves the
existing paint with the original deferred operations. The test driver
supplies the two command bodies to a minimal class. This implementation
does not distribute the generated style file.

The original is copyright 1993–1999 Patrick W. Daly and licensed under
the LaTeX Project Public License version 1 or later. The Baren project
maintains these adaptations under the
[LaTeX Project Public License 1.3c or later](LPPL-1.3c.tex).
