// Flat property-list validation for template metadata copies.
extension EngineJob {
    func checkTemplateFlatProperty() throws {
        let variable = try nonspace("template property list")
        let contents = try explVariableValue(variable)
        guard contents.count >= 2, contents[0].symbol == .control("s__prop"),
              contents[1].symbol == .control("__prop_chk:w") else {
            throw fail("Linked or malformed template property lists are unsupported")
        }
    }
}
