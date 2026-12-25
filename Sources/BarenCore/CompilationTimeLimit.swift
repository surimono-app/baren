import BarenParagraph

typealias JobDeadline = CompilationDeadline
/// Thrown when a budget of ``Baren/withTimeLimit(milliseconds:_:)`` runs out.
public typealias BarenTimeLimitError = BarenParagraph.BarenTimeLimitError

extension Baren {
    /// Applies a monotonic time budget to the complete synchronous operation,
    /// including file discovery, compilation passes and auxiliary tools. A
    /// nested budget may shorten an enclosing deadline. A nil budget inherits it.
    /// Throws ``BarenTimeLimitError`` when the budget runs out.
    public static func withTimeLimit<Result>(
        milliseconds: Int?, _ operation: () throws -> Result
    ) throws -> Result {
        try JobDeadline.withLimit(milliseconds: milliseconds, operation)
    }
}
