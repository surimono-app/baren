import XCTest
@testable import BarenCore

final class HookRegistryTests: XCTestCase {
    func testDocumentRegistrationDuringOrAfterExecutionRunsImmediately() {
        for kind in [DocumentHookKind.begin, .end] {
            var hooks = HookRegistry()
            let name = kind.rawValue
            XCTAssertEqual(hooks.register(name, tokens: [], label: "class"), .stored)
            hooks.addNext(name, tokens: [], usesArguments: false)
            XCTAssertEqual(hooks.documentHook(kind)?.names, ["class"])
            XCTAssertEqual(hooks[name]?.nextContributions.count, 1)

            hooks.start(kind)
            XCTAssertEqual(hooks.documentHook(kind)?.phase, .running)
            XCTAssertEqual(hooks.register(name, tokens: [], label: "early"), .runNow)
            XCTAssertEqual(hooks.documentHook(kind)?.hasContributions, false)
            XCTAssertEqual(hooks[name]?.nextContributions.count, 1)
            hooks.finish(kind)
            XCTAssertTrue(hooks.isCompleted(name))
            XCTAssertEqual(hooks.register(name, tokens: [], label: "late"), .runNow)
        }
    }

    func testMissingLabelsAndArgumentCodePreserveDocumentBoundaries() {
        var hooks = HookRegistry()
        XCTAssertFalse(hooks.remove("not-declared", label: "top-level"))
        XCTAssertNil(hooks["not-declared"])
        for kind in [DocumentHookKind.begin, .end] {
            let hook = kind.rawValue
            XCTAssertEqual(hooks.register(hook, tokens: [], label: "A", usesArguments: true), .cannotSupplyArguments)
            XCTAssertNil(hooks.documentHook(kind))
            XCTAssertTrue(hooks.remove(hook, label: "top-level"))
        }
    }

    func testDocumentWildcardClearsBothStoresWithoutChangingTheOtherHook() {
        var hooks = HookRegistry()
        for kind in [DocumentHookKind.begin, .end] {
            XCTAssertEqual(hooks.register(kind.rawValue, tokens: [], label: "A"), .stored)
            hooks.addNext(kind.rawValue, tokens: [], usesArguments: false)
        }
        XCTAssertFalse(hooks.remove("begindocument", label: "unknown"))
        XCTAssertEqual(hooks.documentHook(.begin)?.names, ["A"])
        XCTAssertTrue(hooks.remove("begindocument", label: "*"))
        XCTAssertEqual(hooks.documentHook(.begin)?.hasContributions, false)
        XCTAssertEqual(hooks["begindocument"]?.nextContributions.count, 0)
        XCTAssertEqual(hooks.documentHook(.end)?.names, ["A"])
        XCTAssertEqual(hooks["enddocument"]?.nextContributions.count, 1)
    }

    func testOneTimeHookKeepsItsDeclarationAndPendingNextCodeInAnIndependentCopy() {
        var parent = HookRegistry()
        let hook = "probe"
        parent.addNext(hook, tokens: [], usesArguments: true)
        XCTAssertEqual(parent.register(hook, tokens: [], label: "A"), .stored)
        parent.declare(hook, reversed: true, argumentCount: 2)
        XCTAssertEqual(parent[hook]?.names, ["A"])
        XCTAssertEqual(parent[hook]?.nextContributions.count, 1)
        var child = parent.forRunningHead
        child.completeOnce(hook)
        XCTAssertTrue(child.isCompleted(hook))
        XCTAssertEqual(child[hook]?.declaredReversed, true)
        XCTAssertEqual(child[hook]?.argumentCount, 2)
        XCTAssertEqual(child[hook]?.hasContributions, false)
        XCTAssertEqual(child[hook]?.nextContributions.first?.usesArguments, true)
        child.clearNext(hook)
        XCTAssertEqual(child.register(hook, tokens: [], label: nil), .runNow)
        XCTAssertEqual(child.register(hook, tokens: [], label: nil, usesArguments: true), .cannotSupplyArguments)
        XCTAssertFalse(parent.isCompleted(hook))
        XCTAssertEqual(parent[hook]?.names, ["A"])
        XCTAssertEqual(parent[hook]?.nextContributions.count, 1)
    }
}
