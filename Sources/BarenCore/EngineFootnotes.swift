// LaTeX-derived definitions retain LPPL-1.3c-or-later; pLaTeX-derived definitions retain BSD-3-Clause.
// See Notices/LaTeX-float-format.md and Notices/pLaTeX-footnotes.txt for provenance.
// Footnote front ends of ltfloat.dtx, ltboxes.dtx and the pLaTeX format. The original
// insertion remains explicit in the token stream for the page builder.
// A job-local whole insertion and the exact physical stock cut it crossed.
// This is not an event or the current value of the insertion register.
struct StockFootnoteCarryOrigin: Sendable, Equatable {
    let register: Int
    let boxID: Int
    let precedingSheet: Int
    let precedingBoxes: Int
    let precedingPenalty: Int64
}

// A replay can identify the sheet and insertion without reading the
// live registers again. Only a real read may supply a packing record.
struct StockFootnoteCarry: Sendable {
    let origin: StockFootnoteCarryOrigin
    private let skipAtReadmission: TeXGlue?

    init?(origin: StockFootnoteCarryOrigin?, shippedPages: Int, skipAtReadmission: TeXGlue?) {
        guard let origin, origin.precedingSheet == shippedPages else { return nil }
        self.origin = origin
        self.skipAtReadmission = skipAtReadmission
    }

    func packing(frozenGoal: Int64) -> StockFootnoteCarryPacking? {
        guard let skipAtReadmission else { return nil }
        return StockFootnoteCarryPacking(origin: origin, frozenGoal: frozenGoal, skipAtReadmission: skipAtReadmission)
    }
}

struct StockFootnoteCarryPacking: Sendable {
    let origin: StockFootnoteCarryOrigin
    let frozenGoal: Int64
    let skipAtReadmission: TeXGlue
}

/// The registers of a single insertion class, observed after the output
/// group has ended. A later assignment can affect final packing without
/// changing the amount already reserved by the page builder.
struct FootnoteRegisters: Sendable {
    let register: Int
    let skip: TeXGlue
    let limit: Int64
    let emptyBox: Bool
}

struct HeldFootnoteAdmission: Sendable {
    let ordinal: Int
    let firstBoxID: Int
    let count: Int
    let registers: FootnoteRegisters
}

package struct ColumnFootnote: Sendable {
    var page: BarenPage
    private(set) var height: Int64
    private(set) var depth: Int64
    private(set) var skip: TeXGlue
    private(set) var limit: Int64

    mutating func readmit(using registers: FootnoteRegisters) {
        skip = registers.skip
        limit = registers.limit
    }

    var singleBox = true
    let writes: [Int]
    let source: SourcePoint
    // Stock packing still needs the original width (including zero-ink
    // boxes) when the live routine cannot take over an occupied register.
    var insertion: NativeFootnoteInsertion?
    var canTransfer = false
    var supplementary = false
    var leadingGap: Int64 = 0
    var material: NativeFootnoteInsertion? { canTransfer ? insertion : nil }
    // A float or adjustment can introduce a break between a line and
    // its insertion. The note's mark must travel with the note.
    enum Origin: Sendable { case vertical, line, afterFloat, afterAdjustment }
    var origin: Origin = .vertical
    var migratedFromLine: Bool { origin != .vertical }
    var stockCarry: StockFootnoteCarry?
    // A tentative insertion changes the goal while earlier breaks are
    // competing. Keep the complete list until the winning break is known.
    var splitMaxDepth: Int64 = 1_073_741_823
    var floatCost: Int64 = 0
    // Vertical contributions may lie between the last box and this note.
    var callerSpacing: (width: Int64, shrink: Int64) = (0, 0)
    var reservation = FootnoteReservation.whole
    var splitAfterBox: Int? { reservation.splitAfterBox }
    var reservedHeight: Int64 {
        reservation.isWaiting ? 0 : reservation.prefix?.heightAndDepth ?? (height + depth)
    }
    // The split depth caps only the insertion's own vbox. The standard
    // output routine unboxes it and sees the last node's original depth.
    var unboxedDepth: Int64 {
        guard let nodes = insertion?.box.verticalList else { return depth }
        for node in nodes.reversed() {
            switch node {
            case .box(let box): return box.depth
            case .rule(_, _, let value, _): return value
            case .glue, .kern: return 0
            default: continue
            }
        }
        return 0
    }
    func addUnboxedGlue(to flex: inout PageFlex) throws {
        guard let nodes = insertion?.box.verticalList else { return }
        for node in nodes {
            guard case .glue(let glue, _) = node else { continue }
            // Stock LaTeX also splits a copy of the column for its marks.
            // A nonzero infinite shrink fails there under -halt-on-error.
            guard glue.shrink.order == 0 || glue.shrink.amountSP == 0 else {
                throw EngineDiagnostic(point: source, reason: "Infinite shrink in an unboxed insertion is unsupported")
            }
            try flex.add(glue)
        }
    }

    var insertionPenalty: Int64 { reservation.penalty }

    // Only the selected cut is irreversible. Until then a competing
    // earlier break may still need the original insertion, including glue.
    func committingPrefix(_ cut: VerticalBreak, in layout: ParagraphLayout) throws -> ColumnFootnote {
        guard let material, let retained = material.retainingBox(before: cut, maxDepth: splitMaxDepth),
              let position = splitAfterBox else { throw unsupportedSplit }
        var selected = self
        selected.insertion = retained
        selected.height = retained.box.height
        selected.depth = retained.box.depth
        selected.page = try retained.page(in: layout, width: retained.box.width)
        selected.reservation = .end(afterBox: position)
        return selected
    }

    var wholeStockInsertion: NativeFootnoteInsertion? {
        guard !migratedFromLine, isLoneHorizontalBox, writes.isEmpty,
              splitAfterBox == nil else { return nil }
        return material
    }

    // Counting the painted boxes alone is insufficient. Even a trailing
    // skip or penalty can be a legal place to split an insertion.
    private var soleBox: StoredHorizontalBox? {
        guard let list = material?.box.verticalList, list.count == 1,
              case .box(let box) = list[0] else { return nil }
        return box
    }

    var isLoneHorizontalBox: Bool {
        guard let box = soleBox else { return false }
        return box.verticalList == nil
    }

    // A nested vbox is also indivisible when a line adjustment gives
    // us a cut before this insertion. Carry the outer list intact.
    var canReserveEnd: Bool {
        guard let box = soleBox else { return false }
        return box.verticalList == nil || origin == .afterAdjustment
    }
}

