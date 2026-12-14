# Copies of LaTeX commands

The inputs were written for Baren. They exercise ordinary, protected,
optional, robust and document commands, register identity, local restoration,
the copy hook extended by a package, and font kerns and ligatures next to an
argument scanner. They use the original article class and Computer Modern.

`expected.json` fixes the input digests, original engine and format, metric
files, selected diagnostic lines and original DVI observations. The
`negative` inputs are rejected by the original engine. They must stop in
Baren as well. Run `Tools/verify_command_copy.py` with the pinned reference
profile for original, Native, DVI re-export and optional Wasm comparison.
