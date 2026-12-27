import BarenLua

enum LifetimeExamples {
    private enum Failure: Error { case mismatch, cancelled }
    private final class Owner {
        weak var job: LuaDocument?
        var checks = 0
        var stop = false
        var reenter = false
    }

    private static func make(_ owner: Owner = Owner(), bytes: Int = 1_048_576) -> LuaDocument {
        let job = LuaDocument(generation: 7, work: 100_000, bytes: bytes, lifetime: .document) {
            owner.checks += 1
            if owner.stop { throw Failure.cancelled }
            if owner.reenter {
                owner.reenter = false
                guard let current = owner.job else { throw Failure.mismatch }
                try reject(.permission) { try current.execute(Array("mark=0".utf8), generation: 7) }
            }
        }
        owner.job = job
        return job
    }

    private static func reject(_ stage: LuaError.Stage, _ body: () throws -> Void) throws {
        do {
            try body()
            throw Failure.mismatch
        } catch let problem as LuaError {
            guard problem.stage == stage else { throw Failure.mismatch }
        }
    }

    private static func closed(_ job: LuaDocument) throws {
        try reject(.permission) { _ = try job.evaluate(Array("return mark".utf8), generation: 7) }
        try reject(.permission) { try job.execute([], generation: 7) }
    }

    static func check() throws -> Int {
        let assign = Array("mark=63".utf8)
        let query = Array("return mark".utf8)
        let owner = Owner()
        let first = make(owner)
        try first.execute(assign, generation: 7)
        let before = owner.checks
        try reject(.permission) { try first.execute(Array("mark=0".utf8), generation: 8) }
        guard owner.checks == before else { throw Failure.mismatch }
        owner.reenter = true
        guard try first.evaluate(query, generation: 7) == [.integer(63)], !owner.reenter else {
            throw Failure.mismatch
        }
        let other = make()
        guard try other.evaluate(query, generation: 7) == [.none] else { throw Failure.mismatch }
        try other.execute(Array("mark=21".utf8), generation: 7)
        guard try first.evaluate(query, generation: 7) == [.integer(63)] else { throw Failure.mismatch }
        first.invalidate()
        first.invalidate()
        try closed(first)
        guard try other.evaluate(query, generation: 7) == [.integer(21)] else { throw Failure.mismatch }

        let abort = Owner()
        let cancelled = make(abort)
        try cancelled.execute(assign, generation: 7)
        abort.stop = true
        do {
            try cancelled.execute(Array("mark=0".utf8), generation: 7)
            throw Failure.mismatch
        } catch Failure.cancelled {}
        abort.stop = false
        try closed(cancelled)

        let problems: [(LuaError.Stage, String)] = [
            (.runtime, "mark=0; local f=nil; f()"),
            (.syntax, "local x ="),
            (.limit, "mark=0; while true do end"),
            (.permission, "mark=0; return mark, {}"),
            (.unsupported, "goto retry"),
        ]
        for (stage, text) in problems {
            let job = make()
            try job.execute(assign, generation: 7)
            try reject(stage) { _ = try job.evaluate(Array(text.utf8), generation: 7) }
            try closed(job)
        }

        let small = make(bytes: 32_768)
        var admitted = 0
        do {
            for _ in 0..<32 {
                try small.execute(assign, generation: 7)
                admitted += 1
            }
            throw Failure.mismatch
        } catch let error as LuaError {
            guard error.stage == .limit && admitted > 0 && admitted < 32 else { throw Failure.mismatch }
        }
        try closed(small)

        let release = Owner()
        do {
            let cyclic = make(release)
            try cyclic.execute(Array("t={}; t.me=t; t.fn=function() return t end".utf8), generation: 7)
            try cyclic.execute(Array("t[t]=t.fn".utf8), generation: 7)
            cyclic.invalidate()
        }
        guard release.job == nil else { throw Failure.mismatch }
        return admitted
    }

    static func boundaries() throws {
        let plain = LuaDocument(generation: 7, work: 100_000, bytes: 1_048_576, checkpoint: {})
        try plain.execute(Array("x=1;return {},function() end".utf8), generation: 7)
        guard try plain.evaluate(Array("return x".utf8), generation: 7) == [.none] else {
            throw Failure.mismatch
        }
        do {
            try plain.execute(Array("bad()".utf8), generation: 7)
            throw Failure.mismatch
        } catch let error as LuaError {
            guard error.stage == .runtime, error.chunk == nil else { throw Failure.mismatch }
        }

        for arguments in [[LuaScalar](repeating: .none, count: 4097),
                          [.bytes([UInt8](repeating: 32, count: 1_048_577))]] {
            let job = make()
            try job.execute(Array("mark=3".utf8), generation: 7)
            do {
                _ = try job.evaluate(Array("return ...".utf8), generation: 7, arguments: arguments)
                throw Failure.mismatch
            } catch let error as LuaError {
                guard error.stage == .limit, error.chunk == 2 else { throw Failure.mismatch }
            }
            try closed(job)
        }

        let functions = """
            function step(n,i) if i<n then return i+1,2*i end end
            function key(n) return n+1 end
            function item(n) return n*10,n end
            """
        let code = """
            local t={item(1),item(2)}
            for i,v in step,3,0 do t[key(i+2)]=v+1 end
            return t[1],t[2],t[3],t[4],t[5],t[6]
            """
        let builder = make()
        try builder.execute(Array(functions.utf8), generation: 7)
        let actual = try builder.evaluate(Array(code.utf8), generation: 7)
        guard actual == [10, 20, 2, 1, 3, 5].map(LuaScalar.integer) else { throw Failure.mismatch }

        let failing = "\n\nfunction f() local x; x() end"
        let examples: [([String], LuaError.Stage, Int, Int)] = [
            ([failing, "f()"], .runtime, 1, 3),
            (["v=1", failing, "function g() f() end", "g()"], .runtime, 2, 3),
            (["\nfunction f() return nil end", "local x=f()\n\n\nx()"], .runtime, 2, 4),
            (["function make() return function()\n\nbad() end end", "saved=make()", "saved()"],
             .runtime, 1, 3),
            (["mark=1", "\nreturn +"], .syntax, 2, 2)
        ]
        for (sources, stage, chunk, line) in examples {
            let job = make()
            try reject(.permission) { try job.execute([], generation: 8) }
            for source in sources.dropLast() { try job.execute(Array(source.utf8), generation: 7) }
            guard let last = sources.last else { throw Failure.mismatch }
            do {
                try job.execute(Array(last.utf8), generation: 7)
                throw Failure.mismatch
            } catch let error as LuaError {
                guard error.stage == stage, error.chunk == chunk, error.line == line else {
                    throw Failure.mismatch
                }
            }
            try closed(job)
        }
    }
}