// Keep raw vertical nodes out of the by-value layout mark. The provisional
// page is sufficient for stock placement, but never for a live unvbox.
final class NativeFootnoteInsertion: Sendable {
    let register: Int
    let box: StoredHorizontalBox

    private let operations: [Int: Int]

    init(register: Int, box: StoredHorizontalBox, operations: [Int: Int]) {
        self.register = register
        self.box = box
        self.operations = operations
    }

    // TeX discards a lone glue on top of the remaining insertion.
    // No painted node, leader or write may disappear in this path.
    func retainingBox(before cut: VerticalBreak, maxDepth: Int64) -> NativeFootnoteInsertion? {
        guard cut.cut == 1, let nodes = box.verticalList, nodes.count == 2,
              case .box(let line) = nodes[0], line.verticalList == nil, case .glue(_, nil) = nodes[1],
              cut.heightAndDepth == line.height + line.depth else { return nil }
        var kept = box
        kept.verticalList = [nodes[0]]
        kept.depth = min(line.depth, maxDepth)
        kept.height = cut.heightAndDepth - kept.depth
        return NativeFootnoteInsertion(register: register, box: kept, operations: operations)
    }

    // Repacking an insertion never creates another shipout occurrence.
    func page(in layout: ParagraphLayout, width: Int64, offsets: [Int: Int64] = [:]) throws -> BarenPage {
        var adjusted = box
        adjusted.width = width
        var page = try layout.storedBoxPage(adjusted, role: "footnote", verticalOffsets: offsets)
        for i in page.rules.indices {
            if let id = page.rules[i].deferredIO {
                guard let copy = operations[id] else { throw BarenError("Unknown footnote operation") }
                page.rules[i].deferredIO = copy
            }
        }
        return page
    }
}

struct FootnoteSeparator: Sendable {
    var page = BarenPage(widthSP: 0, heightSP: 0)
    var height: Int64 = 0
    // @makecol uses the saved @maxdepth when reboxing the insertion.
    // Keep the output-time value for a second layout from the event log.
    var maximumDepth: Int64?
    var skip: TeXGlue?
    var insertionRegister: Int?
    var joins: [FootnoteJoin] = []
    // A live packing may retain its already observed carry-time fact.
    // Source replay does not sample current register glue to recreate it.
    var stockCarryPacking: StockFootnoteCarryPacking?
    var fixedWidth: Int64 = 0
    var runningRules: [Int] = []
    var ruleColor: DVIColorSpecial?

    mutating func resolveWidth(_ width: Int64) {
        for index in runningRules.reversed() {
            let rule = page.rules[index]
            if width == 0 { page.rules.remove(at: index) }
            else { page.rules[index] = PageRule(xSP: rule.xSP, ySP: rule.ySP, widthSP: width, heightSP: rule.heightSP) }
        }
        runningRules.removeAll()
    }
}

