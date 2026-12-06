extension EngineJob {
    static let interactionModeCommands = ["batchmode": 0, "nonstopmode": 1,
                                          "scrollmode": 2, "errorstopmode": 3]
    static let interactionModePrimitives = Set(interactionModeCommands.keys).union(["interactionmode"])

    func setInteractionMode(_ value: Int) throws {
        guard (0...3).contains(value) else { throw fail("Interaction mode outside 0...3: " + String(value)) }
        // TeX's interaction value is not restored at the end of a group, even
        // without a global prefix. Keep all active saved states consistent.
        state.interactionMode = value
        for index in saved.indices { saved[index].interactionMode = value }
        // Baren's compilation API still stops at a diagnostic in every mode;
        // this value does not authorize skipping errors or terminal input.
    }
}
