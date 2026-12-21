// The native builder and TeX box primitives share one job and one material
// identity space. Only their layout consumption contexts are separated.
extension EngineJob {
    // A here-float contributes its vbox immediately. The register stays
    // reserved (and void) on @midlist until the make-column program runs.
    func requireInTextFloatRegisters(_ registers: [NativeFloatRegister]) throws {
        let list = TeXMacro(prefix: [], delimiters: [], body: registers.flatMap(\.tokens), optionalFirst: nil)
        let mid = controlToken("@midlist")
        guard sameMeaning(getMeaning(mid), .macro(list), leftSymbol: mid.symbol, rightSymbol: mid.symbol) else {
            throw fail("Changed in-text float list during native column output")
        }
        for register in registers {
            guard state.boxes[register.number] == nil,
                  case .characterConstant(register.number)? = getMeaning(register.tokens[1]) else {
                throw fail("An in-text float register was occupied or reassigned")
            }
        }
    }

    func admitInTextFloatRegister(_ register: NativeFloatRegister, after previous: [NativeFloatRegister]) throws {
        try requireInTextFloatRegisters(previous)
        setTokenMacro("@midlist", previous.flatMap(\.tokens) + register.tokens, global: true)
    }

    // Allocate before a float's body is read. A later clearpage may encounter
    // these registers in a different order (top, bottom, deferred).
    func reserveNativeFloatRegister(type: Int64, options: String, at source: SourcePoint) throws -> NativeFloatRegister {
        guard case .macro(let free)? = getMeaning(controlToken("@freelist")),
              free.prefix.isEmpty, free.delimiters.isEmpty, free.optionalFirst == nil,
              free.documentArguments == nil, !free.isOuter else {
            throw fail("Unsupported float register list", at: source)
        }
        guard free.body.count >= 2 else {
            throw fail("Too many unprocessed floats", at: source)
        }
        let marker = free.body[0], register = free.body[1]
        guard marker.symbol == .control("@elt"), !marker.protected, !marker.frozenRelax,
              case .control(let name) = register.symbol, name.hasPrefix("bx@"),
              !register.protected, !register.frozenRelax,
              case .characterConstant(let number)? = getMeaning(register),
              try hasKernelMeaning(register, named: name), state.boxes[number] == nil,
              !free.body.dropFirst(2).contains(where: { $0.symbol == register.symbol }) else {
            throw fail("Unsupported float register during native column handoff", at: source)
        }
        var flags: Int64 = options.contains("!") ? 0 : 16
        for (i, option) in "htbp".enumerated() where options.contains(option) {
            flags |= 1 << i
        }
        // The class's caption still runs inside the float environment.
        // It can distinguish figure/table via the same temporary counts
        // used by @xfloat, before the environment restores the outer pair.
        guard state.globalDefinitions == 0, afterAssignmentToken == nil,
              case .countRegister(let combined)? = getMeaning(controlToken("@tempcnta")),
              case .countRegister(let category)? = getMeaning(controlToken("@tempcntb")),
              try hasKernelMeaning(controlToken("@tempcnta"), named: "@tempcnta"),
              try hasKernelMeaning(controlToken("@tempcntb"), named: "@tempcntb") else {
            throw fail("Unsupported placement count assignment in a native float", at: source)
        }
        let placementType = type * 32
        let placement = placementType + flags
        try writeCount(category, value: placementType, global: false)
        try writeCount(combined, value: placement, global: false)
        try writeCount(number, value: placement, global: true)
        setTokenMacro("@freelist", Array(free.body.dropFirst(2)), global: true)
        setTokenMacro("@currbox", [register])
        return NativeFloatRegister(number: number, placement: placement, tokens: [marker, register])
    }

