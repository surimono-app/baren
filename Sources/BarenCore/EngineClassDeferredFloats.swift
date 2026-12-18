// A class can own both a float already returned to the text and the
// following float which did not fit. Do not install those boxes again in
// the stock page builder. Follow their registers across output groups.
extension EngineJob {
    struct ClassDeferredFloats {
        struct Item {
            let register: NativeFloatRegister
            let box: StoredHorizontalBox

            func matches(_ other: StoredHorizontalBox?) -> Bool {
                guard let other else { return false }
                return box.id == other.id && box.material == other.material
                    && box.width == other.width && box.height == other.height
                    && box.depth == other.depth && box.horizontalShift == other.horizontalShift
                    && box.writes == other.writes
            }
        }

        struct Reservation {
            let columnHeight: Int64
            let topRoom: Int64
            let bottomRoom: Int64?
            let doubleTopRoom: Int64?
            let minimum: Int64?
            let used: Int64
        }

        var items: [Item] = []
        var top: Reservation?
        var taken = 0
        var printed = false

        var symbols: [TeXSymbol] { items.flatMap { $0.register.tokens.map(\.symbol) } }
    }

    // A class can flush a selected column with a sequence of boxes,
    // marks and penalties and no further text. Keep the original prefix
    // and any later unboxing on the same builder as that reservation.
    var hasReservedClassColumn: Bool { classFloats?.waiting.top != nil }

    // During clearpage some classes temporarily remove all quota limits.
    // This affects admission of more floats, never the space already
    // charged to the column. A single changed limit is not that protocol.
    func hasClearedFloatLimits(_ snapshot: TeXState) -> Bool {
        let max: Int64 = 1_073_741_823
        guard snapshot.dimensions["@toproom"] == max, snapshot.dimensions["@botroom"] == max,
              snapshot.dimensions["@dbltoproom"] == max, snapshot.dimensions["@textmin"] == 0,
              snapshot.dimensions["@fpmin"] == 0 else { return false }
        var seen = Set<Int>()
        for key in ["@topnum", "@botnum", "@colnum", "@dbltopnum"] {
            guard case .countRegister(let index)? = snapshot.definitions[.control(key)],
                  seen.insert(index).inserted, snapshot.counts[index] == max else { return false }
        }
        return true
    }

    // The class re-evaluates @floatplacement for the next column. It
    // reloads the configured quotas, not the counters already spent on
    // the previous page. @textmin is scratch space; the clear-page
    // program sets it to zero until the next placement calculation.
    func checkRestoredClassLimits(from before: TeXState) throws {
        guard state.dimensions["@textmin"] == 0 else { throw fail("Changed class float minimum") }
        for (quota, counter) in [("@topnum", "c@topnumber"), ("@botnum", "c@bottomnumber"),
                                 ("@colnum", "c@totalnumber"), ("@dbltopnum", "c@dbltopnumber")] {
            guard case .countRegister(let index)? = before.definitions[.control(quota)],
                  case .countRegister(index)? = state.definitions[.control(quota)],
                  case .countRegister(let base)? = before.definitions[.control(counter)],
                  case .countRegister(base)? = state.definitions[.control(counter)],
                  let expected = before.counts[base], state.counts[base] == expected,
                  state.counts[index] == expected else {
                throw fail("Changed class float quota after release")
            }
        }
    }

    // Only the owning register's consuming \box can discharge a reservation.
    // A copy in a measuring box is independent of that operation.
    func takeClassTopFloat(_ index: Int, box: StoredHorizontalBox?) throws {
        guard var batch = classFloats,
              let i = batch.waiting.items.firstIndex(where: { $0.register.number == index }) else { return }
        guard isRunningNativeCustomOutput, batch.waiting.top != nil,
              batch.waiting.taken == i, batch.waiting.items[i].matches(box) else {
            throw fail("Unexpected deferred class float operand")
        }
        batch.waiting.taken += 1
        classFloats = batch
    }

    // The column may have several intervening dead cycles. Require the
    // original boxes to reach the physical page, not merely a void register
    // or an unrelated shipout in the same output routine.
    func recordClassTopOutput(_ body: StoredHorizontalBox?) throws {
        guard var batch = classFloats, batch.waiting.top != nil else { return }
        let waiting = batch.waiting
        let ids = Set(waiting.items.map { $0.box.id })
        let selected = (body?.verticalList ?? []).compactMap { node -> StoredHorizontalBox? in
            guard case .box(let box) = node, ids.contains(box.id) else { return nil }
            return box
        }
        // Another physical page in the same group may have unrelated
        // content, including after the page owning this reservation.
        if selected.isEmpty && (waiting.printed || waiting.taken == 0) { return }
        guard !waiting.printed, waiting.taken == waiting.items.count,
              selected.count == waiting.items.count,
              zip(waiting.items, selected).allSatisfy({ $0.matches($1) }) else {
            throw fail("Missing or reordered class float on the physical page")
        }
        batch.waiting.printed = true
        classFloats = batch
    }

