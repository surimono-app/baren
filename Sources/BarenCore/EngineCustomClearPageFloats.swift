// LaTeX-derived definitions are adapted for Baren and remain under LPPL-1.3c-or-later.
// See Notices/LaTeX-command-format.md for original sources, changes, and maintenance.

// The text penalty and the subsequent clear-page penalty are two different
// output groups. A box accepted into the second group's queues must be the
// very same box that the first group saw, including its pending writes.
final class CustomClearPageSelection {
    var boxes: [StoredHorizontalBox] = []
    var items: [NativeFloatBox] = []
    var checks = 0
    var selected = false
    var consumed = false

    var active: Bool { !items.isEmpty && !consumed }
}

extension EngineJob {
    func enterCustomFloatPage(at source: SourcePoint, kind: GroupKind, level: Int) throws {
        guard let output = nativeCustomStandardOutput, isRunningNativeCustomOutput,
              kind == .output, level == 0, !inTwoColumns else {
            throw EngineDiagnostic(point: source, reason: "Unsupported material in a packed vbox: \\@opcol")
        }
        if !output.acceptsFloatPages {
            if let queue = customClearPageSelection, queue.active {
                guard !output.enteredColumn else { throw fail("Multiple text columns before deferred float output") }
                try validateCustomWaitingQueues(queue, beforeSelection: true, at: source)
            } else {
                try requireEmptyCustomTextQueues(at: source)
            }
        }
        output.enteredColumn = true
    }

    func beginWaitingColumn(_ column: NativeColumnMaterial, in layout: inout ParagraphLayout,
                            emptyWrite: () throws -> PackedVerticalNode, at source: SourcePoint) throws {
        guard !column.waitingFloats.isEmpty else { return }
        guard let selection = customClearPageSelection, selection.items.isEmpty, column.outputPenalty == -10_000,
              column.floatQueues == nil, column.waitingFloats.allSatisfy({ $0.register.deferredPlacement & 8 == 0 }),
              !inTwoColumns, !usesBuiltinDocumentClass,
              state.tokenLists[Self.everyVBoxRegister]?.isEmpty ?? true else {
            throw fail("A custom waiting queue requires a text column immediately followed by clearpage", at: source)
        }
        let items = column.waitingFloats
        let boxes = try packWaitingFloats(column, in: &layout, emptyWrite: emptyWrite)
        let queues = NativeFloatQueues(top: [], bottom: [], deferred: items)
        _ = try exposeDeferredFloats(queues, boxes: boxes)
        selection.items = items
        selection.boxes = boxes
        try validateCustomWaitingQueues(selection, beforeSelection: true, at: source)
    }