extension EngineJob {
    func insertColumnMaterial(at point: SourcePoint) throws {
        let index = try countIndex()
        // ltoutput's unstarred enlargement is an insertion with one
        // negative skip. Its box is consumed, never painted as a note.
        if index == 200, case .characterConstant(200)? = getMeaning(controlToken("@kludgeins")) {
            guard !inRestrictedHorizontalBox, verticalBoxLevels.isEmpty,
                  state.counts[index] == 1000, state.numberedDimensions[index] == 1_073_741_823,
                  glue(.numbered(index)) == TeXGlue(), state.boxes[index] == nil else {
                throw fail("Unsupported enlarged-page insertion context", at: point)
            }
            let box = try packVerticalBox(.insertion)
            guard let nodes = box.verticalList, nodes.count == 1,
                  case .glue(let skip, nil) = nodes[0], box.height == skip.widthSP, box.depth == 0 else {
                throw fail("An enlarged-page insertion requires a single vertical skip", at: point)
            }
            emit(.columnEnlargement(-box.height, point))
            return
        }
        guard case let .characterConstant(assigned)? = getMeaning(controlToken("footins")),
              !inRestrictedHorizontalBox, verticalBoxLevels.isEmpty else {
            throw fail("Unsupported insertion class or nested insertion")
        }
        if index != assigned {
            guard state.holdingInserts <= 0,
                  try pairedInsertionSteps()?.contains(where: { $0.register == index }) == true
                    || isLiveSingleColumnSeries(index) else {
                throw fail("Unsupported insertion class or nested insertion")
            }
        }
        guard state.counts[index] == 1000 else { throw fail("A scaled footnote insertion is unsupported") }
        tracksFootnoteShipouts = true
        var maxDepth: Int64 = 1_073_741_823
        var floatCost: Int64 = 0
        let note = try packVerticalBox(.insertion) {
            maxDepth = $0
            floatCost = self.state.pagePenalties.floating
        }
        guard let layout = pageProbe else { throw fail("Missing footnote material") }
        let replacements = try copyStoredOperations(note.writes, stored: false)
        let writes = note.writes.map { replacements[$0]! }
        // A single box has no interior vertical breakpoint. Longer notes can
        // contain several lines, whose insertion may require a partial split.
        let bodyBoxes = note.verticalList?.reduce(0) { count, node in
            switch node {
            case .box, .rule: return count + 1
            default: return count
            }
        } ?? 0
        let original = NativeFootnoteInsertion(register: index, box: note, operations: replacements)
        let page = try original.page(in: layout, width: note.width)
        emit(.columnFootnote(ColumnFootnote(page: page, height: note.height, depth: note.depth,
            skip: glue(.numbered(index)), limit: state.numberedDimensions[index] ?? 0,
            singleBox: bodyBoxes <= 1, writes: writes, source: point, insertion: original,
            canTransfer: state.boxes[index] == nil, supplementary: index != assigned, splitMaxDepth: maxDepth, floatCost: floatCost)))
    }

