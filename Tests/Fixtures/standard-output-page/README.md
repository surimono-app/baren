# Standard output-page observations

These fixed inputs are compared with the pinned LaTeX/pdfTeX format in DVI and PDF modes. The verifier separately compares physical DVI drawing, state traces, empty output, original rejection and explicit unsupported inputs. Existing margin-note inputs retain their original bytes; an existing paper-size probe is not injected twice.

The supported profile executes state-only wrappers around an already packed physical page. It preserves current and saved aliases, before/first-page/generic/after hook order, next-use queues, grouping, delayed writes and counter callbacks. It does not implement arbitrary shipout replacement or the complete original output macro token body. Unsupported assignment continuations and output changes must fail explicitly. The warning fixtures compare the number of configuration warnings as well as the state trace; they do not claim identical console line wrapping.

The state adapter follows the supported kernel paragraph, list, language, active-character and protection resets. Replacements of guarded reset helpers remain explicit boundaries. The unchanged `wrapfig-load-only.tex` replaces `@arrayparboxrestore` and currently belongs to the original-valid unsupported set; this corpus does not establish general wrapfig support.

The unchanged single-note and three-page two-sided marginnote inputs compare their final drawing after consecutive original runs. `referencePasses` records that run count, and `passObservations` retains each original trace and auxiliary file. Native output must converge and match the exact bytes of the `newmarginnote` records in both original modes. Format boilerplate outside those records is not compared. Original PDF-mode observations are separate from Baren PDF rendering and text extraction.

Custom auxiliary-record inputs exercise immediate and shipped writes, stable contents requiring successive passes, and writes in unused boxes. The namespaced record-reader inputs cover global unexpanded definitions, saved aliases, duplicate warnings and the original preamble-only restriction. These bounded observations do not imply support for every package-defined auxiliary program.

Review regressions cover premature first-page evaluation, a closed-and-reopened output group, immediate versus physically deferred write protection, pending assignment leakage and physical magnification. Unchanged default output avoids an unobservable final local mark alias; wrapped output retains that alias and its observable meaning.