    // Before the selection loop only the defer list may hold these boxes.
    // After @scolelt the kernel may have moved any of them to top or bottom.
    // Compare token pairs and the original box identities, not just counts.
    func validateCustomWaitingQueues(_ selection: CustomClearPageSelection, beforeSelection: Bool,
                                     at source: SourcePoint) throws {
        let items = selection.items
        guard selection.active, selection.boxes.count == items.count,
              case .macro(let free)? = getMeaning(controlToken("@freelist")),
              sameMeaning(controlToken("@currlist"), controlToken("@empty")) else {
            throw fail("An invalid pending queue cannot enter clearpage", at: source)
        }
        var unseen = Set(items.indices)
        var reserved: Int64 = 0
        for name in ["@toplist", "@botlist", "@deferlist"] {
            guard case .macro(let list)? = getMeaning(controlToken(name)),
                  list.prefix.isEmpty, list.delimiters.isEmpty, list.optionalFirst == nil,
                  list.documentArguments == nil, !list.isOuter, !list.isLong, !list.isProtected,
                  list.body.count.isMultiple(of: 2) else {
                throw fail("A changed float list cannot enter clearpage", at: source)
            }
            if beforeSelection {
                let expected = name == "@deferlist" ? items.flatMap(\.register.tokens) : []
                guard list.body.map(\.symbol) == expected.map(\.symbol) else {
                    throw fail("A waiting float list changed before column selection", at: source)
                }
            }
            for offset in stride(from: 0, to: list.body.count, by: 2) {
                let elt = list.body[offset], token = list.body[offset + 1]
                guard elt.symbol == .control("@elt"), !elt.protected, !token.protected,
                      !elt.frozenRelax, !token.frozenRelax,
                      let i = unseen.first(where: { items[$0].register.tokens[1].symbol == token.symbol }),
                      case .characterConstant(let n)? = getMeaning(token), n == items[i].register.number,
                      state.counts[n] == items[i].register.deferredPlacement,
                      !free.body.contains(where: { $0.symbol == token.symbol }),
                      let current = state.boxes[n], current.id == selection.boxes[i].id,
                      current.width == selection.boxes[i].width, current.height == selection.boxes[i].height,
                      current.depth == selection.boxes[i].depth else {
                    throw fail("A waiting float was replaced, copied or released before clearpage", at: source)
                }
                if name != "@deferlist" {
                    // @flupdates takes textfloatsep once per margin, then
                    // floatsep between subsequent boxes on that margin.
                    reserved += current.height + glue(.numbered(offset == 0 ? 39 : 38)).widthSP
                }
                unseen.remove(i)
            }
        }
        guard unseen.isEmpty else { throw fail("A waiting float was lost before clearpage", at: source) }
        if !beforeSelection {
            guard let height = state.dimensions["@colht"], state.dimensions["@colroom"] == height - reserved else {
                throw fail("The selected waiting floats do not match the reserved column room", at: source)
            }
        }
    }

    func validateReleasedWaitingRegisters(_ selection: CustomClearPageSelection, at source: SourcePoint) throws {
        guard case .macro(let free)? = getMeaning(controlToken("@freelist")),
              free.prefix.isEmpty, free.delimiters.isEmpty, free.optionalFirst == nil,
              free.documentArguments == nil, !free.isOuter, !free.isLong, !free.isProtected,
              free.body.count.isMultiple(of: 2),
              sameMeaning(controlToken("@currlist"), controlToken("@empty")) else {
            throw fail("Missing free list after custom clearpage", at: source)
        }
        for item in selection.items {
            let register = item.register
            guard case .characterConstant(register.number)? = getMeaning(register.tokens[1]),
                  let offset = free.body.firstIndex(where: { $0.symbol == register.tokens[1].symbol }),
                  !offset.isMultiple(of: 2), free.body[offset - 1].symbol == .control("@elt"),
                  !free.body[offset - 1].protected, !free.body[offset].protected,
                  !free.body[offset - 1].frozenRelax, !free.body[offset].frozenRelax,
                  !free.body.dropFirst(offset + 1).contains(where: { $0.symbol == register.tokens[1].symbol }) else {
                throw fail("A waiting register was not released exactly once", at: source)
            }
        }
    }

    func checkWaitingSelection(at source: SourcePoint) throws {
        guard let queue = customClearPageSelection, queue.active, !queue.selected, queue.checks < 2,
              isRunningNativeCustomOutput, nativeCustomStandardOutput?.used == true,
              nativeCustomStandardOutput?.enteredColumn == true else {
            throw fail("Box registers of a pending float list are unsupported: @deferlist", at: source)
        }
        try validateCustomWaitingQueues(queue, beforeSelection: true, at: source)
        queue.checks += 1
    }

