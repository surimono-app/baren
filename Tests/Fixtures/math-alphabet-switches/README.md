# Old-style font switches and math alphabets

These cases exercise the text and math branches of `\DeclareOldFontCommand`, nested selections, live aliases, the first dynamic group allocation, and both implicit and explicit argument boundaries. The two array rows include switches immediately before a closing brace.

Run `Tools/verify_math_alphabet_switches.py` with a release CLI, the matching Wasm module, and the fixed reference tree. Both profiles must match the original DVI geometry, the ordered `SYM=` trace and each other across Native and Wasm. The inputs contain no external paper or class sources.
