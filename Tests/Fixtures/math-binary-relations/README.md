# Binary symbols, relations and stacked annotations

The ten cases cover the supplementary binary and relation commands from the fixed CM format. The `SYM=` trace records the math class, family and slot as observed by the original format. Local redefinitions, saved commands, aliases, scripts, `\stackrel` annotations and the AMS case also check placement in context.

Run `Tools/verify_math_binary_relations.py` with the release CLI, matching Wasm module and pinned TeX tree. Both the standard profile and the classic DVI profile must match the reference and the complete portable document and auxiliary output.