    // Stock output owns the paint directly. Live @makecol and @makefcolumn
    // instead return their registers through the actual macro program.
    func releaseNativeFloatRegisters(_ registers: [NativeFloatRegister], inText: [NativeFloatRegister]) throws {
        guard !registers.isEmpty else { return }
        guard case .macro(let free)? = getMeaning(controlToken("@freelist")),
              free.prefix.isEmpty, free.delimiters.isEmpty, free.optionalFirst == nil,
              free.documentArguments == nil, !free.isOuter,
              Set(registers.map(\.number)).count == registers.count else {
            throw fail("Invalid float register list during page output")
        }
        for register in registers {
            guard state.boxes[register.number] == nil,
                  !free.body.contains(where: { $0.symbol == register.tokens[1].symbol }) else {
                throw fail("A pending float register is occupied or already free")
            }
        }
        let released = try free.body.tokens(in: self) + registers.flatMap(\.tokens)
        if !inText.isEmpty {
            try requireInTextFloatRegisters(inText)
            setTokenMacro("@midlist", [], global: true)
        }
        setTokenMacro("@freelist", released, global: true)
    }

    func exposeDeferredFloats(_ queues: NativeFloatQueues, boxes: [StoredHorizontalBox],
                              bodyColumn: Bool = false) throws -> [Int] {
        let originals = queues.inPlacementOrder
        guard !boxes.isEmpty, originals.count == boxes.count,
              Set(originals.map(\.register.number)).count == boxes.count,
              sameMeaning(controlToken("@deferlist"), controlToken("@empty")) else {
            throw fail("Invalid native deferred float list")
        }
        for (name, list) in [("@toplist", queues.top), ("@botlist", queues.bottom)] {
            // A single builder event can transfer a waiting float and
            // immediately ship that column. Check the last *published*
            // placeholder before installing the newly selected list.
            let occupied = name == "@toplist" ? lastFloatQueues.top : lastFloatQueues.bottom
            let expected = (bodyColumn ? occupied : !list.isEmpty) ? unexposedFloatList(name) : []
            guard case .macro(let macro)? = getMeaning(controlToken(name)),
                  macro.prefix.isEmpty, macro.delimiters.isEmpty, macro.optionalFirst == nil,
                  macro.documentArguments == nil, !macro.isOuter,
                  macro.body.map(\.symbol) == expected.map(\.symbol) else {
                throw fail("A changed " + name + " cannot receive the native float queue")
            }
        }
        for (item, box) in zip(originals, boxes) {
            let register = item.register
            guard state.boxes[register.number] == nil,
                  case .characterConstant(let number)? = getMeaning(register.tokens[1]), number == register.number else {
                throw fail("Unsupported float register during native column handoff", at: item.source)
            }
            storeBox(box, in: number, global: true)
        }
        for (name, list) in [("@toplist", queues.top), ("@botlist", queues.bottom), ("@deferlist", queues.deferred)] {
            setTokenMacro(name, list.flatMap(\.register.tokens), global: true)
        }
        return originals.map(\.register.number)
    }

    // Pack from the original children in the isolated column layout. Packing
    // gives each stored write a new ID. The provisional page never ships it.
    func packNativeFloatBox(_ original: NativeFloatBox, children: [PackedVerticalNode],
                               in layout: inout ParagraphLayout) throws -> StoredHorizontalBox {
        let previous = pageProbe
        defer { pageProbe = previous }
        pageProbe = layout
        let box = try packVerticalNodes(children, to: .natural, maxDepth: 0, at: original.source,
                                        observesPacking: false)
        guard box.height == original.height, box.depth == 0,
              box.writes.count == original.operations.count, let packed = pageProbe else {
            throw fail("Float dimensions or writes changed during native column handoff", at: original.source)
        }
        layout = packed
        return box
    }

    private struct ExposedFootnotes {
        var registers: [Int] = []
        var scratch: (register: GlueRegister, value: TeXGlue)?
    }

