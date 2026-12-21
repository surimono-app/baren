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

    // Only completed jobs can ignore an unread register. A saved interpreter
    // still needs the entire original clock: a later edit may read any part.
    struct Fields: OptionSet, Sendable {
        let rawValue: UInt8
        static let minutes = Self(rawValue: 1)
        static let day = Self(rawValue: 2)
        static let month = Self(rawValue: 4)
        static let year = Self(rawValue: 8)

        func matches(_ initial: EngineClock, _ current: @autoclosure () -> EngineClock) -> Bool {
            guard !isEmpty else { return true }
            let now = current()
            return (!contains(.minutes) || initial.minutes == now.minutes)
                && (!contains(.day) || initial.day == now.day)
                && (!contains(.month) || initial.month == now.month)
                && (!contains(.year) || initial.year == now.year)
        }
    }

    static let keys: [String: (path: WritableKeyPath<EngineClock, Int64>, field: Fields)] = [
        "time": (\.minutes, .minutes), "day": (\.day, .day),
        "month": (\.month, .month), "year": (\.year, .year)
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
