/// Readers left in the caller remain visible to inputlineno and diagnostics
/// during a closed token-list scan. Keep the active array on EngineJob so
/// ordinary reads do not materialize or copy the suspended stacks.
struct TeXInputContext {
    private struct Caller {
        let frames: [TeXFrame]
        let point: SourcePoint
    }
    private var callers: [Caller] = []
    private var lastFilePosition: SourcePoint?

    var streamDepth: Int { callers.count }

    // Closed token-list scans keep their caller's reader active.
    // A pseudo-file or a terminal line takes precedence over its caller.
    func currentFile(in frames: [TeXFrame]) -> TeXFrame? {
        if let local = frames.last(where: { $0.reader != nil }) { return local }
        for caller in callers.reversed() {
            if let parent = caller.frames.last(where: { $0.reader != nil }) { return parent }
        }
        return nil
    }

    // A closed scan has its own input but shares the conditional stack.
    // Count the implicit branches of reference readers in its callers too.
    func referenceBranches(in frames: [TeXFrame]) -> (count: Int, last: ReferenceState.Tail?) {
        var count = 0
        var last: ReferenceState.Tail?
        func visit(_ stack: [TeXFrame]) {
            for frame in stack {
                if let tail = frame.referenceTails.last {
                    count += frame.referenceTails.count
                    last = tail
                }
            }
        }
        for caller in callers { visit(caller.frames) }
        visit(frames)
        return (count, last)
    }

    mutating func suspend(_ frames: inout [TeXFrame], at point: SourcePoint) {
        callers.append(Caller(frames: frames, point: point))
        frames = []
    }

    mutating func resume(_ frames: inout [TeXFrame]) -> SourcePoint {
        let caller = callers.removeLast()
        frames = caller.frames
        return caller.point
    }

    mutating func finishedReading(_ frame: TeXFrame) {
        lastFilePosition = frame.inputPosition
    }

    func lineNumber(in frames: [TeXFrame]) -> Int {
        // A quantity only needs the nearest reader. Avoid assembling a
        // complete diagnostic stack for each inputlineno.
        if let line = firstLine(in: frames) { return line }
        for caller in callers.reversed() {
            if let line = firstLine(in: caller.frames) { return line }
        }
        return lastFilePosition?.line ?? 0
    }

    private func firstLine(in frames: [TeXFrame]) -> Int? {
        for frame in frames.reversed() {
            if let position = frame.inputPosition { return position.line }
        }
        return nil
    }

    func locations(in frames: [TeXFrame]) -> [SourcePoint] {
        var locations = frames.reversed().compactMap(\.inputPosition)
        for caller in callers.reversed() {
            locations += caller.frames.reversed().compactMap(\.inputPosition)
        }
        if locations.isEmpty, let lastFilePosition { locations.append(lastFilePosition) }
        return locations
    }
}

private extension TeXFrame {
    var inputPosition: SourcePoint? {
        guard let reader else { return nil }
        if emittedEOF {
            return SourcePoint(file: reader.file, line: reader.nextPhysicalLine, column: 1)
        }
        return reader.lastInputPoint
    }
}
