# Live header and footer material

These inputs exercise custom page styles whose header and footer are real TeX
box programs. An external class uses the existing live native-column output
handoff, keeping the original job and output group while the fields are packed.
There is no package-name or literal-template substitution.

The header, body and footer retain their physical paint order. Both fields finish
packing before any deferred page write is expanded. In the effect fixture, the
header immediately observes `head`, the footer changes the global macro to
`foot`, and the header/body/footer deferred writes all observe `foot`, exactly
once and in their physical order. Local field definitions do not escape their
box. A subsequent page resolves its current field control and page counter again.

## Frozen original inputs

| Input | Behavior |
| --- | --- |
| `01-generic-fields.tex` | Left/right header and centered footer from an ordinary custom style. |
| `02-live-page-counter.tex` | Header and footer page numbers across two physical pages. |
| `03-fancy-twoside.tex` | Actual pinned fancyhdr programs, reversed odd/even fields and three folios. |
| `04-fancy-once-empty.tex` | One empty physical page followed by the selected custom fields. |
| `05-live-effects-and-writes.tex` | Global state, local restoration, immediate observations and deferred write order. |
| `06-redefined-field.tex` | A new outer header definition takes effect on the following page. |
| `07-field-line-settings.tex` | Header/footer baseline settings and two-line internal vertical boxes. |

`expected.json` records the complete trace and imported physical DVI from the
pinned original executable and format. Inputs and font metrics have SHA-256
identities. Both candidate entry profiles are compared with the original DVI
execution scope. The latex profile also exports an actual DVI and compares it
independently of the candidate's Page IR. Native and Wasm must return identical
complete document and auxiliary data. These checks grant no direct-PDF physical
acceptance.

## Explicit remaining boundaries

All ten `negative/` inputs are valid in the pinned original. Their rejection is
a finite support boundary, not original TeX rejection:

- `group-observation.tex` observes a physical wrapper group which the finite
  native frame does not represent as a full TeX box nest.
- `outer-aftergroup.tex` transfers an effect across the outer field-box boundary.
- `global-box.tex` exports newly measured box material to a later body page.
- `font-parameter.tex` changes persistent font parameters while the body layout
  is suspended.
- `changed-loader.tex` replaces an NFSS loader during field packing.
- `reset-helper-global.tex` globally changes a reset helper in the header;
  the original footer executes that definition. The finite adapter refuses to
  overwrite its effect when initializing the footer. Local changes remain
  scoped to the header. A global assignment of an equal outer meaning is also
  an effect, so the guard records executed assignments rather than relying
  only on a final-state comparison.
- `reset-parbox-global.tex` changes the paragraph reset's `if@nobreak`
  meaning globally; the original footer must retain that change.
- `reset-nfss-global.tex` changes the requested NFSS series without selecting
  a physical font. The original footer observes the changed metadata even
  though its visible font has not changed. Repeating `normalfont` must not
  silently erase that state.
- `reset-register-global.tex` globally assigns the original outer paragraph
  indent. Although the outer value is unchanged, that assignment replaces the
  frame's temporary zero indent and must remain visible to the original footer.
- `global-nullfont.tex` globally selects the null font in the header. The
  original footer consequently contributes no glyphs. The finite adapter
  rejects that persistent font selection instead of restoring visible footer
  text through its second field reset. A local null-font selection remains
  confined to the header.

The indirect reset guard follows the actual adapted paragraph reset's
assignment targets and dependencies, and the supported NFSS initialization.
It covers equal-value global assignments as well as changed final meanings;
local definitions and unrelated global macros retain their ordinary effects.
The storage guard also records the effective global writes to reset dimensions,
glue, integer parameters, space-factor codes and `everypar`. Register aliases
and arithmetic use those same storage identities; token-list fast paths share
the ordinary store. Unrelated global counters and scratch dimensions remain
available.

The implementation also rejects output reentry, nonempty box callbacks, changes
to the outer field definitions or reset helpers during packaging, custom physical-field wrappers,
and persistent outer layout changes. The new adapter is limited to external
classes, a single native column and the supported unchanged Computer Modern
font helpers. Existing recognized class-header and built-in-class adapters keep
their previous contracts. Arbitrary one-shot custom styles and a complete
physical-frame group interpreter remain separate work.
