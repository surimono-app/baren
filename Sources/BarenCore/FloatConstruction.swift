// A float belongs to the job from its delegated opener until either the
// page builder or the class takes it. The layout owns its ink and writes.
struct FloatConstruction {
    struct Box {
        let register: NativeFloatRegister?
        let penalty: Int64
    }

    private enum Stage {
        case idle
        case building(Box)
        case packed(Box)
    }

    private var stage = Stage.idle

    // The enclosing @dblfloat / end@dblfloat pair selects the queue.
    // Its opener may call a saved @xfloat through a class wrapper. Keep
    // this flag through that call, until the matching outer close.
    private(set) var awaitingSpanClose = false

    var hasBox: Bool {
        if case .idle = stage { return false }
        return true
    }

    var building: Bool {
        if case .building = stage { return true }
        return false
    }

    var packedBox: Box? {
        if case .packed(let box) = stage { return box }
        return nil
    }

    mutating func beginSpan() -> Bool {
        guard !awaitingSpanClose, !hasBox else { return false }
        awaitingSpanClose = true
        return true
    }

    mutating func endSpan() -> Bool {
        guard awaitingSpanClose, hasBox else { return false }
        awaitingSpanClose = false
        return true
    }

    mutating func open(register: NativeFloatRegister?, penalty: Int64) -> Bool {
        guard !hasBox else { return false }
        stage = .building(Box(register: register, penalty: penalty))
        return true
    }

    mutating func pack() -> Bool {
        guard case .building(let box) = stage else { return false }
        stage = .packed(box)
        return true
    }

    mutating func submit() -> Bool {
        guard !awaitingSpanClose, case .packed = stage else { return false }
        stage = .idle
        return true
    }
}
