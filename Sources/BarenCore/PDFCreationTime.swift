#if os(WASI)
import WASILibc
#elseif canImport(Glibc)
import Glibc
#else
import Darwin
#endif

/// Modification time of a portable input. Capture the zone as observed on
/// the native host at this instant, including any applicable daylight saving.
public struct BarenFileTime: Equatable, Codable, Sendable {
    public let seconds: Int64
    public let utcOffset: Int

    public init(seconds: Int64, utcOffset: Int = 0) {
        self.seconds = seconds
        self.utcOffset = utcOffset
    }

    var pdfString: String? {
        guard (-62_135_596_800...253_402_300_799).contains(seconds),
              (-86_399...86_399).contains(utcOffset), utcOffset % 60 == 0 else { return nil }
        return PDFCreationTime(seconds: seconds, utcOffset: utcOffset).pdfString
    }

    #if !os(WASI)
    static func disk(_ seconds: Int64) -> Self? {
        // With SOURCE_DATE_EPOCH pdfTeX uses UTC, but the timestamp still
        // belongs to this file, independently of the PDF creation date.
        if getenv("SOURCE_DATE_EPOCH") != nil { return Self(seconds: seconds) }
        var stamp = time_t(seconds)
        var parts = tm()
        guard localtime_r(&stamp, &parts) != nil else { return nil }
        return Self(seconds: seconds, utcOffset: Int(parts.tm_gmtoff))
    }
    #endif
}

/// pdfTeX fixes its creation date at startup, independently of TeX's writable
/// calendar registers. SOURCE_DATE_EPOCH selects UTC even without FORCE_SOURCE_DATE.
struct PDFCreationTime: Equatable, Sendable {
    let seconds: Int64
    let utcOffset: Int

    static var sourceSeconds: Int64? {
        guard let variable = getenv("SOURCE_DATE_EPOCH"), let seconds = Int64(String(cString: variable)),
              (-62_135_596_800...253_402_300_799).contains(seconds) else { return nil }
        return seconds
    }

    static func start() -> PDFCreationTime? {
        if getenv("SOURCE_DATE_EPOCH") != nil {
            guard let seconds = sourceSeconds else { return nil }
            return PDFCreationTime(seconds: seconds, utcOffset: 0)
        }
        #if os(WASI)
        return PDFCreationTime(seconds: Int64(time(nil)), utcOffset: 0)
        #else
        var now = time(nil)
        var components = tm()
        guard localtime_r(&now, &components) != nil else { return nil }
        return PDFCreationTime(seconds: Int64(now), utcOffset: Int(components.tm_gmtoff))
        #endif
    }

    var pdfString: String? {
        var stamp = time_t(seconds + Int64(utcOffset))
        var parts = tm()
        guard gmtime_r(&stamp, &parts) != nil else { return nil }
        func digits(_ value: Int) -> String {
            let text = String(value)
            return String(repeating: "0", count: max(0, 2 - text.count)) + text
        }
        let year = Int(parts.tm_year) + 1900
        guard (1...9999).contains(year) else { return nil }
        let date = String(year) + digits(Int(parts.tm_mon) + 1) + digits(Int(parts.tm_mday))
        let clock = digits(Int(parts.tm_hour)) + digits(Int(parts.tm_min)) + digits(Int(parts.tm_sec))
        let offset = abs(utcOffset) / 60
        let zone = offset == 0 ? "Z" : (utcOffset > 0 ? "+" : "-") + digits(offset / 60) + "'" + digits(offset % 60) + "'"
        return "D:" + date + clock + zone
    }
}
