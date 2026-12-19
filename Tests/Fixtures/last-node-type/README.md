# Finite list node observation

These inputs freeze original pdfTeX observations before the implementation is
compared. Twenty-two successful inputs cover internal and outer vertical lists,
box kinds, rules, marks, writes, glue, kerns, penalties, copy and consume,
removal, group scope, previous depth, empty paragraphs and page transitions.
Input 18 also compares an isolated character in a horizontal box.
Two original-valid inputs define the remaining horizontal and math boundaries.
Input 20 is also rejected by the original engine because its output
routine leaves box 255 unused.

Baren rejects input 20 when the query reaches the custom output page builder,
before that builder attempts a page output. The verifier requires this specific
lastnodetype diagnostic; an unrelated error or the older page-output diagnostic
does not satisfy the boundary. The original input, trace and rejection in
`expected.json` remain unchanged. This boundary does not assert that Baren and
pdfTeX reject at the same point or for the same reason.

The probe saves the internal integer to a register before terminal output.
A direct read during write expansion sees TeX's temporary empty list and
returns -1; it does not reveal the surrounding list. A newly loaded article
class has an observable final clearpage penalty, whereas an empty internal
vertical list returns -1.

The accepted e-TeX codes are -1 (empty), 0 (character), 1 (horizontal box), 2 (vertical box),
3 (rule), 4 (insertion), 5 (mark), 7 (ligature), 9 (whatsit), 11 (glue), 12 (kern) and 13 (penalty).
Previous-depth records and register assignments are not nodes.
Dimension changes do not change a box's original kind.

At paragraph completion, marks and footnote insertions move after their line
in their original order. A mark on the final line is therefore type 5; a mark
on an earlier line is followed by the later line's horizontal box (type 1).
The final migrated item determines the result when marks and insertions occur
together. Writes, color specials and saved positions stay inside the line box
and do not replace its type. An insertion made directly in vertical mode is
type 4 until another node is appended. The additional inputs preserve the
original sixteen successful observations without replacing their expectations.

A single delimited text run in a horizontal box can end in a character,
ligature or boundary kern. Other horizontal material, math lists and the
custom output page builder retain explicit diagnostics. The finite fixture set is not a claim that every
possible TeX list can be inspected. The verifier compares trace values and
physical DVI independently, and optionally compares Native/Wasm document and
auxiliary data.
