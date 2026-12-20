// LaTeX-derived definitions are adapted for Baren and remain under LPPL-1.3c-or-later.
// See Notices/LaTeX-command-format.md for original sources, changes, and maintenance.
extension EngineJob {
    // A wrapper such as lineno delegates an empty clear-page output to the
    // saved kernel token list. Execute the original empty-queue branches as
    // ordinary macros so their current helpers, assignments and groups remain
    // observable. Single-column deferred vboxes enter through a separate
    // register handoff. Unrepresented insertions remain unsupported.
    static let emptyCustomClearPageDefinitions = #"""
    \def\@currlist{}
    \def\@deferlist{}
    \gdef\@specialoutput{%
       \ifnum \outputpenalty>-\@Mii
         \@doclearpage
       \else
         \ifnum \outputpenalty<-\@Miii
           \ifnum \outputpenalty<-\@MM \deadcycles \z@ \fi
           \global \setbox\@holdpg \vbox {\unvbox\@cclv}%
         \else
           \global \setbox\@holdpg \vbox{%
                          \unvbox\@holdpg
                          \unvbox\@cclv
                          \setbox\@tempboxa \lastbox
                          \unskip
                                         }%
           \@pagedp \dp\@holdpg
           \@pageht \ht\@holdpg
           \unvbox \@holdpg
           \@next\@currbox\@currlist{%
             \ifnum \count\@currbox>\z@
               \advance \@pageht \@pagedp
               \ifvoid\footins \else
                 \advance \@pageht \ht\footins
                 \advance \@pageht \skip\footins
                 \advance \@pageht \dp\footins
               \fi
               \ifvbox \@kludgeins
                 \ifdim \wd\@kludgeins=\z@
                   \advance \@pageht \ht\@kludgeins
                 \fi
               \fi
               \@reinserts
               \@addtocurcol
             \else
               \@reinserts
               \@addmarginpar
             \fi
             }\@latexbug
           \ifnum \outputpenalty<\z@
             \if@nobreak
               \nobreak
             \else
               \addpenalty \interlinepenalty
             \fi
           \fi
         \fi
       \fi
    }
    \def \@doclearpage {%
         \ifvoid\footins
           \ifvbox\@kludgeins
             {\setbox \@tempboxa \box \@kludgeins}%
           \fi
           \setbox\@tempboxa\vsplit\@cclv to\z@ \unvbox\@tempboxa
           \setbox\@tempboxa\box\@cclv
           \xdef\@deferlist{\@toplist\@botlist\@deferlist}%
           \global \let \@toplist \@empty
           \global \let \@botlist \@empty
           \global \@colroom \@colht
           \ifx \@currlist\@empty
           \else
              \@latex@error{Float(s) lost}\@ehb
              \global \let \@currlist \@empty
           \fi
           \@makefcolumn\@deferlist
           \@whilesw\if@fcolmade \fi{\@opcol\@makefcolumn\@deferlist}%
           \if@twocolumn
             \if@firstcolumn
               \xdef\@deferlist{\@dbltoplist\@deferlist}%
               \global \let \@dbltoplist \@empty
               \global \@colht \textheight
               \begingroup
                  \@dblfloatplacement
                  \@makefcolumn\@deferlist
                  \@whilesw\if@fcolmade \fi{\@outputpage
                                            \@makefcolumn\@deferlist}%
               \endgroup
             \else
               \vbox{}\clearpage
             \fi
           \fi
           \ifx\@deferlist\@empty \else\clearpage \fi
         \else
           \setbox\@cclv\vbox{\box\@cclv\vfil}%
           \@makecol\@opcol
           \clearpage
         \fi
    }%
    \def \@tryfcolumn #1{%
      \global \@fcolmadefalse
      \ifx #1\@empty
      \else
        \xdef\@trylist{#1}%
        \global \let \@failedlist \@empty
        \begingroup
          \let \@elt \@xtryfc \@trylist
        \endgroup
        \if@fcolmade
          \@vtryfc #1%
        \fi
      \fi
    }
    \def\@makefcolumn #1{%
      \begingroup
        \@fpmin -\maxdimen
        \let \@testfp \@gobble
        \@tryfcolumn #1%
      \endgroup
    }
    """#

    // The live deferred queue uses the kernel's selection and packing loops.
    // The detached single-column frame owns the mark snapshot and page action.
    static let deferredFloatPageDefinitions = #"""
    \countdef\@currtype=183 \@currtype=0
    \def\@next#1#2#3#4{\ifx#2\@empty #4\else
       \expandafter\@xnext #2\@@#1#2#3\fi}
    \def\@xnext \@elt #1#2\@@#3#4{\def#3{#1}\gdef#4{#2}}
    \def\@testfalse{\global\let\if@test\iffalse}
    \def\@testtrue {\global\let\if@test\iftrue}
    \@testfalse
    \def\@bitor#1#2{\@testfalse {\let\@elt\@xbitor
       \@tempcnta #1\relax #2}}
    \def\@xbitor #1{\@tempcntb \count#1
       \ifnum \@tempcnta =\z@
       \else
         \divide\@tempcntb\@tempcnta
         \ifodd\@tempcntb \@testtrue\fi
       \fi}
    \def\@testwrongwidth #1{%
      \ifdim\dp#1=\f@depth
      \else
        \global\@testtrue
      \fi}%
    \let\f@depth\z@
    \def\@vtryfc #1{%
      \global\setbox\@outputbox\vbox{}%
      \let\@elt\@wtryfc
      \@flsucceed
      \global\setbox\@outputbox \vbox to\@colht{%
        \vskip \@fptop
        \vskip -\@fpsep
        \unvbox \@outputbox
        \vskip \@fpbot}%
      \let\@elt\relax
      \xdef #1{\@failedlist\@flfail}%
      \xdef\@freelist{\@freelist\@flsucceed}}
    \def\@wtryfc #1{%
      \global\setbox\@outputbox\vbox{%
        \unvbox\@outputbox
        \vskip\@fpsep
        \box #1}}
    \def\@xtryfc #1{%
      \@next\reserved@a\@trylist{}{}%
      \@currtype \count #1%
      \divide\@currtype\@xxxii
      \multiply\@currtype\@xxxii
      \@bitor \@currtype \@failedlist
      \@testfp #1%
      \@testwrongwidth #1%
      \ifdim \ht #1>\@colht
         \@testtrue
      \fi
      \if@test
        \@cons\@failedlist #1%
      \else
        \@ytryfc #1%
      \fi}%
    \def\@ytryfc #1{%
      \begingroup
        \gdef\@flsucceed{\@elt #1}%
        \global\let\@flfail\@empty
        \@tempdima\ht #1%
        \let\@elt\@ztryfc
        \@trylist
        \ifdim \@tempdima >\@fpmin
          \global\@fcolmadetrue
        \else
          \@cons\@failedlist #1%
        \fi
      \endgroup
      \if@fcolmade
        \let\@elt\@gobble
      \fi}
    \def\@ztryfc #1{%
      \@tempcnta\count #1%
      \divide\@tempcnta\@xxxii
      \multiply\@tempcnta\@xxxii
      \@bitor \@tempcnta {\@failedlist \@flfail}%
      \@testfp #1%
      \@testwrongwidth #1%
      \@tempdimb\@tempdima
      \advance\@tempdimb\ht #1%
      \advance\@tempdimb\@fpsep
      \ifdim \@tempdimb >\@colht
        \@testtrue
      \fi
      \if@test
        \@cons\@flfail #1%
      \else
        \@cons\@flsucceed #1%
        \@tempdima\@tempdimb
      \fi}%
    \def\@opcol{%
      \baren@floatpageentry
      \@outputpage
      \global\@mparbottom\z@
      \global\@textfloatsheight\z@
      \@floatplacement}
    \def\@startcolumn{%
      \global\@colroom\@colht
      \ifx\@deferlist\@empty\else\baren@checkwaitingcolumn\fi
      \@tryfcolumn\@deferlist
      \ifx\@deferlist\@empty\else\baren@checkwaitingcolumn\fi
      \if@fcolmade\else
        \begingroup
          \let\reserved@b\@deferlist
          \global\let\@deferlist\@empty
          \let\@elt\@scolelt
          \reserved@b
        \endgroup
      \fi}
    """#

    private static let floatColumnHelpers = [
        "@makefcolumn", "@tryfcolumn", "@vtryfc", "@wtryfc", "@xtryfc", "@ytryfc", "@ztryfc",
        "@testwrongwidth", "@bitor", "@xbitor"
    ]

    // Only the real entry may perform a wrapper's global assignment.
    // Other callers preflight helpers or transfer already selected boxes.
    func prepareNativeClearPage(atEntry: Bool) throws {
        if usesStripOutput {
            try validateStripOutput()
        } else if try !hasKernelMeaning(controlToken("@specialoutput"), named: "@specialoutput") {
            guard atEntry, state.outputPenalty == -10_001, let index = try clearPageDimensionReset() else {
                throw fail("A redefined @specialoutput in native clearpage output is unsupported")
            }
            try setDimension(.numbered(index), 0, global: true)
        }
        for name in ["@doclearpage", "@makefcolumn", "@tryfcolumn"] {
            guard try hasStandardClearPageHelper(name) else {
                throw fail("A redefined " + name + " in native clearpage output is unsupported")
            }
        }
    }

    // After the end hooks, a saved kernel output may have returned the
    // clearpage write without shipping it. TeX's its_all_over contributes
    // a null box, fill glue and the terminal penalty in this situation.
    // This is not an hbox command: everyhbox must not run on the null box.
    func finishCustomOutput(at source: SourcePoint) throws {
        guard state.customOutputAt != nil else { return }
        try advanceLayoutProbe()
        guard pageProbe?.canCaptureEmptyCustomClearPage == true else {
            throw EngineDiagnostic(point: source, reason: "Pending page material at custom document end is unsupported")
        }
        let prefix = try detachEmptyOutputPrefix(at: source)
        // LaTeX sets \deadcycles\z@ immediately before its final \@@end.
        // Discarding box 255 and its write must not cause another callback.
        guard isOriginalPrimitive(controlToken("deadcycles")),
              case .dimensionRegister(12)? = getMeaning(controlToken("z@")),
              state.dimensions["z@"] == 0, afterAssignmentToken == nil else {
            throw fail("Changed final dead cycle reset is unsupported")
        }
        explicitOutput.deadCycles = 0
        // A final hook can unbox more material onto the contribution list.
        // Append the tail to that same list so earlier breaks and their
        // deferred writes run before the terminal output.
        guard explicitOutput.hasPending || !prefix.isEmpty else { return }
        let empty = StoredHorizontalBox(id: allocateBoxID(), material: -1, writes: [],
                                        width: state.dimensions["hsize", default: 0], height: 0, depth: 0)
        let fill = TeXGlue(stretch: TeXGluePart(amountSP: 65_536, order: 2))
        guard try captureExplicitOutput(prefix + [.box(empty), .glue(fill)], at: source) else {
            throw EngineDiagnostic(point: source, reason: "Cannot capture final custom output")
        }
        guard try buildExplicitOutput(at: source, adding: .penalty(-1_073_741_824)) else {
            throw EngineDiagnostic(point: source, reason: "Could not start the final custom output")
        }
        guard !explicitOutput.hasPending, explicitOutput.deadCycles == 0 else {
            throw EngineDiagnostic(point: source, reason: "Repeated custom output at document end is unsupported")
        }
    }

    func flushCurrentOutput(at source: SourcePoint) throws {
        restoreUnboxedPageSpecials()
        var transferFloats = false
        guard !explicitOutput.clearingEmptyPage else {
            throw EngineDiagnostic(point: source, reason: "Nested custom clearpage output is unsupported")
        }
        if state.customOutputAt == nil, customClearPageSelection != nil {
            // The output register still contains the stock program but
            // @startcolumn is live. Preserve both of its output groups.
            explicitOutput.capturesNativeEmptyPage = true
        } else if state.customOutputAt == nil {
            // Finish earlier paragraph output before choosing the empty
            // tail or transferring all pending single-column float boxes.
            let customSelection = try Self.floatColumnHelpers.contains {
                try !hasKernelMeaning(controlToken($0), named: $0)
            }
            // A class running head needs the same live output group as a
            // wrapped @opcol, including on a final float-only page.
            let needsLiveSelection = customSelection || pageProbe?.hasLivePageOverride == true
                || (state.classHeadID ?? 0) < 0
            let liveFloatHelper = try needsLiveSelection || !hasKernelMeaning(controlToken("@opcol"), named: "@opcol")
            // The initial empty vbox runs before output. Its hook can install
            // the first live helper, even when the helpers still have their
            // kernel meanings at selection time.
            let hasVBoxHook = state.tokenLists[Self.everyVBoxRegister]?.isEmpty == false
            if document, usesBuiltinDocumentClass, hasVBoxHook {
                // An unused box hook does not itself put material on a page.
                // The compact class has no LaTeX column-box initialization;
                // keep its native empty flush instead of manufacturing that
                // class's vbox or rejecting unrelated, unshipped box work.
                // Consume the pending page break first so real physical
                // output still reaches its existing callback diagnostic.
                try advanceLayoutProbe()
                guard !inTwoColumns, !scanningInternalVerticalList, !inRestrictedHorizontalBox,
                      !explicitOutput.hasPending, pageProbe?.canFlushEmptyBuiltinPage == true else {
                    throw fail("Box callbacks with the built-in document class are unsupported")
                }
                try prepareNativeClearPage(atEntry: false)
                emit(.flushFloats)
                return
            }
            guard document, pageProfileActive, !inTwoColumns, liveFloatHelper || hasVBoxHook else {
                if document, pageProfileActive, hasVBoxHook {
                    throw fail("Box callbacks in a nonempty or two-column native clearpage are unsupported")
                }
                emit(.flushFloats)
                return
            }
            try advanceLayoutProbe()
            // The native placer still runs a wrapped @opcol at the physical
            // page action. Keep its original material if only this wrapper
            // changed and a lossless transfer to live boxes is unavailable.
            // Neither a changed selector nor a class running head can
            // be reproduced by that fallback.
            transferFloats = liveFloatHelper && !hasVBoxHook && !usesBuiltinDocumentClass
                && pageProbe?.canTransferDeferredFloats == true
            if transferFloats, let layout = pageProbe {
                if let problem = layout.deferredFloatTransferProblem {
                    if needsLiveSelection { throw problem }
                    emit(.flushFloats)
                    return
                }
                // The source definition waited in a float while another
                // definition shipped on an earlier body page. Repacking
                // only the queue can no longer repair that page's target.
                let names = layout.deferredFloatDestinations
                if !refs.writtenLabels.isDisjoint(with: names)
                    || !refs.repeatedWithoutWrite.isDisjoint(with: names) {
                    if needsLiveSelection {
                        throw fail("A repeated label preceding its deferred float destination is unsupported", at: source)
                    }
                    emit(.flushFloats)
                    return
                }
            }
            guard transferFloats || pageProbe?.canCaptureEmptyCustomClearPage == true, !explicitOutput.hasPending else {
                if hasVBoxHook {
                    throw fail("Box callbacks in a nonempty or two-column native clearpage are unsupported")
                }
                // Let the native path diagnose changed helpers when a
                // column or insertion has no complete box handoff.
                emit(.flushFloats)
                return
            }
            for name in ["@specialoutput", "@doclearpage"] {
                guard try hasStandardClearPageHelper(name) else {
                    throw fail("A redefined " + name + " in native clearpage output is unsupported")
                }
            }
            explicitOutput.capturesNativeEmptyPage = true
        }
        defer { explicitOutput.capturesNativeEmptyPage = false }
        guard !scanningInternalVerticalList,
              !inRestrictedHorizontalBox else {
            throw EngineDiagnostic(point: source, reason: "Nested custom clearpage output is unsupported")
        }
        for name in ["write", "vbox", "penalty"] {
            let token = controlToken(name)
            guard isDefined(token.symbol), sameMeaning(getMeaning(token), nil,
                leftSymbol: token.symbol, rightSymbol: token.symbol) else {
                throw fail("A redefined " + name + " inside custom clearpage is unsupported")
            }
        }
        for name in ["m@ne", "@Mi"] {
            guard try hasKernelMeaning(controlToken(name), named: name) else {
                throw fail("A redefined " + name + " inside custom clearpage is unsupported")
            }
        }
        // A full-width column heading asks clearpage to create an additional
        // empty horizontal box before newpage. This adapter has not captured
        // that earlier custom page and must not collapse its two callbacks.
        guard case .countRegister(let dblTop)? = getMeaning(controlToken("@dbltopnum")),
              dblTop == (engineProfile.isJapanese ? 176 : 180) else {
            throw fail("A redefined @dbltopnum inside custom clearpage is unsupported")
        }
        guard state.counts[dblTop, default: 0] != -1 else {
            throw fail("A pending double-column heading in custom clearpage is unsupported")
        }
        try advanceLayoutProbe()
        if let selection = customClearPageSelection, selection.active {
            guard selection.selected, pageProbe?.canTransferDeferredFloats == true,
                  let layout = pageProbe else { throw fail("A waiting float queue cannot reach the clear-page output") }
            if let issue = layout.deferredFloatTransferProblem { throw issue }
            let names = layout.deferredFloatDestinations
            guard refs.writtenLabels.isDisjoint(with: names), refs.repeatedWithoutWrite.isDisjoint(with: names) else {
                throw fail("A repeated label preceding its deferred float destination is unsupported", at: source)
            }
            transferFloats = true
        }
        guard transferFloats || pageProbe?.canCaptureEmptyCustomClearPage == true, !explicitOutput.hasPending else {
            let detail = pageProbe?.emptyCustomClearPageBlocker ?? "a pending custom contribution list"
            throw EngineDiagnostic(point: source, reason: "Custom clearpage with pending page material is unsupported: " + detail)
        }
        explicitOutput.clearingEmptyPage = true
        defer { explicitOutput.clearingEmptyPage = false }

        // The kernel appends a delayed empty write, an actual empty vbox and
        // penalty -10001 after newpage. Construct the vbox normally: everyvbox
        // and afterassignment must run before the output callback starts.
        let write = try queueOperation(.init(operation: .write(-1, []), point: source), stored: true)
        let box = try scanArgument(braceKeyArgument([])) { try packVerticalBox(.vbox) }
        guard box.verticalList?.isEmpty == true else {
            throw EngineDiagnostic(point: source, reason: "Material from everyvbox in custom clearpage is unsupported")
        }
        emit(.setPreviousDepth(0, source))
        try advanceLayoutProbe()
        if transferFloats {
            guard var layout = pageProbe else { throw fail("Missing deferred float output layout") }
            pageProbe = nil
            defer { pageProbe = layout }
            try layout.transferDeferredFloatOutput(write: write, box: box, at: source)
            lastFloatQueues = layout.floatQueueOccupancy
            return
        }
        let prefix = try detachEmptyOutputPrefix(at: source)
        try deliverEmptyClearPage(prefix: prefix, write: write, box: box, at: source)
    }

    func detachEmptyOutputPrefix(at source: SourcePoint) throws -> [PackedVerticalNode] {
        let prefix = try pageProbe?.takeEmptyCustomOutputPrefix(at: source) ?? []
        if !prefix.isEmpty {
            // These operations previously belonged to the outer contribution
            // list. Box 255 now owns them: a callback can discard, split, copy
            // or return them before any physical page executes the operation.
            for node in prefix {
                if case .deferredIO(let id, _, _) = node {
                    if let operation = io.takePending(id) { io.storedWrites[id] = operation }
                    guard io.storedWrites[id] != nil else { throw fail("Missing custom clearpage prefix operation") }
                }
            }
            emit(.outputParameter(.detachedPendingMarks, global: false))
        }
        return prefix
    }

    private func deliverEmptyClearPage(prefix: [PackedVerticalNode], write: Int,
                                       box: StoredHorizontalBox, at source: SourcePoint) throws {
        guard try captureExplicitOutput(prefix + [.deferredIO(write, savesPosition: false, source), .box(box)], at: source) else {
            throw EngineDiagnostic(point: source, reason: "Custom clearpage cannot capture its empty output box")
        }
        _ = try buildExplicitOutput(at: source, adding: .penalty(-10_001))

        // The original empty-queue routine returns the leading write to the
        // outer contribution list. Preserve nonpainting nodes for the next
        // physical page; do not execute delayed I/O when the callback returns.
        guard !explicitOutput.hasBox, explicitOutput.contributions.isEmpty else {
            throw EngineDiagnostic(point: source, reason: "Page material returned by custom clearpage is unsupported")
        }
        let returned = explicitOutput.page
        for node in returned {
            switch node {
            case .mark, .deferredIO, .color, .positionedSpecial, .pageSpecial, .pgfDeclaration,
                 .destination(_, _, true): break
            default:
                throw EngineDiagnostic(point: source, reason: "Page material returned by custom clearpage is unsupported")
            }
        }
        explicitOutput.page.removeAll(keepingCapacity: true)
        explicitOutput.tracksListTail = false
        explicitOutput.lastExamined = ExplicitOutputListTail()
        for node in returned {
            switch node {
            case let .mark(mark, point): emit(.primitiveMark(mark, point))
            case let .destination(name, point, true): emit(.anchor(name, point))
            case let .deferredIO(id, savesPosition, point):
                try appendStoredVerticalOperation(id, savesPosition: savesPosition, at: point)
            case let .color(instruction, point): emit(.colorSpecial(instruction, point))
            case .positionedSpecial(let value, let source): emit(.positionedSpecial(value, source))
            case .pageSpecial(let value): emit(value.event)
            case .pgfDeclaration(let special): emit(.pgfSpecial(special, special.source))
            default: break
            }
        }
    }
}