    private func exposeNativeFootnotes(_ notes: [ColumnFootnote], at source: SourcePoint) throws -> ExposedFootnotes {
        var exposed = ExposedFootnotes()
        guard !notes.isEmpty else { return exposed }
        guard case .characterConstant(let primary)? = getMeaning(controlToken("footins")) else {
            throw fail("Missing primary insertion register", at: source)
        }
        var allowed = Set([primary])
        if notes.contains(where: { $0.supplementary }) {
            let present = Set(notes.compactMap { $0.material?.register })
            guard let series = try wrappedColumnBuilder()?.series,
                  let last = series.entries.last(where: { present.contains($0.register) }),
                  try hasKernelMeaning(controlToken("@tempskipa"), named: "@tempskipa"),
                  case .skipRegister(let scratch)? = getMeaning(controlToken("@tempskipa")) else {
                throw fail("Missing live builder or scratch skip for supplementary insertions", at: source)
            }
            // The wrapper leaves the last nonempty series' skip in a local
            // scratch register. Check both the exact value and its scope.
            exposed.scratch = (.numbered(scratch), glue(.numbered(last.register)))
            allowed.formUnion(series.entries.map(\.register))
        }
        var byRegister: [Int: [ColumnFootnote]] = [:]
        for note in notes {
            guard let index = note.material?.register, allowed.contains(index),
                  note.supplementary == (index != primary) else {
                throw fail("Missing or changed original footnote insertion", at: note.source)
            }
            if byRegister[index] == nil { exposed.registers.append(index) }
            byRegister[index, default: []].append(note)
        }
        // Install in encounter order. The live output token list owns
        // the actual join order, separators and deferred operations.
        for index in exposed.registers {
            guard let group = byRegister[index] else { throw fail("Missing insertion group", at: source) }
            try installNativeFootnotes(group, in: index, at: source)
        }
        return exposed
    }

    private func installNativeFootnotes(_ notes: [ColumnFootnote], in index: Int, at source: SourcePoint) throws {
        guard index != 255, state.boxes[index] == nil, state.counts[index] == 1000 else {
            throw fail("A live column needs an empty unscaled footnote register", at: source)
        }
        var list: [PackedVerticalNode] = []
        var writes: [Int] = []
        for note in notes {
            guard let material = note.material, material.register == index,
                  let nodes = material.box.verticalList, material.box.writes.count == note.writes.count else {
                throw fail("Missing or changed original footnote insertion", at: note.source)
            }
            list.append(contentsOf: nodes)
            for (pending, stored) in zip(note.writes, material.box.writes) {
                guard let operation = io.pending[pending], operation === io.storedWrites[stored] else {
                    throw fail("A provisional footnote operation differs from the stored operation", at: note.source)
                }
            }
            writes.append(contentsOf: material.box.writes)
        }
        // TeX concatenates insertion lists. Packing the children and later
        // unboxing this register creates fresh IDs for the same operations.
        let packed = try packVerticalNodes(list, to: .natural, maxDepth: 1_073_741_823, at: source)
        guard packed.writes.count == writes.count,
              zip(packed.writes, writes).allSatisfy({ io.storedWrites[$0] === io.storedWrites[$1] }) else {
            throw fail("The footnote register's operations do not match its raw nodes", at: source)
        }
        // Remove only the provisional copies for this column. Carried notes
        // remain pending. Consuming, discarding or copying the real register
        // below is ordinary TeX box ownership from this point on.
        for note in notes {
            for id in Set(note.writes) {
                guard io.takePending(id) != nil else {
                    throw fail("Missing provisional footnote operation", at: note.source)
                }
            }
        }
        storeBox(packed, in: index, global: true)
    }

    // amsart appends a void test for the copyright insertion. None
    // of its contents can be dropped, even under a saved @makecol.
    private func hasEmptyCopyrightInsertion() throws -> Bool {
        guard let wrapped = try pairedColumnBuilder(),
              let base = standardOutputMacroSymbols(try Self.kernelControlMeaning("@combinefloats")),
              case .macro(let combiner)? = getMeaning(controlToken("@combinefloats")),
              !combiner.isProtected, !combiner.body.contains(where: { $0.alignmentEnd }),
              standardOutputMacroSymbols(.macro(combiner)) == base +
                  ["ifvoid", "copyins", "else", "@cflci", "fi"].map({ .control($0) }),
              ["ifvoid", "else", "fi"].allSatisfy({ isOriginalPrimitive(controlToken($0)) }),
              case .macro(let attach)? = getMeaning(controlToken("@cflci")), !attach.isOuter,
              case .characterConstant(let primary)? = getMeaning(controlToken("footins")),
              case .characterConstant(let index)? = getMeaning(controlToken("copyins")),
              index != primary, index != packedFloatRegister, state.boxes[index] == nil, classFloats == nil,
              wrapped.series?.entries.contains(where: { $0.register == index }) != true else { return false }
        // The format allocates insertions down from 199 until the ordinary
        // register pool collides, then takes a box off the float free list.
        // Neither an unallocated float nor a scratch/output box is an insertion.
        if (196...199).contains(index) {
            return try hasKernelMeaning(controlToken("insc@unt"), named: "insc@unt") &&
                state.counts[20, default: 200] <= Int64(index)
        }
        // The native placer owns the boxes, so top/bottom floats do not
        // shorten the format's 52 pairs. newinsert replaces a consumed pair
        // with an extended one. A class-managed queue was excluded above.
        guard (201...252).contains(index),
              let free = try? classFloatList("@freelist"), free.count == 104 else { return false }
        for i in stride(from: 0, to: free.count, by: 2) {
            guard free[i] == .control("@elt"), let name = free[i + 1].name else { return false }
            switch getMeaning(controlToken(name)) {
            case .characterConstant(let number)?: if number == index { return false }
            case .mathCharacterConstant(let number)? where number > 255: break
            default: return false
            }
        }
        return true
    }