    // LaTeX evaluates the rule only when assembling a column. A later
    // redefinition therefore also applies to an earlier mark on that column.
    func footnoteSeparator(columnWidth: Int64, marks: TeXMarkSnapshot) throws -> FootnoteSeparator {
        let child = EngineJob(project: project, fontProfile: fontProfile, engineProfile: engineProfile)
        child.inheritTeXState(from: self)
        child.loader = loader
        child.activeOutputMarks = marks
        child.state.dimensions["columnwidth"] = columnWidth
        try child.push([child.controlToken("footnoterule")])
        var result = FootnoteSeparator(maximumDepth: state.dimensions["@maxdepth"])
        if case let .characterConstant(index)? = child.getMeaning(child.controlToken("footins")) {
            result.insertionRegister = index
            result.skip = child.glue(.numbered(index))
        }
        // The separator is read inside the column vbox. Its rules are
        // placed directly, but expansions can still query the last node.
        // Retain just that node, updating it after all operands are read.
        child.verticalBoxLevels = [InternalVerticalMode(group: 0)]
        func recordTail(_ node: PackedVerticalNode) {
            child.verticalBoxLevels[0].nodes = [node]
            child.verticalBoxLevels[0].refreshLastSkip()
        }
        // The driver sees the insertion skip. Its push then replaces the
        // visible tail before the separator reads any operands.
        if let skip = result.skip { recordTail(.glue(skip)) }
        if let push = try validateColumnColorReset(separator: child) {
            result.ruleColor = push
            recordTail(.color(push, child.controlToken("normalcolor").point))
        }
        while let token = try child.nextExpanded(ordinaryExecution: true) {
            switch child.primitiveName(token) {
            case "kern":
                let amount = try child.readDimension()
                result.height += amount
                recordTail(.kern(amount))
            case "vskip":
                let skip = try child.readGlue()
                guard skip.stretch.amountSP == 0, skip.shrink.amountSP == 0 else {
                    throw child.fail("Flexible glue in footnote separator is unsupported", at: token.point)
                }
                result.height += skip.widthSP
                recordTail(.glue(skip))
            case "hrule":
                guard case let .rule(width, height, depth, _) = try child.readHorizontalRule(at: token.point) else {
                    throw child.fail("Invalid footnote rule")
                }
                let ruleWidth = width ?? columnWidth
                result.fixedWidth = max(result.fixedWidth, width ?? 0)
                if ruleWidth > 0, height + depth > 0 {
                    if width == nil { result.runningRules.append(result.page.rules.count) }
                    result.page.rules.append(PageRule(xSP: 0, ySP: result.height, widthSP: ruleWidth, heightSP: height + depth))
                }
                result.height += height + depth
                recordTail(.rule(width: width, height: height, depth: depth, point: token.point))
            case "relax": break
            default:
                guard token.symbol.category == 10 else {
                    throw child.fail("Unsupported material in footnote separator: " + token.symbol.notation)
                }
            }
        }
        try spend(child.execution.count)
        try adoptFontStateAndMatches(from: child)
        return result
    }

    // Installed at the end of the format to preserve the source
    // coordinates of existing class and bibliography definitions.
    static let minipageFootnoteDefinitions = #"""
    \def\thempfootnote{{\itshape\@alph\c@mpfootnote}}
    \long\def\@mpfootnotetext#1{%
      \global\setbox\@mpfootins\vbox{%
        \unvbox\@mpfootins
        \reset@font\footnotesize
        \hsize\columnwidth
        \@parboxrestore
        \def\@currentcounter{mpfootnote}%
        \protected@edef\@currentlabel{%
          \csname p@mpfootnote\endcsname\@thefnmark}%
        \color@begingroup
          \@makefntext{%
            \rule\z@\footnotesep\ignorespaces#1\@finalstrut\strutbox}%
          \par
        \color@endgroup}}
    """#

    static let footnoteDefinitions = #"""
    \def\@width{width}\def\@height{height}\def\@depth{depth}
    \mathchardef\@MM=20000
    \def\@finalstrut#1{\unskip\ifhmode\nobreak\else\vskip-\baselineskip\fi
        \vrule\@width\z@\@height\z@\@depth\dp#1}

