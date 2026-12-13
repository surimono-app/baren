# Math versions and size hooks

These cases distinguish a local version request from the physical family registers installed for a formula. The probes cover nested formulas, ordinary text, dynamically rebound size hooks, a box built during restoration, and the four standard delimiter sizes. The AMS cases load the original packages, measure the live math strut, and set bold symbols in different atom classes and in an array.

Run `Tools/verify_math_version_setup.py` against the fixed reference profile. Both Baren profiles must reproduce the original DVI geometry and ordered `SYM=` messages with Native and Wasm. The fixtures only use the supported normal and bold versions. An ordinary unsuppressed version change inside math remains a diagnostic.
