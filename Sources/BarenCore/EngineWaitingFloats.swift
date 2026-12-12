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
        for item in column.waitingFloats {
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
        let boxes = try column.installDeferredFloats(in: &layout, allocateID: allocateBoxID,
                                                     packFloat: packNativeFloatBox, emptyWrite: emptyWrite)
        guard try boxes.flatMap({ try layout.nativeColumnDestinations(in: $0) }) == column.waitingDestinations else {
            throw fail("The waiting float destinations do not match their registers")
        }
        return boxes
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