    \DeclareRobustCommand{\ensuremath}{\ifmmode\expandafter\@firstofone\else\expandafter\@ensuredmath\fi}
    \long\def\@ensuredmath#1{$\relax#1$}
    \DeclareRobustCommand\mbox[1]{\leavevmode\hbox{#1}}
    \def\unrestored@protected@xdef{\let\protect\@unexpandable@protect\xdef}
    \def\@makefnmark{\hbox{\@textsuperscript{\normalfont\@thefnmark}}}
    \DeclareRobustCommand*\textsuperscript[1]{%
      \@textsuperscript{\selectfont#1}}
    \def\@textsuperscript#1{%
      {\m@th\ensuremath{^{\mbox{\fontsize\sf@size\sf@size#1}}}}}
    \DeclareRobustCommand*\textsubscript[1]{%
      \@textsubscript{\selectfont#1}}%
    \def\@textsubscript#1{%
      {\m@th\ensuremath{_{\mbox{\fontsize\sf@size\sf@size#1}}}}}
    \def\fnsymbol#1{\expandafter\@fnsymbol\csname c@#1\endcsname}
    \protected\def\TextOrMath#1#2{\ifmmode#2\else#1\fi}
    \def\@fnsymbol#1{\ifcase#1\or\TextOrMath\textasteriskcentered*%
      \or\TextOrMath\textdagger\dagger
      \or\TextOrMath\textdaggerdbl\ddagger
      \or\TextOrMath\textsection\mathsection
      \or\TextOrMath\textparagraph\mathparagraph
      \or\TextOrMath\textbardbl\|%
      \or\TextOrMath{\textasteriskcentered\textasteriskcentered}{**}%
      \or\TextOrMath{\textdagger\textdagger}{\dagger\dagger}%
      \or\TextOrMath{\textdaggerdbl\textdaggerdbl}{\ddagger\ddagger}%
      \else\@latex@error{Counter too large}\@ehc\fi}
    \def\footnote{\@ifnextchar[\@xfootnote{\stepcounter\@mpfn
         \protected@xdef\@thefnmark{\thempfn}%
         \@footnotemark\@footnotetext}}
    \def\@xfootnote[#1]{%
       \begingroup
         \csname c@\@mpfn\endcsname #1\relax
         \unrestored@protected@xdef\@thefnmark{\thempfn}%
       \endgroup
       \@footnotemark\@footnotetext}
    \long\def\@footnotetext#1{\insert\footins{%
        \reset@font\footnotesize
        \interlinepenalty\interfootnotelinepenalty
        \splittopskip\footnotesep
        \splitmaxdepth \dp\strutbox \floatingpenalty \@MM
        \hsize\columnwidth \@parboxrestore
        \def\@currentcounter{footnote}%
        \protected@edef\@currentlabel{%
           \csname p@footnote\endcsname\@thefnmark
        }%
        \color@begingroup
          \@makefntext{%
            \rule\z@\footnotesep\ignorespaces#1\@finalstrut\strutbox}%
        \par
        \color@endgroup}}%
    \def\footnotemark{%
       \@ifnextchar[\@xfootnotemark
         {\stepcounter{footnote}%
          \protected@xdef\@thefnmark{\thefootnote}%
          \@footnotemark}}
    \def\@xfootnotemark[#1]{%
       \begingroup
          \c@footnote #1\relax
          \unrestored@protected@xdef\@thefnmark{\thefootnote}%
       \endgroup
       \@footnotemark}
    \def\@footnotemark{%
      \leavevmode
      \ifhmode\edef\@x@sf{\the\spacefactor}\nobreak\fi
      \@makefnmark
      \ifhmode\spacefactor\@x@sf\fi
      \relax}
    \def\footnotetext{%
         \@ifnextchar [\@xfootnotenext
           {\protected@xdef\@thefnmark{\thempfn}%
        \@footnotetext}}
    \def\@xfootnotenext[#1]{%
      \begingroup
         \csname c@\@mpfn\endcsname #1\relax
         \unrestored@protected@xdef\@thefnmark{\thempfn}%
      \endgroup
      \@footnotetext}
    \def\@mpfn{footnote}
    \def\thempfn{\thefootnote}

    \long\def\baren@jp@makefnmark{%
      \ifydir\hbox{}\hbox{\@textsuperscript{\normalfont\@thefnmark}}\hbox{}%
      \else\hbox{\yoko\@textsuperscript{\normalfont\@thefnmark}}\fi}
    \def\baren@jpfootnote{\inhibitglue
         \@ifnextchar[\@xfootnote{\stepcounter\@mpfn
         \protected@xdef\@thefnmark{\thempfn}%
         \@footnotemark\@footnotetext}}
    \def\baren@jpfootnotemark{\inhibitglue
       \@ifnextchar[\@xfootnotemark
         {\stepcounter{footnote}%
          \protected@xdef\@thefnmark{\thefootnote}%
          \@footnotemark}}
    \def\baren@jpfootnotetext{%
      \ifhmode\pltx@foot@penalty\lastpenalty\unpenalty\fi%
      \@ifnextchar [\@xfootnotenext
        {\protected@xdef\@thefnmark{\thempfn}%
         \@footnotetext}}
    \long\def\baren@jp@footnotetext#1{%
      \ifydir\def\@tempa{\yoko}\else\def\@tempa{\tate}\fi
      \insert\footins{\@tempa%
        \reset@font\footnotesize
        \interlinepenalty\interfootnotelinepenalty
        \splittopskip\footnotesep
        \splitmaxdepth \dp\strutbox \floatingpenalty \@MM
        \hsize\columnwidth \@parboxrestore
        \def\@currentcounter{footnote}%
        \protected@edef\@currentlabel{%
           \csname p@footnote\endcsname\@thefnmark
        }%
        \color@begingroup
          \@makefntext{%
            \rule\z@\footnotesep\ignorespaces#1\@finalstrut\strutbox}%
        \par
        \color@endgroup}\ifhmode\null\fi
        \ifnum\pltx@foot@penalty=\z@\else
          \penalty\pltx@foot@penalty
          \pltx@foot@penalty\z@
        \fi}
    \def\baren@jp@footnotemark{\leavevmode
      \ifhmode\edef\@x@sf{\the\spacefactor}\nobreak\fi
      \ifydir\@makefnmark
      \else\hbox to\z@{\hskip-.25zw\raise.9zh\@makefnmark\hss}\fi
      \ifhmode\spacefactor\@x@sf\fi\relax}
    """#
}
