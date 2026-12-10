// LaTeX's measurement commands typeset their material in a restricted
// horizontal list. Its dimensions are assigned in the caller's scope; the
// list itself (including delayed writes) never enters the page.
struct BoxMeasurement {
    let target: LengthRegister
    let global: Bool
    let dimension: String
    let firstWriteID: Int
}

extension EngineJob {
    func targetLength(_ target: [TeXToken]) throws -> LengthRegister {
        try scanArgument(target) {
            let token = try expandedOperand("length register")
            if let glue = try glueRegister(token) { return .glue(glue) }
            if case .dimension(let dimension)? = try numericRegister(token) { return .dimension(dimension) }
            throw fail("Undefined length register " + (token.symbol.name ?? token.symbol.notation))
        }
    }

    func startBoxMeasurement(_ name: String) throws {
        var destination = ArraySlice(try argument())
        // The format pastes the destination before the assignment. A class
        // may prefix it with global to export a measurement from its group.
        var global = false
        while let first = destination.first, first.symbol.category == 10 || primitiveName(first) == "global" {
            if primitiveName(first) == "global" { global = true }
            destination = destination.dropFirst()
        }
        let target = try targetLength(Array(destination))
        let content = try argument()
        guard saved.count < 512 else { throw fail("Group nesting limit exceeded") }
        emit(.beginBoxMeasurement(point))
        beginGroup(.hbox, semi: true)
        measuredGroups[saved.count] = BoxMeasurement(target: target, global: global, dimension: name, firstWriteID: io.nextID)
        try push(content + [controlToken("endgroup")])
        if let hook = state.tokenLists[Self.everyHBoxRegister] { try push(hook) }
    }

    func finishBoxMeasurement(_ measurement: BoxMeasurement) throws {
        // Material may globally change globaldefs after the caller has begun
        // measuring; the modeled scratch box cannot reproduce that save stack.
        try checkGlobalDefinitionsSupport(for: measurement.dimension)
        emit(.endBoxMeasurement)
        try advanceLayoutProbe()
        guard let result = pageProbe?.measuredBox else { throw fail("Missing horizontal box measurement") }
        // LaTeX measurement commands execute an actual natural hbox.
        lastBoxPacking = .known(0)
        // All nodes allocated during a measurement belong to its discarded list.
        if measurement.firstWriteID < io.nextID {
            for id in measurement.firstWriteID..<io.nextID { io.pending.removeValue(forKey: id) }
        }
        let amount: Int64
        switch measurement.dimension {
        case "settowidth": amount = result.width
        case "settoheight": amount = result.height
        default: amount = result.depth
        }
        guard (-1_073_741_823...1_073_741_823).contains(amount) else {
            throw fail("Measured box exceeds the TeX dimension range")
        }
        switch measurement.target {
        case .dimension(let register): try setDimension(register, amount, global: measurement.global)
        case .glue(let register): storeGlue(register, TeXGlue(widthSP: amount), global: measurement.global)
        }
    }
}