    // Use one list for deciding when to run the real column builder and
    // for rejecting changes on frames that only support stock output.
    func changedColumnHelper(_ queues: FloatQueueOccupancy?, observedBuilder: Bool = false) throws -> String? {
        var names = observedBuilder ? ["@combinefloats"] : ["@makecol", "@combinefloats"]
        if engineProfile.isJapanese { names.append("pltx@adjust@wd@outputbox") }
        // Only helpers reached by selected lists can affect this column.
        // While recording references the break is unknown, so consider both.
        let top = queues?.top ?? true
        let bottom = queues?.bottom ?? true
        if top || bottom { names.append("@comflelt") }
        if top { names += ["@cflt", "topfigrule"] }
        if bottom { names += ["@cflb", "botfigrule"] }
        for name in names {
            if try !hasKernelMeaning(controlToken(name), named: name) {
                if name == "@combinefloats", observedBuilder, try hasEmptyCopyrightInsertion() { continue }
                return name
            }
        }
        return nil
    }

    // The standard page adapter ends after @opcol. If the document
    // changes the continuation, run the complete token list so the live
    // program can inspect the waiting registers and the next column.
    func needsLiveColumnStart() throws -> Bool {
        guard document, pageProfileActive, state.customOutputAt == nil,
              try !hasKernelMeaning(controlToken("@startcolumn"), named: "@startcolumn") else { return false }
        guard !inTwoColumns, !usesBuiltinDocumentClass else {
            throw fail("A changed @startcolumn requires a single native class column")
        }
        return true
    }

    func needsLiveNativeColumnOutput(_ queues: FloatQueueOccupancy? = nil) throws -> Bool {
        // Their existing native adapters retain their own output-entry and
        // unsupported-helper checks; the real-box handoff is single-column.
        if inTwoColumns || usesBuiltinDocumentClass { return false }
        // A custom routine can return a previously unanchored label and
        // restore standard output. Resolve the first surviving write before
        // giving a later occurrence of that name its own destination.
        if io.needsDestinationRecovery(refs.withheld) { return true }
        if let id = state.classHeadID, id < 0 { return true }
        if afterAssignmentToken != nil { return true }
        return try changedColumnHelper(queues) != nil
    }

    // Natural page selection can read a second definition before the
    // helper drops the first one. Recover its physical location from the
    // matching label write, without running the write or the helper twice.
    func replacementDestinations(_ names: [String], box: StoredHorizontalBox,
                                 layout: ParagraphLayout) throws -> [Int: String] {
        guard !box.writes.isEmpty, !refs.withheld.isEmpty || !names.isEmpty else { return [:] }
        var candidates = refs.withheld.union(names)
        let existing = Set(try layout.nativeColumnDestinations(in: box))
        var replacements: [Int: String] = [:]
        for id in box.writes {
            guard case let .label(_, key, record)? = io.storedWrites[id]?.operation,
                  candidates.remove(key) != nil, record.occurrence == .pendingDuplicate else { continue }
            // A helper may put a later label before a saved, already
            // anchored definition. Never silently attach it to the latter.
            guard !existing.contains(key) else {
                throw fail("Reordering a repeated label before its saved destination is unsupported")
            }
            replacements[id] = key
        }
        return replacements
    }

    func withholdColumnDestinations(_ names: [String]) {
        for name in names where refs.emitted.contains(name) { refs.withheld.insert(name) }
    }

