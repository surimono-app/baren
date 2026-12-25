#if !os(WASI)
import Dispatch
#endif

/// The time budget of `Baren.withTimeLimit` ran out. The operation has no
/// result. Its input can still succeed with a longer budget.
public struct BarenTimeLimitError: Error, CustomStringConvertible, Sendable {
    public let description: String
    package init() { description = "Compilation time limit exceeded" }
}

package enum CompilationDeadline {
    @TaskLocal private static var deadline: UInt64?
    @TaskLocal private static var sharedInitialization = false

    // A cancelled first caller must not permanently cache a failed shared format.
    // Only deterministic, bounded initialization of bundled constants uses this scope.
    package static func initializeShared<T>(_ operation: () throws -> T) rethrows -> T {
        try $sharedInitialization.withValue(true, operation: operation)
    }

    #if os(WASI)
    private static let origin = ContinuousClock.now
    #endif

    private static func now() -> UInt64 {
        #if os(WASI)
        let elapsed = origin.duration(to: .now).components
        return UInt64(elapsed.seconds) * 1_000_000_000 + UInt64(elapsed.attoseconds / 1_000_000_000)
        #else
        return DispatchTime.now().uptimeNanoseconds
        #endif
    }

    // A budget that is not positive is a mistake of the caller, not a timeout.
    private struct InvalidLimit: Error, CustomStringConvertible {
        let description = "Compilation time limit must be a positive number of milliseconds"
    }

    package static func check() throws {
        if sharedInitialization { return }
        try Task.checkCancellation()
        if let deadline, now() >= deadline { throw BarenTimeLimitError() }
    }

    /// A job that ran out of time or was cancelled, not a mistake in its input.
    /// Code that adds a source position to an error must let these pass.
    package static func isInterruption(_ error: Error) -> Bool {
        error is BarenTimeLimitError || error is CancellationError
    }

    /// Like `try?`, but passes an interruption on. Use it where a missing value
    /// would be reported as a mistake in the document.
    package static func attempt<T>(_ operation: () throws -> T) throws -> T? {
        do { return try operation() } catch where !isInterruption(error) { return nil }
    }

    package static func withLimit<T>(milliseconds: Int?, _ operation: () throws -> T) throws -> T {
        guard let milliseconds else { return try operation() }
        guard milliseconds > 0 else { throw InvalidLimit() }
        let (duration, durationOverflow) = UInt64(milliseconds).multipliedReportingOverflow(by: 1_000_000)
        let (expires, clockOverflow) = now().addingReportingOverflow(duration)
        let allowed = durationOverflow || clockOverflow ? UInt64.max : expires
        return try $deadline.withValue(min(deadline ?? allowed, allowed)) {
            try check()
            let result = try operation()
            try check()
            return result
        }
    }
}
