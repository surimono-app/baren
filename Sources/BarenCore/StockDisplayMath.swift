extension DisplayMath {
    /// Typeset a formula without a document, file resolver or platform renderer.
    /// Coordinates in the result are relative to its baseline. Font names and
    /// 8-bit slots refer to the Computer Modern resources shipped with Baren.
    package static func typesetComputerModern(_ source: String, sizeSP: Int64 = 655_360,
                                             presentation: MathPresentation = .display,
                                             parameters: MathParameters = .standard) throws -> MathBox {
        var settings = parameters
        settings.usesComputerModern = true
        let metrics = try StockTextFace.select(.regular, at: sizeSP).metrics
        return try typeset(source, sizeSP: sizeSP, metrics: metrics, presentation: presentation, parameters: settings)
    }
}
