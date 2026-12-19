/// Tracks interpreter work and the next deadline poll. A batched read can
/// cost one step while crossing many input tokens, so the poll schedule is
/// not simply a multiple of the step count.
struct ExecutionSteps {
    static let pollInterval = 1_024
    private(set) var count = 0
    private(set) var nextPoll = pollInterval

    var untilPoll: Int { nextPoll - count }

    // The hard limit is exclusive. Literal text can end at a poll; a batch
    // that bypasses individual token reads must stop one token earlier.
    func available(before limit: Int) -> Int { limit - count - 1 }
    func beforeNextCheck(limit: Int) -> Int { min(untilPoll - 1, available(before: limit)) }

    mutating func charge(_ amount: Int, limit: Int) throws -> Bool {
        count += amount
        guard count < limit else { return false }
        if count >= nextPoll {
            try JobDeadline.check()
            nextPoll = count + Self.pollInterval
        }
        return true
    }

    // A bounded inspection takes one step but does not read an input token.
    mutating func chargeInspection(limit: Int) throws -> Bool {
        let next = nextPoll
        guard try charge(1, limit: limit) else { return false }
        nextPoll = next == Int.max ? next : next + 1
        return true
    }

    // Two ordinary reads were needed to poll at the precise operand. Once
    // both have succeeded, keep the cost of one fused scanner operation.
    mutating func combineOperandReads() {
        count -= 1
        nextPoll -= 1
    }

    // A streaming scanner already charged the first read. If a poll
    // interrupts it, count all reads through the failing one just as
    // raw() would. On success preservePollDistance commits the batch.
    mutating func checkInteriorPoll(afterReading tokens: Int) throws {
        assert(tokens == untilPoll && tokens > 0 && tokens < Self.pollInterval)
        do { try JobDeadline.check() }
        catch {
            count += tokens
            throw error
        }
    }

    // After checking cancellation and spending one step, a bounded scanner
    // may consume up to one interval of input. Preserve the next poll's
    // distance in tokens, which also determines later text source positions.
    // An interior poll is not a separate check in the middle of the batch.
    mutating func preservePollDistance(afterReading tokens: Int) {
        assert(tokens > 0 && tokens <= Self.pollInterval)
        nextPoll -= tokens - 1
        if nextPoll <= count { nextPoll += Self.pollInterval }
    }
}
