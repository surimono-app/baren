# Packed vertical adjustments

The fixed original observations cover post-line adjustment extraction inside paragraphs packed into vertical boxes. Physical DVI comparisons use exact integer scaled-point coordinates, font identities, slots, advances and rules. Separate traces cover insertion-group scope, aftergroup, everyvbox exclusion, the parent line's previous depth, copied material and unused boxes.

An otherwise empty line still retains its full horizontal width before the extracted adjustment. Outer paragraphs and restricted horizontal boxes are explicit original-valid unsupported inputs. Vertical-mode use and a box-extent keyword are rejected. No arbitrary page-output or outer-page adjustment compatibility is implied.

Horizontal-unboxing inputs cover implicit paragraph entry from ordinary, empty and void boxes, including zero indentation. They check that `everypar` runs before the source box and its register index are read, `unhbox` consumes its source, and `unhcopy` preserves it. Original drawing and traces verify breakable glue and penalties, retained fonts, unchanged spacefactor, independently copied delayed positions and writes, and a following vertical adjustment. A vertical source is rejected by both engines.

Hyphenation inputs retain trailing adjustments on the final piece of the containing word without suppressing the original hyphenation points. These observations and original PDF-mode traces do not establish Baren PDF rendering or extraction compatibility.
