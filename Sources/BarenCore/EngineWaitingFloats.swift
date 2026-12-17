extension EngineJob {
    func deferNativeFloatRegister(_ register: NativeFloatRegister, at source: SourcePoint) throws {
        guard register.placement != register.deferredPlacement else { return }
        guard state.counts[register.number] == register.placement,
              case .characterConstant(register.number)? = getMeaning(register.tokens[1]) else {
            throw fail("A waiting float register has changed", at: source)
        }
        try writeCount(register.number, value: register.deferredPlacement, global: true)
        let prefix = register.placement & 16 == 0 ? "!" : ""
        messages.append("LaTeX Warning: `" + prefix + "h' float specifier changed to `" + prefix + "ht'")
    }

    // These are copies for the output program, not a second schedule for
    // the page builder. A \copy can ship separately. The original ID must
    // remain pending until the placer actually selects the float.
    func packWaitingFloats(_ column: NativeColumnMaterial, in layout: inout ParagraphLayout,
                           emptyWrite: () throws -> PackedVerticalNode) throws -> [StoredHorizontalBox] {
        guard !column.waitingFloats.isEmpty else { return [] }
        for item in column.waitingFloats { try retainFloatOperations(item) }
        let boxes = try column.installFloats(column.waitingFloats, in: &layout, allocateID: allocateBoxID,
                                                     packFloat: packNativeFloatBox, emptyWrite: emptyWrite)
        guard try boxes.flatMap({ try layout.nativeColumnDestinations(in: $0) }) == column.waitingDestinations else {
            throw fail("The waiting float destinations do not match their registers")
        }
        return boxes
    }

    private func retainFloatOperations(_ item: NativeFloatBox) throws {
        for id in item.operations {
            guard let pending = io.pending[id] else {
                throw fail("Missing pending operation in a deferred float", at: item.source)
            }
            if let stored = io.storedWrites[id], stored !== pending {
                throw fail("A deferred float operation was replaced", at: item.source)
            }
            io.storedWrites[id] = pending
        }
    }

    // A class can measure a copy of the real list before admitting the
    // float. Leave its operations pending: repacking the copy gives each
    // occurrence an independent write ID, exactly as for waiting floats.
    func copyPendingFloatContents(register: Int, at point: SourcePoint) throws -> [PackedVerticalNode] {
        try advanceLayoutProbe()
        guard var layout = pageProbe, let (box, count) = layout.pendingFloatBox(register: register) else {
            throw fail("No retained float list to copy", at: point)
        }
        if let reason = NativeColumnMaterial.unsupportedNodes([.inTextFloat(box)]).first {
            throw fail("Cannot copy incomplete float material: " + reason, at: point)
        }
        try retainFloatOperations(box)
        let contents = try NativeColumnMaterial.installNodes(box.children, in: &layout,
            allocateID: allocateBoxID, packFloat: { _, _, _ in
                throw self.fail("Nested float copy is unsupported", at: point)
            }, emptyWrite: {
                let id = try self.queueOperation(.init(operation: .write(-1, []), point: point), stored: true)
                return .deferredIO(id, savesPosition: false, point)
            })
        guard contents.count == box.children.count, count <= contents.count else {
            throw fail("Incomplete inner float box", at: point)
        }
        // The kernel opens a second vbox inside the color wrapper. Keep
        // its glue and running rules confined to that rigid child; only
        // aftergroup nodes belong to the surrounding vertical list.
        pageProbe = layout
        let inner = try packVerticalNodes(Array(contents.prefix(count)), to: .natural,
            maxDepth: 0, at: box.source, observesPacking: false)
        return [.box(inner)] + contents.dropFirst(count)
    }

    struct MarginRegisters {
        let releases: [NativeFloatRegister]
        let free: [TeXSymbol]
        let hasWaiting: Bool
    }

    func exposeMarginFloats(_ column: NativeColumnMaterial, in layout: inout ParagraphLayout,
                            emptyWrite: () throws -> PackedVerticalNode) throws -> MarginRegisters? {
        guard let queues = column.floatQueues else { return nil }
        let items = queues.inPlacementOrder
        let releases = column.inTextFloatRegisters + items.map(\.register)
        let all = releases + column.waitingFloats.map(\.register)
        guard queues.deferred.isEmpty, !items.isEmpty,
              Set(all.map(\.number)).count == all.count,
              case .macro(let free)? = getMeaning(controlToken("@freelist")),
              free.prefix.isEmpty, free.delimiters.isEmpty, free.optionalFirst == nil,
              free.documentArguments == nil, !free.isOuter, !free.isLong, !free.isProtected else {
            throw fail("Invalid float registers at native column output")
        }
        let before = free.body.map(\.symbol)
        for item in items {
            let register = item.register
            guard state.counts[register.number] == register.deferredPlacement,
                  !before.contains(register.tokens[1].symbol) else {
                throw fail("A margin float register has changed or was released", at: item.source)
            }
        }
        let boxes = try column.installFloats(items, in: &layout, allocateID: allocateBoxID,
                                             packFloat: packNativeFloatBox, emptyWrite: emptyWrite)
        guard try boxes.flatMap({ try layout.nativeColumnDestinations(in: $0) }) == column.marginDestinations else {
            throw fail("The margin float destinations do not match their registers")
        }
        _ = try exposeDeferredFloats(queues, boxes: boxes, bodyColumn: true)
        return MarginRegisters(releases: releases, free: before + releases.flatMap { $0.tokens.map(\.symbol) },
                               hasWaiting: !column.waitingFloats.isEmpty)
    }

    // The live program may move, copy or discard material. It must
    // release the emptied registers once, globally and in list order.
    func validateMarginFloats(_ expected: MarginRegisters?, depth: Int) throws {
        guard let expected else { return }
        guard saved.count == depth + 1 else { throw fail("Missing margin float output group") }
        for snapshot in [state, saved[depth]] {
            var emptied = ["@empty", "@midlist", "@toplist", "@botlist"]
            if !expected.hasWaiting { emptied.append("@deferlist") }
            for name in emptied {
                guard case .macro(let list)? = snapshot.definitions[.control(name)],
                      list.prefix.isEmpty, list.delimiters.isEmpty, list.optionalFirst == nil,
                      list.documentArguments == nil, !list.isOuter, !list.isLong, !list.isProtected,
                      list.body.isEmpty else {
                    throw fail("A native column retained a margin float list")
                }
            }
            guard case .macro(let free)? = snapshot.definitions[.control("@freelist")],
                  free.prefix.isEmpty, free.delimiters.isEmpty, free.optionalFirst == nil,
                  free.documentArguments == nil, !free.isOuter, !free.isLong, !free.isProtected,
                  free.body.map(\.symbol) == expected.free else {
                throw fail("A native column changed the margin float release order")
            }
            for register in expected.releases {
                guard snapshot.boxes[register.number] == nil,
                      case .characterConstant(register.number)? = snapshot.definitions[register.tokens[1].symbol] else {
                    throw fail("A native column retained or reassigned a margin float register")
                }
            }
        }
    }

    // A local binding inside the output group disappears after physical
    // shipout. The next column can then reserve a margin or make a float page.
    func exposeWaitingFloats(_ items: [NativeFloatBox], boxes: [StoredHorizontalBox]) throws -> TeXMeaning? {
        guard !items.isEmpty else { return nil }
        guard items.count == boxes.count, Set(items.map(\.register.number)).count == items.count,
              sameMeaning(controlToken("@deferlist"), controlToken("@empty")) else {
            throw fail("A changed or invalid deferral list cannot receive the waiting floats")
        }
        for (item, box) in zip(items, boxes) {
            let register = item.register
            let number = register.number
            guard state.boxes[number] == nil, state.counts[number] == register.deferredPlacement,
                  case .characterConstant(number)? = getMeaning(register.tokens[1]) else {
                throw fail("A waiting float register has changed", at: item.source)
            }
            storeBox(box, in: number, global: false)
        }
        setTokenMacro("@deferlist", items.flatMap(\.register.tokens))
        return getMeaning(controlToken("@deferlist"))
    }

    func validateWaitingFloats(_ expected: TeXMeaning?, column: NativeColumnMaterial,
                               boxes: [StoredHorizontalBox], depth: Int) throws {
        guard !column.waitingFloats.isEmpty else { return }
        let list = TeXSymbol.control("@deferlist")
        guard let expected, saved.count == depth + 1,
              sameMeaning(state.definitions[list], expected, leftSymbol: list, rightSymbol: list),
              sameMeaning(saved[depth].definitions[list], saved[depth].definitions[.control("@empty")],
                          leftSymbol: list, rightSymbol: .control("@empty")) else {
            throw fail("Changing the waiting float list during column output is unsupported")
        }
        for (item, box) in zip(column.waitingFloats, boxes) {
            let register = item.register
            let number = register.number
            let flag = register.deferredPlacement
            guard let current = state.boxes[number], current.id == box.id,
                  current.width == box.width, current.height == box.height, current.depth == box.depth,
                  saved[depth].boxes[number] == nil,
                  state.counts[number] == flag, saved[depth].counts[number] == flag else {
                throw fail("Changing a waiting float register during column output is unsupported", at: item.source)
            }
            for snapshot in [state, saved[depth]] {
                let symbol = register.tokens[1].symbol
                guard case .characterConstant(number)? = snapshot.definitions[symbol],
                      case .macro(let free)? = snapshot.definitions[.control("@freelist")],
                      !free.body.contains(where: { $0.symbol == symbol }) else {
                    throw fail("A waiting float was reassigned or released during column output", at: item.source)
                }
            }
        }
    }
}