    func releaseColumnDestinations(on page: BarenPage) {
        for anchor in page.anchors { refs.withheld.remove(anchor.id) }
    }

    func validateWithheldColumnDestinations() throws {
        guard refs.withheld.isDisjoint(with: refs.repeatedWithoutWrite) else {
            throw fail("A discarded repeated label without an auxiliary write is unsupported")
        }
    }

    func applyNativeColumnOutput<Result>(_ column: NativeColumnMaterial,
        consume: (NativeColumnOutput) throws -> Result) throws -> Result {
        try withNativeColumnOutput(column, at: point) { box, material in
            // TeX suppresses interline glue at its ignore-depth sentinel. The
            // finite physical frame uses ordinary baseline glue, so accepting
            // this depth would place the folio incorrectly.
            guard box.depth > InterlineGap.ignoredDepth else {
                throw self.fail("Returned native column depth at or below -1000pt is unsupported")
            }
            // The suspended builder needs the value that survives this
            // output group. The live value may be a helper-local assignment;
            // global assignments also update this saved restoration state.
            guard let restoredMaximumDepth = self.saved.last?.dimensions["maxdepth", default: 0] else {
                throw self.fail("Missing native column output-group restoration state")
            }
            let replacements = try self.copyStoredOperations(box.writes, stored: false)
            let destinations = column.destinations + column.marginDestinations
            let recovered = try self.replacementDestinations(destinations, box: box, layout: material)
            var page = try material.storedBoxPage(box, role: "body", allowNavigation: true,
                                                  destinationsAtWrites: recovered)
            for index in page.rules.indices {
                if let id = page.rules[index].deferredIO {
                    guard let replacement = replacements[id] else {
                        throw self.fail("A returned native column contains an unowned stream operation")
                    }
                    page.rules[index].deferredIO = replacement
                }
            }
            // A label in a discarded box never wrote its definition. A
            // later occurrence can supply the first physical destination.
            self.withholdColumnDestinations(destinations)
            self.releaseColumnDestinations(on: page)
            try self.validateWithheldColumnDestinations()
            let packed = PackedNativeColumn(page: page, height: box.height, depth: box.depth,
                maximumDepth: restoredMaximumDepth,
                pageDimensions: self.standardOutputDimensions ?? column.entry.dimensions)
            return try consume(NativeColumnOutput(packed: packed, writes: box.writes.map { replacements[$0]! },
                                                  material: material))
        }
    }

