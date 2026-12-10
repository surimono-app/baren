# Standard physical pages inside a custom output routine

## Problem and required behavior

A custom TeX output routine can repack box 255 with `@makecol` and then call
`@outputpage`. The resulting page must use the document's physical frame,
running material, footer, standard shipout hooks, delayed writes and page
counter. Its caller can continue executing after the physical page ships.

The custom output executor uses a packed vertical list to execute the output
program. The native standard-output action now connects that executor to a
separate physical frame. The fixture family isolates the connection after
ordinary paragraphs and typed outer boxes have entered box 255. Its finite
acceptance remains separate from general returned-material reentry.

## Existing responsibilities

The native page builder owns the document's physical frame and chooses the
contribution prefix that enters box 255. It suspends its remaining material
while `EngineNativeCustomOutput` executes the custom output token list.

The custom output executor receives an isolated material layout. That layout
shares stored box fragments and font metrics, but deliberately does not retain
the suspended native page or its callbacks. It comes from an internal vertical
box, with a zero local origin and internal measurement geometry. It supports
explicitly shipped packed boxes; it is not a prepared standard physical page.

The existing standard output action assumes that the physical page has already
been composed. `StandardOutputPageContext` supplies that page's delayed
operations, marks, number and hook context. `executeStandardOutputPageBody`
then executes the kernel actions and validates their supported behavior. It
does not construct the body frame or the footer from `@outputbox`.

Adding the primitive to the packed-vbox dispatch list alone therefore cannot
provide the missing behavior. Substituting raw direct shipout would omit the
standard frame and its observable state transitions.

## Detached frame and live output box

The native-column handoff transfers a value describing the current standard
physical frame into the custom output context. This value retains the
document's paper, text origin, two-sided margins, Reader frame, selected page
style and running-material settings without retaining the suspended page's
painted contents, contribution list or output callbacks.
Output-local frame changes that cannot be transported produce an explicit
diagnostic at the action, even if a surrounding group would later restore
them. Register bindings and omitted drawing commands are checked as well as
numeric dimensions.
The action also validates the stock drawing primitives and format register
bindings themselves. Comparing only with the entry snapshot would overlook a
command or register that the document replaced before entering output.

When the custom program reaches the standard output action, it consumes
the actual current `@outputbox`, preserving its packed height, depth and stored
operations. The normal frame composition uses the shared `shipPage`
operation that can place either a native standard column or this packed box.
Header and footer placement must use the actual packed box dimensions wherever
the existing standard path does so.

The new entry runs only the standard action that the custom program has
already expanded. Calling `@outputpage` again would repeat any package wrapper
or appended code. Its temporary standard context must remain nested within the
existing custom output group. It restores the custom executor's current
event position, layout and flags after the physical output action completes.

Each physical page owns fresh copies of the packed box's stored operations.
Its before hook, delayed writes and after hook must observe the same local
standard shipout group. A discarded or void output box must not execute a
stored body write owned by that box; this does not remove writes from running
material or hooks. The page counter advances exactly once for each completed standard
physical page, and subsequent code in the custom routine observes that new
number. The actual document-wide physical page count determines first-page
hooks, including when a prior custom cycle already shipped a raw page.

The selected TeX mark snapshot enters the physical frame unchanged. Composing
that frame must not advance it with an empty mark list. Class-zero top, first
and bottom marks and numbered mark classes keep their page-entry meanings;
the native action's final `firstmark` alias remains visible to the caller and
to a second standard page in the same output group. Document-side one-shot
page styles are consumed by the first standard page and stay consumed when
the native builder resumes.

Successful output is appended to the custom result, while the suspended
native page remains provisional. A failure must not also ship that provisional
page. Existing validation of fonts, paragraph resets, shipout hooks and
unsupported persistent layout changes must remain effective.

## First implementation boundary

The finite scope uses one unframed column, an ordinary assignment scope, no float or
footnote ownership, and the existing supported standard page styles and hooks.
Keep explicit diagnostics for unsupported recursive standard output, invalid
box depth, output-box mutation by callbacks, and layout changes outside that
finite contract. Do not broaden these conditions merely to pass the example.
Hooks that explicitly discard physical output remain outside the first scope;
their page-counter behavior requires its own original-engine observations.

Legacy preformatted running-mark strings are not transported by this first
connection. A legacy heading or outer-folio footer is rejected explicitly;
class running-head programs use the live TeX mark snapshot instead. The
connection also requires the stock drawing controls, including the kernel
`normalcolor`, and the original physical-frame register bindings. Redefining
these controls before output cannot make an altered wrapper pass unnoticed.
Output-local one-shot styles, including changes made inside a measured box,
are rejected until their global layout effects have an explicit handoff.

Returned boxes, glue and penalties from a custom output routine require a
separate contribution-list reentry implementation. A longtable continuation
returns its next header and a no-break penalty; its last-page branch returns
remaining rows and the final footer. Supporting the standard physical page
action alone does not complete either behavior or the whole manuscript.

## Acceptance conditions

The initial original-engine fixture must preserve the article frame, its
page-one footer and the write's evaluation page. Compare the complete trace,
paper size, glyph and rule coordinates, paint order, native page data and
actual exported DVI at zero sp difference.

Focused cases cover a replaced or void output box,
two standard physical outputs in one custom cycle, output-page code before
and after the native action, ordinary hook scopes, and mixed raw/standard
physical pages. Check delayed writes, marks, page counters, dead cycles and
first-page hooks at their actual execution times.

Reader coverage must preserve A6/A5 paper, 80/137/200 percent text sizes and
four independent fractional-millimetre margins. The existing custom raw
shipout origin and normal standard-output frame must keep their respective
contracts. Native and Wasm must agree on the full document and auxiliary data,
or on the full explicit diagnostic for unsupported input.

After the finite connection passes, return to the unchanged longtable input
in both dependency series. Record the next actual boundary separately from
this original-only reproduction. General return-material reentry remains a
main compiler task; it is not a precision-polishing exception.
