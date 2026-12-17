// A dormant page builder must not reserve inline space for every
// optional box, float, and column. The payload is immutable while
// shared. Replacing or clearing the slot affects only this builder.
@propertyWrapper
enum PendingMaterial<Value> {
    case empty
    indirect case held(Value)

    init() { self = .empty }

    var wrappedValue: Value? {
        get {
            if case let .held(value) = self { return value }
            return nil
        }
        set { self = newValue.map(Self.held) ?? .empty }
    }
}

extension PendingMaterial: Sendable where Value: Sendable {}