    private func checkClassWaitingRegisters(_ waiting: ClassDeferredFloats, in snapshot: TeXState) throws {
        for item in waiting.items {
            let reg = item.register
            guard case .characterConstant(reg.number)? = snapshot.definitions[reg.tokens[1].symbol],
                  snapshot.counts[reg.number] == reg.deferredPlacement,
                  item.matches(snapshot.boxes[reg.number]) else {
                throw fail("Changed deferred class float register")
            }
        }
    }

    private func checkClassRoom(_ reservation: ClassDeferredFloats.Reservation,
                                in snapshot: TeXState, released: Bool) throws {
        let used = released ? 0 : reservation.used
        guard snapshot.dimensions["@colht"] == reservation.columnHeight,
              snapshot.dimensions["@colroom"] == reservation.columnHeight - used,
              snapshot.dimensions["vsize"] == reservation.columnHeight - used,
              snapshot.dimensions["@toproom"] == reservation.topRoom - used
                || (!released && hasClearedFloatLimits(snapshot)) else {
            throw fail("Changed column reservation for a deferred class float")
        }
    }

    // Accept a complete run selected for the top margin. Split, bottom and
    // float-only queues require their own release and placement accounting.
    func updateClassWaitingFloats(_ batch: inout ClassFloatBatch, from before: TeXState) throws -> Bool {
        let expected = batch.waiting.symbols
        let wasSelected = batch.waiting.top != nil
        guard try classFloatList("@deferlist", in: before) == (wasSelected ? [] : expected),
              try classFloatList("@toplist", in: before) == (wasSelected ? expected : []),
              try classFloatList("@botlist", in: before).isEmpty,
              try classFloatList("@botlist").isEmpty else {
            throw fail("Changed class float queue before column selection")
        }
        try checkClassWaitingRegisters(batch.waiting, in: before)
        let waiting = try classFloatList("@deferlist")
        let top = try classFloatList("@toplist")
        if let reservation = batch.waiting.top {
            try checkClassRoom(reservation, in: before, released: false)
            guard waiting.isEmpty else { throw fail("Unexpected second class float queue") }
            if batch.waiting.printed {
                guard top.isEmpty, batch.waiting.items.allSatisfy({ item in
                    let reg = item.register
                    guard case .characterConstant(reg.number)? = getMeaning(reg.tokens[1]) else { return false }
                    return state.boxes[reg.number] == nil && state.counts[reg.number] == reg.deferredPlacement
                }) else { throw fail("Invalid deferred class float release") }
                try checkClassRoom(reservation, in: state, released: true)
                guard state.dimensions["@botroom"] == reservation.bottomRoom,
                      state.dimensions["@dbltoproom"] == reservation.doubleTopRoom,
                      state.dimensions["@fpmin"] == reservation.minimum else {
                    throw fail("Changed float limits after a class column")
                }
                batch.free += expected
                batch.waiting = ClassDeferredFloats()
                return true
            }
            guard top == expected, batch.waiting.taken == 0 else {
                throw fail("A class float was removed without reaching the physical page")
            }
            try checkClassRoom(reservation, in: state, released: false)
        } else if !top.isEmpty {
            guard top == expected, waiting.isEmpty,
                  let height = before.dimensions["@colht"], let room = before.dimensions["@toproom"],
                  before.dimensions["@colroom"] == height else {
                throw fail("Unsupported class float selection")
            }
            var used: Int64 = 0
            for (i, item) in batch.waiting.items.enumerated() {
                let name = i == 0 ? "textfloatsep" : "floatsep"
                guard case .skipRegister(let skip)? = before.definitions[.control(name)],
                      case .skipRegister(skip)? = getMeaning(controlToken(name)),
                      item.register.deferredPlacement & 2 != 0 else {
                    throw fail("Unsupported class float placement or separation")
                }
                used += item.box.height + glue(.numbered(skip)).widthSP
            }
            let reservation = ClassDeferredFloats.Reservation(columnHeight: height, topRoom: room,
                bottomRoom: before.dimensions["@botroom"], doubleTopRoom: before.dimensions["@dbltoproom"],
                minimum: before.dimensions["@fpmin"], used: used)
            try checkClassRoom(reservation, in: state, released: false)
            batch.waiting.top = reservation
        } else if waiting != expected {
            guard batch.inText < batch.entries.count else { throw fail("Unexpected class float deferral") }
            let entry = batch.entries[batch.inText]
            let reg = entry.register
            guard waiting == expected + reg.tokens.map(\.symbol),
                  let box = before.boxes[reg.number], box.id == entry.boxID,
                  before.counts[reg.number] == reg.placement else {
                throw fail("Changed class float order at deferral")
            }
            batch.waiting.items.append(.init(register: reg, box: box))
            batch.entries.remove(at: batch.inText)
        }
        try checkClassWaitingRegisters(batch.waiting, in: state)
        return !wasSelected && batch.waiting.top != nil
    }
}
