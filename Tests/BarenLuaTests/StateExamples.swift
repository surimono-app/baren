import BarenLua

/// Separate chunks checked against LuaTeX and LuaHBTeX. Each statement
/// ran in its own TeX group. A query asks for the same list of scalars.
enum StateExamples {
    enum Failure: Error { case mismatch(String, Int) }

    private enum Action {
        case execute(String)
        case query(String, [LuaScalar])
    }

    private static let jobs: [(String, [Action])] = [
        ("counter", [
            .execute("local n=3; function acc(x) n=n+x; return n end"),
            .query("return acc(4),n", [.integer(7), .none]),
            .query("return acc(5),n", [.integer(12), .none]),
            .query("return acc(-4)", [.integer(8)]),
        ]),
        ("identity", [
            .execute("obj={v=1}; ref=obj; obj.me=obj; m={[obj]=8}"),
            .execute("ref.v=17"),
            .query("return obj.v,ref==obj,obj.me==obj,m[ref]", [.integer(17), .boolean(true), .boolean(true), .integer(8)]),
        ]),
        ("mutual", [
            .execute("function ping(x) if x==0 then return 10 end; return pong(x-1)+1 end"),
            .execute("function pong(x) if x==0 then return 20 end; return ping(x-1)+2 end"),
            .query("return ping(3),pong(3),ping(0)", [.integer(24), .integer(15), .integer(10)]),
            .query("return ping(2),pong(2)", [.integer(13), .integer(23)]),
        ]),
        ("environment", [
            .execute("local private={n=20}; function inc() local _ENV=private; n=n+1; return n end"),
            .execute("n=7"),
            .query("return inc(),n", [.integer(21), .integer(7)]),
            .query("return inc(),n", [.integer(22), .integer(7)]),
        ]),
        ("rebind", [
            .execute("save=function() return mark end; _ENV={mark=81}"),
            .execute("mark=42"),
            .query("return save(),mark", [.integer(81), .integer(42)]),
        ]),
        ("self", [
            .execute("box={x=2}; function box:add(y) self.x=self.x+y; return self.x end"),
            .query("return box:add(9),box.x", [.integer(11), .integer(11)]),
            .execute("t=box; box={x=5}; t.add(box,6)"),
            .query("return box.x,t.x,t:add(1)", [.integer(11), .integer(11), .integer(12)]),
        ]),
        ("varargs", [
            .execute("function map(x,...) return x+1,... end"),
            .execute("function relay(...) return map(...) end"),
            .query("return relay(4,nil,3,nil)", [.integer(5), .none, .integer(3), .none]),
            .query("return relay(2,false)", [.integer(3), .boolean(false)]),
        ]),
        ("discard", [
            .execute("seen=3; return {a=1},function() seen=0 end"),
            .query("return seen", [.integer(3)]),
            .execute("seen=seen+1; return seen"),
            .query("return seen", [.integer(4)]),
        ]),
        ("generation", [
            .execute("local x=4; Q=function() return x end; old=Q"),
            .execute("local x=9; Q=function() return x end"),
            .query("return old(),Q(),x,old==Q", [.integer(4), .integer(9), .none, .boolean(false)]),
        ]),
        ("nested", [
            .execute("function maker(x) return function(y) x=x+y; return x end end"),
            .execute("a=maker(5); b=maker(8)"),
            .query("return a(1),b(-2)", [.integer(6), .integer(6)]),
            .query("return b(2),a(-4)", [.integer(8), .integer(2)]),
        ]),
        ("recursion", [
            .execute("local function f(x) if x==0 then return 1 end; return x*f(x-1) end; factorial=f"),
            .query("return factorial(4),f", [.integer(24), .none]),
            .query("return factorial(6)", [.integer(720)]),
        ]),
        ("closurekey", [
            .execute("function f() return 3 end; first=f; names={[f]=24}"),
            .execute("function f() return 6 end; names[f]=42"),
            .query("return names[first],names[f],first(),f()", [.integer(24), .integer(42), .integer(3), .integer(6)]),
        ]),
    ]

    static func check() throws -> Int {
        var count = 0
        for (name, actions) in jobs {
            let job = LuaDocument(generation: 1, work: 200_000, bytes: 1_048_576,
                                  lifetime: .document, checkpoint: {})
            for (i, action) in actions.enumerated() {
                switch action {
                case .execute(let source):
                    try job.execute(Array(source.utf8), generation: 1)
                case let .query(source, expected):
                    let got = try job.evaluate(Array(source.utf8), generation: 1)
                    guard got == expected else { throw Failure.mismatch(name, i) }
                }
                count += 1
            }
            job.invalidate()
        }
        return count
    }
}
