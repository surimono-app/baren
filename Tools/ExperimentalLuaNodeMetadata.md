# Experimental Lua node metadata

The package owner can pass `nodeMetadata: true` to
`LuaTeXRegisters.evaluate` to expose `node.id` and `node.type` in that job's
Lua document. The option defaults to `false`. Both queries use one catalog
of the 50 names and IDs observed in LuaTeX and LuaHBTeX 1.18.0
(TeX Live 2025/dev/Debian).

| Call or input | Pinned reference | Package bridge |
| --- | --- | --- |
| `node.id("glyph")` | One integer, `29` | Same |
| `node.type(0)`, `node.type(13.0)`, `node.type(49)` | One string, `"hlist"`, `"kern"`, or `"shape"` respectively | Same |
| Unknown names, case differences, an empty name, or `"glyph"` followed by a zero byte and a suffix | One `nil` from `node.id` | Same |
| Unknown signed 32-bit IDs | One `nil` from `node.type` for the observed misses `-1`, `50...127`, and `999` | One `nil` |
| Missing or `nil` argument, booleans, a number to `node.id`, or a string to `node.type` | One `nil` for the observed cases | One `nil` |
| `node.id("glyph", 0)` and `node.type(0, "glyph")` | The first argument selects `29` and `"hlist"` respectively | Same. The scalar boundary checks every argument before the query. |
| `node.type(0.5)`, `node.type(-0.5)`, `node.type(13.5)` | One string, `"hlist"` | `unsupportedNodeTypeNumber` |
| `node.type` with a NaN, infinity, or number outside the signed 32-bit range | Outside the pinned probe inputs | `unsupportedNodeTypeNumber` |
| `node.id({})` and `node.type({})` | One `nil` | Scalar-boundary permission error before dispatch |
| `node.type` with a fresh kern userdata | One string, `"node"` | Userdata is outside the scalar interface |

Names match their full byte sequence. A Lua string that consists of digits
remains a string. `node.type` accepts integers and exactly integral,
finite floats representable as signed 32-bit integers. Ordinary misses
produce one nil value. The numeric error propagates to the owner and ends
the TeX job.

The two queries share the register bridge's 4096 dispatches per job. Lua
charges work and allocation for scalar conversion and polls the checkpoint
around each dispatch. A name lookup compares at most 50 catalog names,
each at most 14 bytes long. A type lookup indexes the same immutable
catalog. Both operations produce a single scalar, so the bridge needs no
TeX state, node allocation, lifetime handles, or access to TeX lists.
A saved metadata operation follows the existing document lifetime and
uses the active chunk's handler. TeX group boundaries have no effect on
the catalog or the Lua document.

Subtype tables, constructors, fields, copies, and list operations require
separate compatibility and lifetime designs. Run
`swift test --filter NodeMetadataTests` to exercise the opt-in behavior,
all 50 reference mappings, scalar results, duplicate registration, and
the shared dispatch limit.
