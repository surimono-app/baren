# Finite vertical list node observation

These inputs freeze original pdfTeX observations before the implementation is
compared. Sixteen successful inputs cover internal and outer vertical lists,
box kinds, rules, marks, writes, glue, kerns, penalties, copy and consume,
removal, group scope, previous depth, empty paragraphs and page transitions.
Three original-valid inputs define the explicit horizontal and math boundaries.
The final input is also rejected by the original engine because its output
routine leaves box 255 unused.

The probe saves the internal integer to a register before terminal output.
A direct read during write expansion sees TeX's temporary empty list and
returns -1; it does not reveal the surrounding list. A newly loaded article
class has an observable final clearpage penalty, whereas an empty internal
vertical list returns -1.

The accepted e-TeX codes are -1 (empty), 1 (horizontal box), 2 (vertical box),
3 (rule), 5 (mark), 9 (whatsit), 11 (glue), 12 (kern) and 13 (penalty).
Previous-depth records and register assignments are not nodes.
Dimension changes do not change a box's original kind.

Queries of horizontal lists, math lists, and the custom output page builder
remain explicit diagnostics. The finite fixture set is not a claim that every
possible TeX list can be inspected. The verifier compares trace values and
physical DVI independently, and optionally compares Native/Wasm document and
auxiliary data.
