import BarenLua

/// Abort every checkpoint of a successful cross-chunk call, once by
/// revocation and once by throwing. Check that the former table is gone.
enum LifetimeStress {
    enum Failure: Error { case mismatch }
    final class Deadline: Error, Sendable {}
    final class Owner {
        weak var job: LuaDocument?
        var count = 0
        var target = -1
        var revoke = false
        let expires = Deadline()
    }

    private static func initialized(_ owner: Owner) throws -> LuaDocument {
        let job = LuaDocument(generation: 5, work: 300_000, bytes: 2_000_000, lifetime: .document) {
            owner.count += 1
            if owner.target == owner.count {
                if owner.revoke {
                    guard let active = owner.job else { throw Failure.mismatch }
                    active.invalidate()
                } else {
                    throw owner.expires
                }
            }
        }
        owner.job = job
        try job.execute(Array("""
            local t={mark=3}
            t.self=t
            state=t
            function run(n)
              for i=1,n do
                state.mark = t.self.mark + i
              end
              return t, run
            end
            """.utf8), generation: 5)
        owner.count = 0
        return job
    }

    private static func update(_ job: LuaDocument, returning: Bool) throws {
        if returning {
            let bytes = Array(repeating: UInt8(2), count: 8192)
            let values = try job.evaluate(Array("run(29); return state.mark, ..., nil".utf8),
                                          generation: 5, arguments: [.bytes(bytes)])
            guard values == [.integer(438), .bytes(bytes), .none] else { throw Failure.mismatch }
        } else {
            try job.execute(Array("return run(29)".utf8), generation: 5)
        }
    }

    private static func attempt(_ target: Int, returning: Bool, revoke: Bool) throws -> Int {
        let owner = Owner()
        do {
            let job = try initialized(owner)
            owner.target = target
            owner.revoke = revoke
            do {
                try update(job, returning: returning)
                guard target < 0 else { throw Failure.mismatch }
            } catch let stopped as Deadline {
                guard target > 0, !revoke, stopped === owner.expires else { throw Failure.mismatch }
            } catch let error as LuaError {
                guard target > 0, revoke, error.stage == .permission else { throw Failure.mismatch }
            }
            let count = owner.count
            if target < 0 {
                let values = try job.evaluate(Array("return state.mark, state.self==state".utf8), generation: 5)
                guard values == [.integer(438), .boolean(true)] else { throw Failure.mismatch }
                job.invalidate()
            } else {
                guard count == target else { throw Failure.mismatch }
            }
            let old = owner.count
            do {
                _ = try job.evaluate(Array("return state.mark".utf8), generation: 5)
                throw Failure.mismatch
            } catch let problem as LuaError {
                guard problem.stage == .permission, owner.count == old else { throw Failure.mismatch }
            }
            owner.count = count
        }
        guard owner.job == nil else { throw Failure.mismatch }
        return owner.count
    }

    static func checkpoints() throws -> [Int] {
        var positions: [Int] = []
        for returning in [false, true] {
            let n = try attempt(-1, returning: returning, revoke: false)
            guard n >= 5, n <= 80 else { throw Failure.mismatch }
            for i in 1...n {
                _ = try attempt(i, returning: returning, revoke: true)
                _ = try attempt(i, returning: returning, revoke: false)
            }
            positions.append(n)
        }
        return positions
    }

    static func closures() throws {
        let task = LuaDocument(generation: 2, work: 8_000_000, bytes: 16 * 1_048_576,
                               lifetime: .document, checkpoint: {})
        try task.execute(Array("jobs={}".utf8), generation: 2)
        let limit = 128
        for i in 1...limit {
            let body = """
                local a={value=\(i), data=...}
                a.self=a
                jobs[\(i)] = function(n)
                  a.value=a.value+n
                  return a.self.value, a.data
                end
                """
            let reply = try task.evaluate(Array(body.utf8), generation: 2,
                                          arguments: [.bytes([0, UInt8(i), 255])])
            guard reply.isEmpty else { throw Failure.mismatch }
        }
        for n in [3, 5] {
            for i in (1...limit).reversed() {
                let body = "return jobs[\(i)](\(n))"
                let got = try task.evaluate(Array(body.utf8), generation: 2)
                let sum = Int64(i + (n == 3 ? 3 : 8))
                guard got == [.integer(sum), .bytes([0, UInt8(i), 255])] else {
                    throw Failure.mismatch
                }
            }
        }
        task.invalidate()
    }
}
