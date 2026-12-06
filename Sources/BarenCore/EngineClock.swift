#if os(WASI)
import WASILibc
#elseif canImport(Glibc)
import Glibc
#else
import Darwin
#endif

struct EngineClock: Equatable, Sendable {
    var minutes: Int64 = 0
    var day: Int64 = 1
    var month: Int64 = 1
    var year: Int64 = 1970

    static let keys: [String: WritableKeyPath<EngineClock,Int64>] = [
        "time": \.minutes, "day": \.day, "month": \.month, "year": \.year
    ]

    // Use the Gregorian calendar of the reference C runtime, including dates
    // before the 1582 changeover. Forced dates are UTC in all profiles.
    static func start() -> EngineClock {
        var stamp = time(nil)
        var parts = tm()
        let forceUTC: Bool
        if let value = getenv("FORCE_SOURCE_DATE"), String(cString: value) == "1",
           let seconds = PDFCreationTime.sourceSeconds {
            stamp = time_t(seconds)
            forceUTC = true
        } else {
            forceUTC = false
        }
        #if os(WASI)
        guard gmtime_r(&stamp, &parts) != nil else { return EngineClock() }
        #else
        let result = forceUTC ? gmtime_r(&stamp, &parts) : localtime_r(&stamp, &parts)
        guard result != nil else { return EngineClock() }
        #endif
        return EngineClock(minutes: Int64(parts.tm_hour * 60 + parts.tm_min), day: Int64(parts.tm_mday),
                           month: Int64(parts.tm_mon + 1), year: Int64(parts.tm_year + 1900))
    }
}