    // Keep the output group alive while its caller adopts the returned box,
    // runs physical writes and shipout hooks, and advances the page counter.
    func withNativeColumnOutput<Result>(_ column: NativeColumnMaterial, at source: SourcePoint,
        consume: (StoredHorizontalBox, ParagraphLayout) throws -> Result) throws -> Result {
        if column.entry.penalty == -10_001 { try prepareNativeClearPage(atEntry: false) }
        guard column.unsupportedReasons.isEmpty else {
            throw fail("Incomplete native column material: " + column.unsupportedReasons.joined(separator: "; "), at: source)
        }
        guard !isMeasuringNativeColumn, standardOutputDimensions == nil,
              !isPackingStandardOutputLayer, !isApplyingPageCounterActions,
              !inMathMode, pending.isEmpty, verticalBoxLevels.isEmpty else {
            throw fail("Nested or pending material in a native column handoff is unsupported", at: source)
        }
        guard !inTwoColumns, state.globalDefinitions == 0, saved.count < 512 else {
            throw fail("Native column handoff requires a single column and ordinary assignment scope", at: source)
        }
        guard state.boxes[255] == nil else { throw fail("Output box 255 is not void before page output", at: source) }
        for id in Set(column.deferredOperations) {
            guard io.pending[id] != nil || io.storedWrites[id] != nil else {
                throw fail("Missing native column stream operation", at: source)
            }
        }
        let mid = column.inTextFloatRegisters
        if !mid.isEmpty { try requireInTextFloatRegisters(mid) }
        let oldLayout = pageProbe
        let oldIndex = pageProbeIndex
        let firstEvent = events.count
        let oldGeometry = explicitGeometry
        let oldSpanningDirty = spanningSettingsDirty
        let oldState = state
        let oldHyphenation = outputFontHyphenation
        pageProbe = column.layouts.measurement
        pageProbeIndex = firstEvent
        isMeasuringNativeColumn = true
        defer {
            events.removeSubrange(firstEvent..<events.count)
            pageProbe = oldLayout
            pageProbeIndex = oldIndex
            explicitGeometry = oldGeometry
            spanningSettingsDirty = oldSpanningDirty
            isMeasuringNativeColumn = false
        }
        // Original pending nodes now belong to box255. Copies made by TeX
        // allocate independent operations; no original write may be shipped
        // again from the suspended page's pending-I/O array.
        for id in Set(column.deferredOperations) {
            if let operation = io.takePending(id) { io.storedWrites[id] = operation }
        }
        var measurement = pageProbe!
        func emptyWrite() throws -> PackedVerticalNode {
            let id = try self.queueOperation(.init(operation: .write(-1, []), point: source), stored: true)
            return .deferredIO(id, savesPosition: false, source)
        }
        let nodes = try column.install(in: &measurement, allocateID: allocateBoxID,
                                       packFloat: packNativeFloatBox, emptyWrite: emptyWrite)
        let margins = try exposeMarginFloats(column, in: &measurement, emptyWrite: emptyWrite)
        let waitingBoxes = try packWaitingFloats(column, in: &measurement, emptyWrite: emptyWrite)
        pageProbe = measurement
        let exposed = try exposeNativeFootnotes(column.footnotes, at: source)
        let original = try packVerticalNodes(nodes, to: .to(column.goal), maxDepth: column.maximumDepth, at: source)
        // Verify the transfer before TeX can intentionally discard, split
        // or copy this box. A missing node must not look like a real discard.
        try advanceNativeColumnProbe()
        guard let probe = pageProbe, try probe.nativeColumnDestinations(in: original) == column.destinations else {
            throw fail("The selected column's destinations do not match the packed box", at: source)
        }
        storeBox(original, in: 255, global: true)
        try applyStandardOutputTransitions([StandardOutputTransition(penalty: column.entry.penalty, ships: false,
            writes: [], pageDimensions: column.entry.dimensions)])
        let scope = activateStandardOutputEntry(column.entry)
        beginGroup(.output, semi: false)
        isApplyingPageCounterActions = true
        defer {
            isApplyingPageCounterActions = false
            discardStandardOutputEntry(scope)
            pageDiscardList.removeAll(keepingCapacity: true)
        }
        let waiting = try exposeWaitingFloats(column.waitingFloats, boxes: waitingBoxes)
        // box255 exists before this first assignment, so a chained
        // afterassignment can inspect it and then the real outputbox transfer.
        var program = [controlToken("let"), controlToken("par"), controlToken("@@par")]
        if column.wrapsClearedInsertions {
            // Follow the nonempty-footins branch of \@doclearpage.
            // Box 255 must be packed before the wrapping vbox runs.
            program += [controlToken("setbox"), controlToken("@cclv"), controlToken("vbox")]
            program += braceKeyArgument([controlToken("box"), controlToken("@cclv"), controlToken("vfil")])
        }
        program.append(controlToken("@makecol"))
        try scanArgument(program) {
            while let token = try nextExpanded(ordinaryExecution: true) {
                if token.symbol.category == 10 { continue }
                try execute(token)
                try advanceNativeColumnProbe()
                guard state.globalDefinitions == 0 else {
                    throw fail("Standard-output entry actions with nonzero globaldefs are unsupported", at: source)
                }
            }
        }
        try advanceNativeColumnProbe()
        guard saved.count == scope.depth + 1, groups.last?.kind == .output,
              !inMathMode, state.globalDefinitions == 0, afterAssignmentToken == nil else {
            throw fail("Unbalanced groups or pending assignment in a native column helper", at: source)
        }
        guard state.boxes[255] == nil else { throw fail("Output routine did not use all of box 255", at: source) }
        for index in exposed.registers where state.boxes[index] != nil || saved[scope.depth].boxes[index] != nil {
            throw fail("A native column helper retained the footnote insertion", at: source)
        }
        let outputRegister = try scanArgument([controlToken("@outputbox")]) { try countIndex() }
        guard let result = state.boxes[outputRegister], let layout = pageProbe else {
            throw fail("A void native column output box has no page handoff", at: source)
        }
        // The suspended outer builder cannot yet accept changed page or
        // paragraph geometry. Box-local changes have already been restored;
        // reject remaining changes instead of silently deleting their events.
        var expectedGlues = oldState.glues
        if let scratch = exposed.scratch {
            guard saved[scope.depth].glues == oldState.glues else {
                throw fail("Persistent skip assignment in supplementary footnotes", at: source)
            }
            expectedGlues[scratch.register] = scratch.value
        }
        let layoutDimensions = oldState.dimensions.filter { $0.key != "maxdepth" }
        guard state.dimensions.filter({ $0.key != "maxdepth" }) == layoutDimensions,
              state.glues == expectedGlues, state.paragraph == oldState.paragraph,
              state.pagePenalties == oldState.pagePenalties,
              state.font.selections == oldState.font.selections,
              saved[scope.depth].font.hasSameNativeOutputState(as: oldState.font),
              state.spaceFactorCodes == oldState.spaceFactorCodes,
              outputFontHyphenation.preserves(oldHyphenation) else {
            throw fail("Persistent layout changes in a native column helper are unsupported", at: source)
        }
        // Physical output owns its own execution/measurement contexts. The
        // live output snapshot continues to prevent recursive column entry.
        isApplyingPageCounterActions = false
        isMeasuringNativeColumn = false
        pageProbe = nil
        try validateMarginFloats(margins, depth: scope.depth)
        try validateWaitingFloats(waiting, column: column, boxes: waitingBoxes, depth: scope.depth)
        if margins != nil {
            // The lists are already empty globally. Shipout callbacks may
            // inspect the next state while the output group is still live.
            lastFloatQueues.top = false
            lastFloatQueues.bottom = false
        }
        let value = try runLivePageWrapper(liveOverride: column.hasLivePageOverride) {
            if livePageActionPending {
                guard let box = state.boxes[outputRegister], box.id == result.id,
                      box.width == result.width, box.height == result.height, box.depth == result.depth,
                      try scanArgument([controlToken("@outputbox")], { try countIndex() }) == outputRegister else {
                    throw fail("A changed output box in a physical page wrapper is unsupported")
                }
            }
            takeBox(outputRegister)
            // The wrapper has seen the actual box. Only a live header
            // needs its dimensions after the transfer to the page builder.
            guard !inTwoColumns else { return try consume(result, layout) }
            guard detachedOutputBox == nil else { throw fail("Nested physical output box") }
            detachedOutputBox = (outputRegister, RunningOutputBox(result), false)
            defer { detachedOutputBox = nil }
            return try consume(result, layout)
        }
        try validateMarginFloats(margins, depth: scope.depth)
        try validateWaitingFloats(waiting, column: column, boxes: waitingBoxes, depth: scope.depth)
        return value
    }

