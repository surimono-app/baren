# Standard table diagnostic switches

These fixtures preserve `__tbl_trace:n`, `DebugTablesOn`, and `DebugTablesOff` from `lttagging.dtx` in LaTeX2e 2024-11-01 patch level 2. The pinned source hash and original observations are in `expected.json`.

The default trace is an alias of `use_none:n`, so it consumes its argument without expanding it. Enabling and disabling trace take the current meanings of `typeout` and `use_none:n` through the current `cs_set_eq:NN`. The tests observe both captured meanings and later changes, saved switches, group restoration, pending assignment callbacks, and `globaldefs`.

The switches are ordinary macros. In an expanded definition the protected setter remains, but its operands can still expand. With trace disabled, its discard meaning consumes the following output/discard helper and leaves only the setter token. The fixtures retain that original behavior. They also check enabling an already enabled trace in an expanded definition and replaying the resulting complete assignment.

The suite has 9 original-valid cases. One executes trace between alignment rows through `everycr` and `noalign`; all successful outputs compare with original DVI and full Native/Wasm document and auxiliary data. This finite diagnostic scope does not certify longtable pagination, tagged-table support, or all kernel table helpers.

```sh
python3 Tools/verify_table_trace.py \
  --cli /path/to/baren \
  --wasm /path/to/baren.wasm \
  --texmf-dist /path/to/pinned/texmf-dist \
  --keep /path/to/new-evidence
```
