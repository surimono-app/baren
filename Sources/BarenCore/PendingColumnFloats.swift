// A read-only view over the three existing placement queues. A column
// helper borrows the waiting floats. A clearpage helper takes all three
// lists. Both must see the same register and destination order.
struct PendingColumnFloats {
    let top: [TypesetFloat]
    let bottom: [TypesetFloat]
    let deferred: [TypesetFloat]

    var hasMargins: Bool { !top.isEmpty || !bottom.isEmpty }
    var isEmpty: Bool { !hasMargins && deferred.isEmpty }

    var canTransfer: Bool {
        !isEmpty && [top, bottom, deferred].joined().allSatisfy {
            !$0.placement.spanning && $0.nativeBox != nil
        }
    }

    var transferProblem: EngineDiagnostic? {
        for item in [top, bottom, deferred].joined() {
            if let native = item.nativeBox,
               let reason = NativeColumnMaterial.unsupportedNodes([.inTextFloat(native)]).first {
                return EngineDiagnostic(point: item.source, reason: "Incomplete native column material: " + reason)
            }
        }
        return nil
    }

    var marginDestinations: [String] {
        [top, bottom].joined().flatMap { $0.material.anchors.map(\.id) }
    }

    var waitingDestinations: [String] {
        deferred.flatMap { $0.material.anchors.map(\.id) }
    }

    var destinations: [String] { marginDestinations + waitingDestinations }

    // Validate the whole transfer before giving the output routine any
    // registers. A missing box must not silently shorten one of the lists.
    func nativeQueues() throws -> NativeFloatQueues {
        func register(_ item: TypesetFloat) throws -> NativeFloatBox {
            guard !item.placement.spanning, let box = item.nativeBox else {
                throw EngineDiagnostic(point: item.source, reason: "A float has no single-column register")
            }
            return box
        }
        return try NativeFloatQueues(top: top.map(register), bottom: bottom.map(register), deferred: deferred.map(register))
    }
}

extension NativeFloatQueues {
    var margins: NativeFloatQueues? {
        guard !top.isEmpty || !bottom.isEmpty else { return nil }
        return NativeFloatQueues(top: top, bottom: bottom, deferred: [])
    }
}