    func advanceNativeColumnProbe() throws {
        flushText()
        while pageProbeIndex < events.count {
            let event = events[pageProbeIndex]
            if isPackingRunningPageMaterial {
                switch event {
                case .thisPageStyle, .namedPageStyleOverride, .onceHeadError, .classRunningHead(_, once: true),
                     .outerFolioPrefix(_, once: true), .plainFooterSize(_, once: true),
                     .plainRunningFont(_, once: true), .plainFolioError(_, once: true):
                    throw fail("One-shot page style changes inside live running material are unsupported")
                default: break
                }
            }
            switch event {
            case .textBoundary, .completedNaturalBoxPack, .beginBoxMeasurement, .beginPackedParagraph, .beginDiscretionaryList,
                 .dimension, .verticalGlue, .paragraphParameters, .pagePenalties, .fontFace, .fontSelection,
                 .fontHyphenation, .textFontParameter, .spaceFactorCodes:
                break
            case .hyphenationExceptions, .languageHyphenationExceptions:
                throw fail("Hyphenation table changes in a native column helper are unsupported")
            default:
                guard pageProbe?.isMeasuringNativeColumnBox == true else {
                    throw fail("Outer material from a native column helper is unsupported")
                }
            }
            guard var builder = pageProbe else { throw fail("Missing native column measurement layout") }
            pageProbe = nil
            do { try builder.consume(event) }
            catch { pageProbe = builder; throw error }
            pageProbe = builder
            pageProbeIndex += 1
        }
    }
}
