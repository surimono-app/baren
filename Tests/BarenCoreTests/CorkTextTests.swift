import XCTest
@testable import BarenCore

/// Expected dimensions were recorded with the original TeX Live t1enc.def
/// and original EC TFM before the implementation changed. The DVI fixtures
/// are also compared with independently captured T1 reference observations.
final class CorkTextTests: XCTestCase {
    func testParagraphStartingFallbackIsExplicitButCompositeRunsEveryPar() throws {
        XCTAssertThrowsError(try compile(#"\everypar{\typeout{PAR}}\'{!}Z"#)) { error in
            XCTAssertTrue(String(describing: error).contains("nonempty everypar"))
        }
        XCTAssertEqual(try compile(#"\everypar{\typeout{PAR}}\'{a}Z"#).messages, ["PAR"])
        XCTAssertEqual(try compile(#"\everypar{\typeout{PAR}}\noindent\'{!}Z"#).messages, ["PAR"])
    }
    func testFallbackSpaceFactorStartsWithItsOwnBase() throws {
        let document = try compile(#"""
            \setbox0=\hbox{A\'{!}\edef\savedfactor{\the\spacefactor}\typeout{BAREN-bang/\savedfactor}}
            \sfcode33=0
            \setbox0=\hbox{A\'{!}\edef\savedfactor{\the\spacefactor}\typeout{BAREN-zero/\savedfactor}}
            \setbox0=\hbox{A\'{}\edef\savedfactor{\the\spacefactor}\typeout{BAREN-empty/\savedfactor}}
            """#)
        XCTAssertEqual(document.messages, ["BAREN-bang/3000", "BAREN-zero/1000", "BAREN-empty/1000"])
    }
    func testFallbackRejectsUnmodeledHBoxAndGlobalDefinitions() {
        for prefix in [#"\everyhbox{\kern1pt}"#, #"\globaldefs=1 "#] {
            XCTAssertThrowsError(try compile(prefix + #"\'{!}"#))
        }
    }
    func testFallbackRejectsPendingAfterAssignment() {
        XCTAssertThrowsError(try compile(#"\def\injected{\kern1pt}\afterassignment\injected\'{!}"#)) { error in
            XCTAssertTrue(String(describing: error).contains("pending afterassignment"))
        }
    }
    private let shapes = #"""
    \DeclareFontFamily{T1}{cmr}{}
    \def\ECfamily#1#2#3{\DeclareFontShape{T1}{cmr}{#1}{#2}{<5><6><7><8><9><10><10.95><12><14.4><17.28><20.74><24.88><29.86><35.83>genb*#3}{}}
    \ECfamily{m}{n}{ecrm}\ECfamily{m}{it}{ecti}\ECfamily{m}{sl}{ecsl}
    \ECfamily{m}{sc}{eccc}\ECfamily{bx}{n}{ecbx}
    """#
    private func compile(_ body: String) throws -> PageDocument {
        try Baren.compile(entry: "main.tex", files: ["main.tex":
            #"\documentclass{baren}\pagestyle{empty}"# + shapes +
            #"\begin{document}\usefont{T1}{cmr}{m}{n}"# + body + #"\end{document}"#], fontProfile: .computerModern)
    }

    func testSymbolsKeepsOriginalMetrics() throws {
        let doc = try compile(#"""
        \def\probe#1{\setbox0=\hbox{#1}\typeout{BAREN-\number\wd0/\number\ht0/\number\dp0}\noindent\box0\par}
        \probe{\AE{} \DH{} \DJ{} \L{} \NG{} \OE{} \O{} \SS{}}
        \probe{\TH{} \ae{} \dh{} \dj{} \guillemetleft{} \guillemetright{} \guillemotleft{} \guillemotright{}}
        \probe{\guilsinglleft{} \guilsinglright{} \i{} \j{} \ij{} \IJ{} \l{} \ng{}}
        \probe{\oe{} \o{} \quotedblbase{} \quotesinglbase{} \ss{} \textasciicircum{} \textasciitilde{} \textbackslash{}}
        \probe{\textbar{} \textcompwordmark{} \textdollar{} \textemdash{} \textendash{} \textexclamdown{} \textgreater{} \textless{}}
        \probe{\textquestiondown{} \textquotedblleft{} \textquotedblright{} \textquotedbl{} \textquoteleft{} \textquoteright{} \textsection{} \textsterling{}}
        \probe{\textunderscore{} \textvisiblespace{} \th{} \textbraceleft{} \textbraceright{}}
        """#)
        XCTAssertEqual(doc.messages, [
            "BAREN-5951400/479570/31850",
            "BAREN-4559100/451360/0",
            "BAREN-4024020/451360/127400",
            "BAREN-4331600/491400/163800",
            "BAREN-4222400/491400/163800",
            "BAREN-3785600/451360/127400",
            "BAREN-2730000/491400/163800",
        ])
    }

    func testCompositesKeepsOriginalMetrics() throws {
        let doc = try compile(#"""
        \def\probe#1{\setbox0=\hbox{#1}\typeout{BAREN-\number\wd0/\number\ht0/\number\dp0}\noindent\box0\par}
        \probe{\.{i} \.{\i} \u{A} \k{A} \'{C} \v{C} \v{D} \v{E}}
        \probe{\k{E} \u{G} \'{L} \v{L} \'{N} \v{N} \H{O} \'{R}}
        \probe{\v{R} \'{S} \v{S} \c{S} \v{T} \c{T} \H{U} \r{U}}
        \probe{\"{Y} \'{Z} \v{Z} \.{Z} \.{I} \u{a} \k{a} \'{c}}
        \probe{\v{c} \v{d} \v{e} \k{e} \u{g} \'{l} \v{l} \'{n}}
        \probe{\v{n} \H{o} \'{r} \v{r} \'{s} \v{s} \c{s} \v{t}}
        \probe{\c{t} \H{u} \r{u} \"{y} \'{z} \v{z} \.{z} \`{A}}
        \probe{\'{A} \^{A} \~{A} \"{A} \r{A} \c{C} \`{E} \'{E}}
        \probe{\^{E} \"{E} \`{I} \'{I} \^{I} \"{I} \~{N} \`{O}}
        \probe{\'{O} \^{O} \~{O} \"{O} \`{U} \'{U} \^{U} \"{U}}
        \probe{\'{Y} \`{a} \'{a} \^{a} \~{a} \"{a} \r{a} \c{c}}
        \probe{\`{e} \'{e} \^{e} \"{e} \`{i} \`{\i} \'{i} \'{\i}}
        \probe{\^{i} \^{\i} \"{i} \"{\i} \~{n} \`{o} \'{o} \^{o}}
        \probe{\~{o} \"{o} \`{u} \'{u} \^{u} \"{u} \'{y}}
        """#)
        XCTAssertEqual(doc.messages, [
            "BAREN-4768400/584220/127400",
            "BAREN-5282550/584220/127400",
            "BAREN-5032300/584220/111475",
            "BAREN-4404400/584220/127400",
            "BAREN-3982160/561235/127400",
            "BAREN-3763760/451360/111475",
            "BAREN-4222400/561235/127400",
            "BAREN-5350800/584220/111475",
            "BAREN-4368000/584220/0",
            "BAREN-5532800/584220/0",
            "BAREN-4277000/561235/111475",
            "BAREN-3421600/434721/0",
            "BAREN-3676400/434721/0",
            "BAREN-3767400/434721/127400",
        ])
    }

    func testRawSlotsKeepsOriginalMetrics() throws {
        let doc = try compile(#"""
        \def\probe#1{\setbox0=\hbox{#1}\typeout{BAREN-\number\wd0/\number\ht0/\number\dp0}\noindent\box0\par}
        \probe{\char0{} \char1{} \char2{} \char3{} \char4{} \char5{} \char6{} \char7{} \char8{} \char9{} \char10{} \char11{} \char12{} \char13{} \char14{} \char15{}}
        \probe{\char16{} \char17{} \char18{} \char19{} \char20{} \char21{} \char22{} \char23{} \char24{} \char25{} \char26{} \char27{} \char28{} \char29{} \char30{} \char31{}}
        \probe{\char32{} \char33{} \char34{} \char35{} \char36{} \char37{} \char38{} \char39{} \char40{} \char41{} \char42{} \char43{} \char44{} \char45{} \char46{} \char47{}}
        \probe{\char48{} \char49{} \char50{} \char51{} \char52{} \char53{} \char54{} \char55{} \char56{} \char57{} \char58{} \char59{} \char60{} \char61{} \char62{} \char63{}}
        \probe{\char64{} \char65{} \char66{} \char67{} \char68{} \char69{} \char70{} \char71{} \char72{} \char73{} \char74{} \char75{} \char76{} \char77{} \char78{} \char79{}}
        \probe{\char80{} \char81{} \char82{} \char83{} \char84{} \char85{} \char86{} \char87{} \char88{} \char89{} \char90{} \char91{} \char92{} \char93{} \char94{} \char95{}}
        \probe{\char96{} \char97{} \char98{} \char99{} \char100{} \char101{} \char102{} \char103{} \char104{} \char105{} \char106{} \char107{} \char108{} \char109{} \char110{} \char111{}}
        \probe{\char112{} \char113{} \char114{} \char115{} \char116{} \char117{} \char118{} \char119{} \char120{} \char121{} \char122{} \char123{} \char124{} \char125{} \char126{} \char127{}}
        \probe{\char128{} \char129{} \char130{} \char131{} \char132{} \char133{} \char134{} \char135{} \char136{} \char137{} \char138{} \char139{} \char140{} \char141{} \char142{} \char143{}}
        \probe{\char144{} \char145{} \char146{} \char147{} \char148{} \char149{} \char150{} \char151{} \char152{} \char153{} \char154{} \char155{} \char156{} \char157{} \char158{} \char159{}}
        \probe{\char160{} \char161{} \char162{} \char163{} \char164{} \char165{} \char166{} \char167{} \char168{} \char169{} \char170{} \char171{} \char172{} \char173{} \char174{} \char175{}}
        \probe{\char176{} \char177{} \char178{} \char179{} \char180{} \char181{} \char182{} \char183{} \char184{} \char185{} \char186{} \char187{} \char188{} \char189{} \char190{} \char191{}}
        \probe{\char192{} \char193{} \char194{} \char195{} \char196{} \char197{} \char198{} \char199{} \char200{} \char201{} \char202{} \char203{} \char204{} \char205{} \char206{} \char207{}}
        \probe{\char208{} \char209{} \char210{} \char211{} \char212{} \char213{} \char214{} \char215{} \char216{} \char217{} \char218{} \char219{} \char220{} \char221{} \char222{} \char223{}}
        \probe{\char224{} \char225{} \char226{} \char227{} \char228{} \char229{} \char230{} \char231{} \char232{} \char233{} \char234{} \char235{} \char236{} \char237{} \char238{} \char239{}}
        \probe{\char240{} \char241{} \char242{} \char243{} \char244{} \char245{} \char246{} \char247{} \char248{} \char249{} \char250{} \char251{} \char252{} \char253{} \char254{} \char255{}}
        """#)
        XCTAssertEqual(doc.messages, [
            "BAREN-8190000/434721/127400",
            "BAREN-8645000/491400/127400",
            "BAREN-8626800/491400/163800",
            "BAREN-8827000/451360/127400",
            "BAREN-10687950/451360/0",
            "BAREN-10192000/491400/163800",
            "BAREN-8135400/451360/127400",
            "BAREN-8268260/491400/163800",
            "BAREN-10833550/584220/127400",
            "BAREN-9928100/584220/127400",
            "BAREN-8208200/561235/127400",
            "BAREN-8057140/451360/127400",
            "BAREN-10019100/584220/111475",
            "BAREN-11584300/584220/31850",
            "BAREN-7935200/434721/111475",
            "BAREN-8936200/451360/127400",
        ])
        XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.texSlot), (0...255).map { UInt8($0) })
    }

    func testFallbackAccentsKeepsOriginalMetrics() throws {
        let doc = try compile(#"""
        \def\probe#1{\setbox0=\hbox{#1}\typeout{BAREN-\number\wd0/\number\ht0/\number\dp0}\noindent\box0\par}
        \probe{\={x} \'{q} \v{b} \H{w} \u{i} \.{e} \^{\i} \~{\j}}
        \probe{\`{} \'{} \^{} \~{} \"{} \H{} \r{} \v{} \u{} \={} \.{}}
        {\itshape\probe{\={x} \'{q} \v{b} \H{w} \u{i} \.{e}}}
        """#)
        XCTAssertEqual(doc.messages, [
            "BAREN-3913000/589680/127400",
            "BAREN-5805800/434721/0",
            "BAREN-3016464/589680/127400",
        ])
    }

    func testShapesKeepsOriginalMetrics() throws {
        let doc = try compile(#"""
        \def\probe#1{\setbox0=\hbox{#1}\typeout{BAREN-\number\wd0/\number\ht0/\number\dp0}\noindent\box0\par}
        \def\faces#1#2{\usefont{T1}{cmr}{#1}{#2}\probe{T\'{e} V\"{a} \'{A}V \c{c} \k{a} \v{z} \ae{} \oe{} \O{} \L{} \ss{} \TH{}}}
        \faces{m}{n}\faces{m}{it}\faces{m}{sl}\faces{m}{sc}\faces{bx}{n}
        """#)
        XCTAssertEqual(doc.messages, [
            "BAREN-8444800/561235/127400",
            "BAREN-8595485/560596/127400",
            "BAREN-8444800/561235/127400",
            "BAREN-9632168/561033/127400",
            "BAREN-9693775/574258/127400",
        ])
    }

    func testNumericAndPrecomposedCharactersRetainOrdinaryLigaturesAndKerns() throws {
        let doc = try compile(#"""
        \def\probe#1{\setbox0=\hbox{#1}\typeout{\number\wd0}\box0\par}
        \probe{T\'{e}}\probe{T\char233}\probe{\'{A}V}\probe{\char193 V}
        \probe{f\.{i}}\probe{fi}\probe{f\char105}\probe{f{\char105}}
        """#)
        XCTAssertEqual(doc.messages[0], doc.messages[1])
        XCTAssertEqual(doc.messages[2], doc.messages[3])
        XCTAssertEqual(doc.messages[4], doc.messages[5])
        XCTAssertEqual(doc.messages[5], doc.messages[6])
        XCTAssertNotEqual(doc.messages[6], doc.messages[7])
        XCTAssertTrue(doc.pages.flatMap(\.runs).contains { $0.texSlot == 233 && $0.text == "é" })
    }

    func testDeclaredCompositeUsesOriginalFirstTokenDispatch() throws {
        // LaTeX's composite dispatcher consumes the remaining argument after
        // finding a precomposed first token; the original DVI contains only á.
        let document = try compile(#"""
            \setbox0=\hbox{\'{ab}}\typeout{BAREN-\number\wd0/\number\ht0/\number\dp0}\box0
            """#)
        XCTAssertEqual(document.messages, ["BAREN-327600/420420/0"])
        XCTAssertEqual(document.pages.flatMap(\.runs).map(\.texSlot), [225])
        XCTAssertEqual(document.pages.flatMap(\.runs).map(\.text).joined(), "á")
    }

    func testUndefinedCorkConstructionFailsInsteadOfDroppingTheMark() throws {
        for body in [#"\c{x}"#, #"\k{x}"#, #"\'{qx}"#, #"\char256"#] {
            XCTAssertThrowsError(try compile(body), body)
        }
    }
}
