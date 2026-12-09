# Package-level LaTeX command definitions

Some packages call the kernel's `new@command` entry directly after selecting
their own assignment prefix. For example, `listings` uses a global prefix when
constructing an environment. Calling Baren's public `newcommand` adapter from
that entry would lose the package's prefix and current helper definitions.

Baren therefore installs the ordinary `ltdefns.dtx` definitions of
`new@command` and `@newcommand`. They continue through the existing
`@testopt`, `@argdef`, `@xargdef`, and `@yargdef` definitions. Saved aliases
retain their dispatcher body while helper names are looked up when used.

The fixed inputs cover zero and positional arguments, optional defaults,
empty and grouped options, local and global definitions, replacement of the
optional-definition helper, a saved dispatcher, paragraph arguments and
positive/negative `globaldefs`. Invalid names, duplicate definitions and a
paragraph passed to a short command remain diagnostic cases.

`expected.json` records original-engine traces and physical DVI observations
using the pinned LaTeX 2024-11-01 PL2 format. `KernelNewCommandTests` checks the
traces in both engine profiles. `Tools/verify_kernel_new_command.py` compares
the supported complete pages at 0 sp and, when supplied a Wasm module, compares
the entire document and auxiliary output or the complete stopped diagnostic.

These cases establish a finite kernel interface. They do not establish full
support for `listings` or every package that uses command-definition helpers.
The adapted LaTeX definitions retain LPPL 1.3c or later; see
`Notices/LaTeX-command-format.md`.
