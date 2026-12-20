/// Packed material is shared by the main page builder, nested measurement
/// and running heads. Copying a snapshot must not duplicate every large
/// ParagraphWord when the child first appends one box.
struct LayoutBoxStore: Sendable, ExpressibleByDictionaryLiteral {
    // A group covers at most 32 material IDs. The inner key keeps the
    // full ID, including negative sentinels, for transfer between layouts.
    private var groups: [Int: [Int: ParagraphWord]] = [:]

    init(dictionaryLiteral elements: (Int, ParagraphWord)...) {
        for (id, word) in elements { self[id] = word }
    }

    subscript(id: Int) -> ParagraphWord? {
        get { groups[id >> 5]?[id] }
        set {
            let group = id >> 5
            if let word = newValue {
                groups[group, default: [:]][id] = word
            } else {
                groups[group]?[id] = nil
                if groups[group]?.isEmpty == true { groups[group] = nil }
            }
        }
    }

    var entries: some Sequence<(key: Int, value: ParagraphWord)> {
        groups.values.joined()
    }
}
