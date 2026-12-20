#if os(WASI)
import FoundationEssentials
#else
import Foundation
#endif

/// The inputs needed to replay successful file lookups, including probes.
/// The document's input list is separate: it reports actual reads in order.
struct PortableInputCapture {
    private(set) var files: [String: ResolvedInput] = [:]
    private var fileTimes: [String: BarenFileTime] = [:]
    var stockMetrics: [String: Data] = [:]

    mutating func record(_ input: ResolvedInput, as path: String) {
        files[path] = input
    }

    // A timestamp is observable only when the document actually asks for
    // it. Merely resolving the file does not put its time in the packet.
    mutating func observe(_ time: BarenFileTime, for path: String) throws {
        if let old = fileTimes[path], old != time {
            throw BarenError("Input modification time changed: " + path)
        }
        fileTimes[path] = time
    }

    mutating func merge(_ pass: Self) throws {
        for (name, time) in pass.fileTimes { try observe(time, for: name) }
        // Replace bytes, origin and search scope together on a new pass.
        files.merge(pass.files) { _, new in new }
        stockMetrics.merge(pass.stockMetrics) { _, new in new }
        let metricBytes = stockMetrics.values.reduce(0) { $0 + $1.count }
        var budget = ProjectInputs.ByteBudget()
        guard files.count <= ProjectInputs.fileCountLimit, budget.add(metricBytes),
              files.allSatisfy({ budget.add($0.value.file.byteCount, png: $0.value.file.hasPNGEnvelope(path: $0.key)) }) else {
            throw BarenError("Portable project exceeds the virtual project limit")
        }
    }

    func project(entry: String) -> PortableProject {
        var text: [String: String] = [:], bytes: [String: Data] = [:]
        var origins: [String: String] = [:], distribution: [String] = []
        for (path, input) in files {
            switch input.file {
            case .text(let value): text[path] = value
            case .bytes(let data), .decodedUTF8(_, let data): bytes[path] = data
            }
            origins[path] = input.origin
            if input.isDistribution { distribution.append(path) }
        }
        var otherMetrics = stockMetrics
        let times = otherMetrics.removeValue(forKey: StockT1Metric.timesRoman)
        return PortableProject(entry: entry, files: text, origins: origins,
            distributionFiles: distribution.isEmpty ? nil : distribution.sorted(),
            byteFiles: bytes.isEmpty ? nil : bytes, stockTimesMetric: times,
            stockT1Metrics: otherMetrics.isEmpty ? nil : otherMetrics,
            fileTimes: fileTimes.isEmpty ? nil : fileTimes)
    }
}
