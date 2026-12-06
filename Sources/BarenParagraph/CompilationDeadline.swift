#if !os(WASI)
import Dispatch
#endif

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

    private enum ClockError: Error, CustomStringConvertible {
        case invalid, expired

        var description: String {
            switch self {
            case .invalid: return "Compilation time limit must be a positive number of milliseconds"
            case .expired: return "Compilation time limit exceeded"
            }
        }
    }

    package static func check() throws {
        if sharedInitialization { return }
        try Task.checkCancellation()
        if let deadline, now() >= deadline { throw ClockError.expired }
    }

    package static func withLimit<T>(milliseconds: Int?, _ operation: () throws -> T) throws -> T {
        guard let milliseconds else { return try operation() }
        guard milliseconds > 0 else { throw ClockError.invalid }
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
