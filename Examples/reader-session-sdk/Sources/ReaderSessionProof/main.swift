import BarenCore
import Foundation
import ReaderSessionExample

@main
struct ReaderSessionProof {
    struct Case: Codable {
        let name: String
        let layout: ReaderPageLayout
        let pages: Int
        let bodyLines: Int
        let firstBodyXSP: Int64
        let firstBodyYSP: Int64
        let bodySizeSP: Int64
        let referencePage: String
        let auxiliaryStable: Bool
        let freshCompilation: Bool
        let repeatReused: Bool
        let repeatDocumentEqual: Bool
        let directDocumentEqual: Bool
        let auxiliaryEqual: Bool
    }

    struct Report: Codable {
        let schema: Int
        let compiler: String
        let cases: [Case]
        let oldResultRejected: Bool
        let latestResultAccepted: Bool
        let closedDocumentRejectsResult: Bool
        let cancelledRequestRejected: Bool
        let successfulCacheSurvivedCancellation: Bool
        let successfulCacheSurvivedInvalidLayout: Bool
        let resetClearedCache: Bool
    }

    static func main() async throws {
        let source = #"\documentclass{baren}\newcounter{example}\begin{document}\pageref{end}\par "#
            + Array(repeating: "WORDS", count: 110).joined(separator: " ")
            + #"\par\refstepcounter{example}\label{end}Last\end{document}"#
        let files = ["main.tex": source]
        let base = ResolvedReaderPage(
            widthPDFPoints: 90 * 72 / 25.4, heightPDFPoints: 66 * 72 / 25.4,
            marginsMM: .init(top: 10, right: 10, bottom: 8, left: 10), textScalePercent: 100
        ).layout
        var scale = base; scale.textScalePercent = 150
        var left = base; left.marginsMM.left = 15
        var right = base; right.marginsMM.right = 25
        var top = base; top.marginsMM.top = 15
        var bottom = base; bottom.marginsMM.bottom = 13
        var paper = base; paper.paperWidthMM = 105; paper.paperHeightMM = 148
        var compact = base; compact.compactHandout = true
        var fractional = base; fractional.marginsMM.left = 12.5; fractional.textScalePercent = 137
        let variants = [("baseline", base), ("text-150", scale), ("left-15", left),
                        ("right-25", right), ("top-15", top), ("bottom-13", bottom),
                        ("A6", paper), ("compact", compact), ("fractional-137", fractional)]
        let session = ReaderDocumentSession()
        var rows: [Case] = []
        var results: [ReaderResult] = []
        var requests: [ReaderRequest] = []
        for (name, layout) in variants {
            let request = ReaderRequest(entry: "main.tex", files: files, layout: layout)
            let compiled = try await session.compile(request)
            let repeated = try await session.compile(request)
            let direct = try Baren.compileProject(entry: "main.tex", files: files, readerLayout: layout)
            let document = compiled.output.document
            let body = document.pages.flatMap(\.runs).filter { $0.role == "body" }
            guard let first = body.first else { throw BarenError("No body in \(name)") }
            let row = Case(
                name: name, layout: layout, pages: document.pages.count,
                bodyLines: document.pages.reduce(0) { $0 + Set($1.runs.filter { $0.role == "body" }.map(\.ySP)).count },
                firstBodyXSP: first.xSP, firstBodyYSP: first.ySP, bodySizeSP: first.sizeSP,
                referencePage: first.text, auxiliaryStable: compiled.output.auxiliary.status == .stable,
                freshCompilation: !compiled.reusedCompilation, repeatReused: repeated.reusedCompilation,
                repeatDocumentEqual: try Baren.json(repeated.output.document) == Baren.json(document),
                directDocumentEqual: try Baren.json(direct.document) == Baren.json(document),
                auxiliaryEqual: direct.auxiliary.files == compiled.output.auxiliary.files
                    && repeated.output.auxiliary.files == compiled.output.auxiliary.files
            )
            guard row.freshCompilation && row.repeatReused && row.repeatDocumentEqual
                    && row.directDocumentEqual && row.auxiliaryEqual && row.auxiliaryStable
                    && row.referencePage == String(row.pages) else {
                throw BarenError("Reader session comparison failed: \(name)")
            }
            rows.append(row); results.append(compiled); requests.append(request)
        }
        var gate = ReaderResultGate()
        gate.request(requests[0]); gate.request(requests[1])
        let rejected = !gate.accept(results[0])
        let accepted = gate.accept(results[1])
        gate.close()
        let closed = !gate.accept(results[1])
        let cancelled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            do { _ = try await session.compile(requests[0]); return false }
            catch is CancellationError { return true }
            catch { throw error }
        }
        let cancelledRejected = try await cancelled.value
        guard let last = requests.last else { throw BarenError("No requests") }
        let recovery = try await session.compile(last)
        var invalid = base; invalid.marginsMM.left = 90
        do {
            _ = try await session.compile(ReaderRequest(entry: "main.tex", files: files, layout: invalid))
            throw BarenError("Invalid layout unexpectedly accepted")
        } catch let error as BarenError where error.description.contains("positive text area") {}
        let afterInvalid = try await session.compile(last)
        await session.resetCache()
        let afterReset = try await session.compile(last)
        let report = Report(
            schema: 1, compiler: results[0].output.document.producer, cases: rows,
            oldResultRejected: rejected, latestResultAccepted: accepted,
            closedDocumentRejectsResult: closed, cancelledRequestRejected: cancelledRejected,
            successfulCacheSurvivedCancellation: recovery.reusedCompilation,
            successfulCacheSurvivedInvalidLayout: afterInvalid.reusedCompilation,
            resetClearedCache: !afterReset.reusedCompilation
        )
        guard rejected && accepted && closed && cancelledRejected && recovery.reusedCompilation
                && afterInvalid.reusedCompilation && !afterReset.reusedCompilation else {
            throw BarenError("Reader session lifecycle failed")
        }
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        FileHandle.standardOutput.write(try encoder.encode(report))
        FileHandle.standardOutput.write(Data("\n".utf8))
    }
}
