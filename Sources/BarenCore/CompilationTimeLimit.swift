import BarenParagraph

typealias JobDeadline = CompilationDeadline

extension Baren {
    /// Applies a monotonic time budget to the complete synchronous operation,
    /// including file discovery, compilation passes and auxiliary tools. A
    /// nested budget may shorten an enclosing deadline. A nil budget inherits it.
    public static func withTimeLimit<Result>(
        milliseconds: Int?, _ operation: () throws -> Result
    ) throws -> Result {
        try JobDeadline.withLimit(milliseconds: milliseconds, operation)
    }
}
