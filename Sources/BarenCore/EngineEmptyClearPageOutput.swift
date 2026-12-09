// LaTeX-derived definitions are adapted for Baren and remain under LPPL-1.3c-or-later.
// See Notices/LaTeX-command-format.md for original sources, changes, and maintenance.
extension EngineJob {
    // A wrapper such as lineno delegates an empty clear-page output to the
    // saved kernel token list. Execute the original empty-queue branches as
    // ordinary macros so their current helpers, assignments and groups remain
    // observable. Nonempty float and insertion paths still reach unsupported
    // operations; this is not an adapter for arbitrary output material.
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

    func validateNativeClearPageHelpers() throws {
        for name in ["@specialoutput", "@doclearpage", "@makefcolumn", "@tryfcolumn"] {
            guard try hasKernelMeaning(controlToken(name), named: name) else {
                throw fail("A redefined " + name + " in native clearpage output is unsupported")
            }
        }
    }

    func flushCurrentOutput(at source: SourcePoint) throws {
        guard !explicitOutput.clearingEmptyPage else {
            throw EngineDiagnostic(point: source, reason: "Nested custom clearpage output is unsupported")
        }
        if state.customOutputAt == nil {
            // Only the empty native tail is interchangeable with the real
            // vertical-list builder. Finish earlier paragraph output first,
            // then ask the layout whether any floats, insertions, columns or
            // unsupported prefix nodes are still pending. Never synthesize
            // empty float lists for a page that owns actual material.
            let liveFloatHelper = try !hasKernelMeaning(controlToken("@makefcolumn"), named: "@makefcolumn")
                || !hasKernelMeaning(controlToken("@tryfcolumn"), named: "@tryfcolumn")
            // The initial empty vbox runs before output. Its hook can install
            // the first live helper, even when both helpers still have their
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
                try validateNativeClearPageHelpers()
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
            guard pageProbe?.canCaptureEmptyCustomClearPage == true, !explicitOutput.hasPending else {
                if hasVBoxHook {
                    throw fail("Box callbacks in a nonempty or two-column native clearpage are unsupported")
                }
                // The existing native path diagnoses a changed helper when
                // nonempty output cannot be handed to this finite adapter.
                emit(.flushFloats)
                return
            }
            for name in ["@specialoutput", "@doclearpage"] {
                guard try hasKernelMeaning(controlToken(name), named: name) else {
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
        for name in ["m@ne", "@Mi", "@dbltopnum"] {
            guard try hasKernelMeaning(controlToken(name), named: name) else {
                throw fail("A redefined " + name + " inside custom clearpage is unsupported")
            }
        }
        // A full-width column heading asks clearpage to create an additional
        // empty horizontal box before newpage. This adapter has not captured
        // that earlier custom page and must not collapse its two callbacks.
        guard state.counts[180, default: 0] != -1 else {
            throw fail("A pending double-column heading in custom clearpage is unsupported")
        }
        try advanceLayoutProbe()
        guard pageProbe?.canCaptureEmptyCustomClearPage == true, !explicitOutput.hasPending else {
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
        let prefix = try pageProbe?.takeEmptyCustomOutputPrefix(at: source) ?? []
        if !prefix.isEmpty {
            // These operations previously belonged to the outer contribution
            // list. Box 255 now owns them: a callback can discard, split, copy
            // or return them before any physical page executes the operation.
            for node in prefix {
                if case .deferredIO(let id, _, _) = node {
                    if let operation = io.pending.removeValue(forKey: id) { io.storedWrites[id] = operation }
                    guard io.storedWrites[id] != nil else { throw fail("Missing custom clearpage prefix operation") }
                }
            }
            emit(.outputParameter(.detachedPendingMarks, global: false))
        }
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
            case .mark, .deferredIO, .color, .emptySpecial, .pgfDeclaration: break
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
            case let .deferredIO(id, savesPosition, point):
                try appendStoredVerticalOperation(id, savesPosition: savesPosition, at: point)
            case let .color(instruction, point): emit(.colorSpecial(instruction, point))
            case .emptySpecial(let source): emit(.emptySpecial(source))
            case .pgfDeclaration(let special): emit(.pgfSpecial(special, special.source))
            default: break
            }
        }
    }
}
