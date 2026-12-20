// An absent box, float, or fragment attribute takes no inline payload.
// Copies share the old value. Replacing or clearing a slot changes only
// the enclosing value being edited.
@propertyWrapper
enum PendingMaterial<Value> {
    case empty
    indirect case held(Value)

    init() { self = .empty }
    init(wrappedValue value: Value?) { self = value.map(Self.held) ?? .empty }

    var wrappedValue: Value? {
        get {
            if case let .held(value) = self { return value }
            return nil
        }
        set { self = newValue.map(Self.held) ?? .empty }
    }
}

extension PendingMaterial: Sendable where Value: Sendable {}