    // ltoutput.dtx, adapted for Baren under LPPL-1.3c-or-later.
    // A class may run the rejection branch itself inside its output box.
    // Promote only h and !h. The box count survives the output group while
    // the scratch count and warning prefix retain their ordinary TeX scope.
    static let deferredHereFloatDefinitions = #"""
    \def\@resethfps{%
      \let\reserved@a\@empty
      \ifnum\@fpstype=\@ne
        \def\reserved@a{!}\@fpstype 17 %
      \fi
      \ifnum\@fpstype=17 %
        \global\advance\count\@currbox\tw@
        \@latex@warning@no@line{`\reserved@a h' float specifier changed to `\reserved@a ht'}%
      \fi}
    """#

    // ltoutput.dtx: the real list program runs in the live output group,
    // including the slot, height and type checks that reserve the next column.
    static let nextFloatColumnDefinitions = #"""
    \countdef\@fpstype=184
    \def\@insertfalse{\let\if@insert\iffalse}
    \def\@inserttrue{\let\if@insert\iftrue}
    \@insertfalse
    \def\@scolelt#1{\def\@currbox{#1}\@addtonextcol}
    \def\@setfloattypecounts{%
      \@currtype\count\@currbox \@fpstype\count\@currbox
      \divide\@currtype\@xxxii \multiply\@currtype\@xxxii
      \advance\@fpstype-\@currtype}
    \def\@boxfpsbit#1#2{\@tempcnta\count#1\divide\@tempcnta#2\relax}
    \def\@getfpsbit{\@boxfpsbit\@currbox}
    \def\@testfp#1{\@boxfpsbit#18\relax\ifodd\@tempcnta\else\@testtrue\fi}
    \def\@flsetnum#1{\ifnum\@fpstype<\sixt@@n\ifnum#1=\z@ #1\@ne\fi\fi}
    \def\@flsettextmin{\ifnum\@fpstype<\sixt@@n
      \@textmin\z@\else\@textmin\textfraction\@colht\fi}
    \def\@flcheckspace#1#2{%
      \advance\@reqcolroom\ifx#2\@empty\textfloatsep\else\floatsep\fi
      \ifdim\@colroom>\@reqcolroom
        \ifdim#1>\ht\@currbox \@tempswatrue
        \else\ifnum\@fpstype<\sixt@@n \@tempswatrue\fi\fi
      \fi}
    \def\@flupdates#1#2#3{%
      \global\advance#1\m@ne \global\advance\@colnum\m@ne
      \@tempdima-\ht\@currbox
      \advance\@tempdima-\ifx#3\@empty\textfloatsep\else\floatsep\fi
      \global\advance#2\@tempdima \global\advance\@colroom\@tempdima
      \@cons#3\@currbox}
    \def\@addtobot{%
      \@getfpsbit4\relax
      \ifodd\@tempcnta
        \@flsetnum\@botnum
        \ifnum\@botnum>\z@
          \@tempswafalse \@flcheckspace\@botroom\@botlist
          \if@tempswa
            \global\maxdepth\z@ \@flupdates\@botnum\@botroom\@botlist \@inserttrue
          \fi
        \fi
      \fi}
    \def\@addtotoporbot{%
      \@getfpsbit\tw@
      \ifodd\@tempcnta
        \@flsetnum\@topnum
        \ifnum\@topnum>\z@
          \@tempswafalse \@flcheckspace\@toproom\@toplist
          \if@tempswa
            \@bitor\@currtype{\@midlist\@botlist}%
            \if@test\else\@flupdates\@topnum\@toproom\@toplist \@inserttrue\fi
          \fi
        \fi
      \fi
      \if@insert\else\@addtobot\fi}
    \def\@addtonextcol{%
      \begingroup
        \@insertfalse \@setfloattypecounts
        \ifnum\@fpstype=8 \else\ifnum\@fpstype=24 \else
          \@flsettextmin \@reqcolroom\ht\@currbox
          \advance\@reqcolroom\@textmin
          \ifdim\@colroom>\@reqcolroom
            \@flsetnum\@colnum
            \ifnum\@colnum>\z@
              \@bitor\@currtype\@deferlist \@testwrongwidth\@currbox
              \if@test\else\@addtotoporbot\fi
            \fi
          \fi
        \fi\fi
        \if@insert\else\@cons\@deferlist\@currbox\fi
      \endgroup}
    """#
}
