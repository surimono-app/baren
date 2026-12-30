// One session collects input diagnostics across a job's nested real files.
// Keep the byte budget on the job: images, rescans and non-TeX reads can
// consume space between two physical lines, even in the same source file.
final class XeTeXInputSession {
    enum Failure: Error, Equatable {
        case jobLimit
        case decodedLimit
    }

    struct Warning: Equatable {
        let file: String
        let line: Int
        let firstByte: Int
        let count: Int
    }

    private let lineLimit: Int
    private let decodedLimit: Int
    var defaultEncoding: XeTeXInput.Encoding?
    private(set) var decodedBytes = 0
    private(set) var lines = 0
    private(set) var replacements = 0
    private(set) var removedNoncharacters = 0
    private(set) var warnings: [Warning] = []
    private(set) var suppressedWarningLines = 0

    // A caller may impose a smaller allowance on the decoded text.
    // XeTeX lines allow up to 65,536 scalars. The job byte limit still applies.
    init(lineLimit: Int = 65_536, decodedLimit: Int = ProjectInputs.jobLimit) {
        self.lineLimit = min(65_536, max(0, lineLimit))
        self.decodedLimit = min(ProjectInputs.jobLimit, max(0, decodedLimit))
    }

    // Data streams must not earn steps or register a TeX source path.
    func open(_ source: ResolvedInput, budget: inout TeXInputBudget, asStream: Bool = false) throws -> File {
        let size = source.file.byteCount
        guard size <= ProjectInputs.fileLimit else { throw XeTeXInput.Failure.fileLimit }
        let use: TeXInputBudget.Use = asStream ? .data : .source(source.path)
        guard budget.charge(size, for: use) else { throw Failure.jobLimit }
        let input = try XeTeXInput(bytes: Array(source.file.originalBytes), encoding: defaultEncoding,
                                   fileLimit: ProjectInputs.fileLimit)
        return File(path: source.path, input: input, reservation: size, session: self)
    }

    final class File {
        let path: String
        private(set) var input: XeTeXInput
        private let reservation: Int
        private let session: XeTeXInputSession

        fileprivate init(path: String, input: XeTeXInput, reservation: Int, session: XeTeXInputSession) {
            self.path = path
            self.input = input
            self.reservation = reservation
            self.session = session
        }

        func select(_ encoding: XeTeXInput.Encoding?) throws {
            try input.select(encoding)
        }

        // The auxiliary pass can continue a numbered stream without
        // advancing the caller's position if replay fails. XeTeXInput is
        // a value, so its unchanged byte storage stays shared.
        func copyForReplay() -> File {
            File(path: path, input: input, reservation: reservation, session: session)
        }

        // The checkpoint must not access the caller's borrowed budget.
        func nextLine(budget: inout TeXInputBudget, normalization: Int64 = 0,
                      checkpoint: () throws -> Void) throws -> XeTeXInput.Line? {
            var next = input
            let line = try next.nextLine(limit: session.lineLimit, normalization: normalization,
                                         checkpoint: checkpoint)
            let added = next.decodedByteCount - input.decodedByteCount
            guard added <= session.decodedLimit - session.decodedBytes else { throw Failure.decodedLimit }
            // A line can spend the remainder of the file's initial charge.
            // Count only growth beyond that reservation. A failed .data
            // read would still consume bytes, so try it on a copy first.
            let accounted = max(reservation, input.decodedByteCount)
            if next.decodedByteCount > accounted {
                var charged = budget
                guard charged.charge(next.decodedByteCount - accounted, for: .data) else {
                    throw Failure.jobLimit
                }
                budget = charged
            }
            // At EOF a deferred LF after CR can still cost a byte.
            session.decodedBytes += added
            input = next
            if let line { session.record(line, in: path) }
            return line
        }
    }

    private func record(_ line: XeTeXInput.Line, in path: String) {
        lines += 1
        replacements += line.replacements
        removedNoncharacters += line.removedNoncharacters
        guard let byte = line.firstUTF8Warning else { return }
        if warnings.count < 100 {
            warnings.append(Warning(file: path, line: line.number, firstByte: byte, count: line.utf8Warnings))
        } else {
            suppressedWarningLines += 1
        }
    }
}
