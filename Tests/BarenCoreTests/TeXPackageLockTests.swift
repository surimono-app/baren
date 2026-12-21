import Foundation
import XCTest
@testable import BarenCore

final class TeXPackageLockTests: XCTestCase {
    typealias Catalog = TeXPackageCatalog
    typealias Resolver = TeXPackageResolver
    typealias Lock = TeXPackageLock
    typealias Failure = TeXPackageResolutionError

    private func data(_ id: Catalog.ID, _ name: String) -> Data { Data((id.version + name).utf8) }
    private func make(_ version: String, _ origin: Catalog.Origin,
                      name: String = "classes", files: [String] = ["article.cls", "size10.clo"],
                      requires: [Catalog.Dependency] = [], location: String = "test") -> Catalog.Release {
        let id = Catalog.ID(package: name, version: version, origin: origin, location: location)
        return .init(id: id, files: files.map { .init(path: $0, sha256: DisplayCatalogDigest.sha256(data(id, $0))) },
                     dependencies: requires)
    }
    private func saved(_ resolver: Resolver) throws -> Lock {
        let original = try resolver.snapshot()
        let encoded = try JSONEncoder().encode(original)
        let restored = try JSONDecoder().decode(Lock.self, from: encoded)
        XCTAssertEqual(original, restored)
        return restored
    }
    private func check<T>(_ error: Failure, _ body: @autoclosure () throws -> T, line: UInt = #line) {
        XCTAssertThrowsError(try body(), line: line) { XCTAssertEqual($0 as? Failure, error, line: line) }
    }

    func testUnversionedCompleteLocalSetReportsRequiredEdition() throws {
        let one = make("1", .bundled)
        let outer = make("1", .installed, name: "outer", files: ["outer.sty"],
                         requires: [.init(package: "classes", version: "1")])
        let c = try Catalog(releases: [one, outer])
        let r = try Resolver(catalog: c, project: { $0 == "outer.sty" ? nil : Data($0.utf8) }, distribution: data)
        _ = try r.read("article.cls")
        _ = try r.read("size10.clo")
        check(.unverifiedProjectVersion("classes", "1"), try r.read("outer.sty"))
    }

    func testTwoDocumentsRetainDifferentSourcesAfterUpgradeAndRestart() throws {
        let first = make("1", .installed), second = make("2", .installed), current = make("3", .bundled)
        let original = try Catalog(releases: [first, second])
        let updated = try Catalog(releases: [current, second, first])
        let locks = try [first, second].map { item in
            let session = try Resolver(catalog: original, preferred: [item.id], project: { _ in nil }, distribution: data)
            XCTAssertNil(try session.read("./article.cls"))
            XCTAssertNotNil(try session.read("article.cls"))
            XCTAssertNotNil(try session.read("size10.clo"))
            let saved = try saved(session)
            XCTAssertEqual(saved.releases.map(\.id), [item.id])
            XCTAssertEqual(saved.files.map(\.provider), [nil, item.id, item.id])
            XCTAssertTrue(saved.files[0].projectOnly)
            XCTAssertTrue(saved.files[0].missing)
            return saved
        }
        for (lock, item) in zip(locks, [first, second]) {
            let reloaded = try Resolver(catalog: updated, locked: lock, project: { _ in nil }, distribution: data)
            XCTAssertTrue(try reloaded.revalidate(lock))
            XCTAssertEqual(try reloaded.read("article.cls")?.provider, item.id)
            XCTAssertEqual(try reloaded.read("size10.clo")?.provider, item.id)
            let unlocked = try Resolver(catalog: updated, project: { _ in nil }, distribution: data)
            XCTAssertFalse(try unlocked.revalidate(lock))
        }
        check(.unavailable(first.id), try Resolver(catalog: Catalog(releases: [current]), locked: locks[0],
                                                   project: { _ in nil }, distribution: data))
    }

    func testTransitiveManifestIncludesUnusedCompanionsWithoutOpeningThem() throws {
        let first = make("1", .bundled)
        let outer = make("1", .bundled, name: "wrapper", files: ["wrap.sty"],
                         requires: [.init(package: "classes", version: "1")])
        let original = try Catalog(releases: [first, outer])
        var calls = [String]()
        let resolver = try Resolver(catalog: original, project: { _ in nil }) { id, path in
            calls.append(path)
            return self.data(id, path)
        }
        XCTAssertNotNil(try resolver.read("wrap.sty"))
        let saved = try saved(resolver)
        XCTAssertEqual(saved.releases.map(\.id), [first.id, outer.id])
        XCTAssertEqual(calls, ["wrap.sty"])
        let changed = make("1", .bundled, files: ["article.cls", "size10.clo", "size12.clo"])
        check(.modifiedRelease(first.id),
              try Resolver(catalog: Catalog(releases: [changed, outer]), locked: saved,
                           project: { _ in nil }, distribution: data))
        let moved = make("1", .bundled, location: "other")
        check(.unavailable(first.id),
              try Resolver(catalog: Catalog(releases: [moved, outer]), locked: saved,
                           project: { _ in nil }, distribution: data))
    }

    func testProjectAdditionCannotShadowPinnedProviderAndNewNamesRequireAnUpdate() throws {
        let catalog = try Catalog(releases: [make("1", .bundled)])
        let original = try Resolver(catalog: catalog, project: { _ in nil }, distribution: data)
        XCTAssertNotNil(try original.read("article.cls"))
        let lock = try saved(original)
        var calls = [String]()
        let project = try Resolver(catalog: catalog, locked: lock, project: { key in
            calls.append(key)
            return Data("new".utf8)
        }) { _, _ in XCTFail(); return nil }
        check(.projectConflict("article.cls"), try project.read("article.cls"))
        XCTAssertThrowsError(try project.snapshot())
        let fresh = try Resolver(catalog: catalog, locked: lock, project: { key in
            calls.append(key)
            return nil
        }, distribution: data)
        check(.unrecorded("size10.clo"), try fresh.read("size10.clo"))
        XCTAssertEqual(calls, ["article.cls"])
    }

    func testLocalProjectOverrideRetainsBytesScopeAndPermission() throws {
        let catalog = try Catalog(releases: [make("1", .bundled)])
        let source = { (key: String) -> Data? in key == "article.cls" ? Data("old".utf8) : nil }
        let original = try Resolver(catalog: catalog, projectOverrides: ["article.cls"], project: source, distribution: data)
        _ = try original.read("./article.cls")
        _ = try original.read("size10.clo")
        let receipt = try saved(original)
        XCTAssertTrue(receipt.files[0].isOverride)
        XCTAssertEqual(receipt.files[0].sha256, DisplayCatalogDigest.sha256(Data("old".utf8)))
        let same = try Resolver(catalog: catalog, locked: receipt, project: source, distribution: data)
        XCTAssertTrue(try same.revalidate(receipt))
        XCTAssertThrowsError(try same.revalidate(receipt))
        let changed = try Resolver(catalog: catalog, locked: receipt, project: { _ in Data("new".utf8) }, distribution: data)
        check(.modifiedProjectFile("article.cls"), try changed.read("./article.cls"))
        let missing = try Resolver(catalog: catalog, locked: receipt, project: { _ in nil }) { _, _ in XCTFail(); return nil }
        check(.missingProjectFile("article.cls"), try missing.read("./article.cls"))
        enum Denied: Error { case revoked }
        let denied = try Resolver(catalog: catalog, locked: receipt, project: { _ in throw Denied.revoked }, distribution: data)
        XCTAssertThrowsError(try denied.revalidate(receipt)) { XCTAssertTrue($0 is Denied) }
        XCTAssertThrowsError(try denied.snapshot())
    }

    func testNegativeProbeCannotBeReplacedEvenByAnInstalledPackage() throws {
        let empty = try Catalog(releases: [])
        let resolver = try Resolver(catalog: empty, project: { _ in nil }, distribution: data)
        XCTAssertNil(try resolver.read("optional.sty"))
        let receipt = try saved(resolver)
        let extra = make("1", .installed, files: ["optional.sty"])
        let installed = try Catalog(releases: [extra])
        let locked = try Resolver(catalog: installed, locked: receipt, project: { _ in nil }) { _, _ in XCTFail(); return nil }
        check(.presenceChanged("optional.sty"), try locked.read("optional.sty"))
        let changed = try Resolver(catalog: installed, project: { _ in nil }, distribution: data)
        XCTAssertFalse(try changed.revalidate(receipt))
        let before = try Resolver(catalog: empty, project: { _ in nil }, distribution: data)
        XCTAssertNil(try before.read("./optional.sty"))
        let explicit = try saved(before)
        let scope = try Resolver(catalog: installed, locked: explicit, project: { _ in nil }) { _, _ in XCTFail(); return nil }
        XCTAssertTrue(try scope.revalidate(explicit))
    }

    func testAnIncompleteReleaseListCannotChooseNewProvidersForOverridesOrDependencies() throws {
        let one = make("1", .installed)
        let wrapper = make("1", .bundled, name: "outer", files: ["wrapper.sty"],
                           requires: [.init(package: "classes", version: "1")])
        let catalog = try Catalog(releases: [one, wrapper])
        let host = try Resolver(catalog: catalog, project: { _ in nil }, distribution: data)
        _ = try host.read("wrapper.sty")
        let full = try saved(host)
        let incomplete = Lock(releases: full.releases.filter { $0.id != one.id }, files: full.files)
        XCTAssertThrowsError(try Resolver(catalog: catalog, locked: incomplete, project: { _ in nil }, distribution: data))
        let custom = try Resolver(catalog: catalog, projectOverrides: ["article.cls"],
                                  project: { _ in Data("old".utf8) }, distribution: data)
        _ = try custom.read("article.cls")
        let changed = Lock(releases: [], files: try saved(custom).files)
        XCTAssertThrowsError(try Resolver(catalog: catalog, locked: changed, project: { _ in Data("old".utf8) },
                                          distribution: data))
    }

    func testDifferentLockCannotRevalidateAnEmptyOrShorterReceipt() throws {
        let c = try Catalog(releases: [make("1", .bundled)])
        let reader = try Resolver(catalog: c, project: { _ in nil }, distribution: data)
        let empty = try saved(reader)
        _ = try reader.read("article.cls")
        let subset = try saved(reader)
        _ = try reader.read("size10.clo")
        let locked = try Resolver(catalog: c, locked: saved(reader), project: { _ in nil }, distribution: data)
        XCTAssertFalse(try locked.revalidate(empty))
        XCTAssertFalse(try locked.revalidate(subset))
    }

    func testRevalidationUsesRawFileSpellingAndNoRetainedData() throws {
        let c = try Catalog(releases: [])
        let original = try Resolver(catalog: c, project: { _ in Data("x".utf8) }, distribution: data)
        _ = try original.read("\u{00e9}.tex")
        let lock = try saved(original)
        let other = try Resolver(catalog: c, project: { _ in Data("x".utf8) }, distribution: data)
        _ = try other.read("e\u{0301}.tex")
        XCTAssertNotEqual(try saved(other), lock)
        let restricted = try Resolver(catalog: c, locked: lock, project: { _ in XCTFail(); return nil }, distribution: data)
        check(.unrecorded("e\u{0301}.tex"), try restricted.read("e\u{0301}.tex"))
    }

    func testBothAbsenceScopesAndProjectOnlyMissAfterDistributionSurviveRestore() throws {
        let c = try Catalog(releases: [make("1", .bundled)])
        let original = try Resolver(catalog: c, project: { _ in nil }, distribution: data)
        XCTAssertNotNil(try original.read("article.cls"))
        XCTAssertNil(try original.read("./article.cls"))
        XCTAssertNil(try original.read("missing.sty"))
        XCTAssertNil(try original.read("./missing.sty"))
        let record = try saved(original)
        XCTAssertEqual(record.files.map(\.missing), [false, true, true, true])
        let locked = try Resolver(catalog: c, locked: record, project: { _ in nil }, distribution: data)
        XCTAssertTrue(try locked.revalidate(record))
    }

    func testNewEditionsCannotClaimAnAlreadyLockedFile() throws {
        let p = make("1", .bundled, name: "first", files: ["x.sty"])
        let q = make("1", .installed, name: "second", files: ["q.sty"])
        let upgrade = make("2", .installed, name: "second", files: ["q.sty", "x.sty", "local.sty"])
        let original = try Catalog(releases: [p, q])
        let updated = try Catalog(releases: [p, q, upgrade])
        for customized in [false, true] {
            let project: (String) -> Data? = { path in
                path == "local.sty" || (customized && path == "x.sty") ? Data(path.utf8) : nil
            }
            for names in [["x.sty", "q.sty", "local.sty"], ["local.sty", "q.sty", "x.sty"]] {
                let job = try Resolver(catalog: original, projectOverrides: customized ? ["x.sty"] : [],
                                       project: project, distribution: data)
                for name in names { _ = try job.read(name) }
                let lock = try saved(job)
                let restored = try Resolver(catalog: updated, locked: lock, project: project, distribution: data)
                XCTAssertTrue(try restored.revalidate(lock))
                XCTAssertEqual(try restored.read("q.sty")?.provider, q.id)
                XCTAssertEqual(try restored.read("x.sty")?.provider, customized ? nil : p.id)
            }
        }
    }

    func testDistinctQueriesAndPositiveFileLimitsAfterDecoding() throws {
        let probe = try Resolver(catalog: .standard(), project: { _ in Data("x".utf8) }, distribution: data)
        _ = try probe.read("one.tex")
        let digest = try XCTUnwrap(try probe.snapshot().files.first?.sha256)
        func decode(_ files: Int, _ hits: Int) throws -> Lock {
            let entries = (0..<files).map {
                Lock.File(path: "dep\($0).tex", projectOnly: false, provider: nil,
                          sha256: $0 < hits ? digest : nil, isOverride: false)
            }
            let encoded = try JSONEncoder().encode(Lock(releases: [], files: entries))
            return try JSONDecoder().decode(Lock.self, from: encoded)
        }
        XCTAssertEqual(try decode(1024, 255).files.count, 1024)
        XCTAssertThrowsError(try decode(1025, 255))
        XCTAssertThrowsError(try decode(1024, 256))
    }

    func testRefreshingExplicitChoicesIgnoresNewEditionsOfAnotherChosenOwner() throws {
        let p = make("1", .bundled, name: "first", files: ["x.sty"])
        let q = make("1", .installed, name: "second", files: ["q.sty"])
        let update = make("2", .installed, name: "second", files: ["q.sty", "x.sty"])
        let catalog = try Catalog(releases: [p, q, update])
        for names in [["x.sty", "q.sty"], ["q.sty", "x.sty"]] {
            let refresh = try Resolver(catalog: catalog, preferred: [p.id, q.id], project: { _ in nil }, distribution: data)
            for name in names {
                XCTAssertEqual(try refresh.read(name)?.provider, name == "q.sty" ? q.id : p.id)
            }
            let updated = try saved(refresh)
            XCTAssertEqual(updated.releases.map(\.id), [p.id, q.id])
        }
        // Without an explicit owner for x, q must not be silently completed
        // by the other package just because its second edition has that name.
        let partial = try Resolver(catalog: catalog, preferred: [q.id], project: { _ in nil }, distribution: data)
        _ = try partial.read("q.sty")
        XCTAssertThrowsError(try partial.read("x.sty"))
    }

    func testMissingOverriddenMemberReportsChangedInventoryBeforeOverrideValidation() throws {
        let original = make("1", .bundled)
        let catalog = try Catalog(releases: [original])
        let job = try Resolver(catalog: catalog, projectOverrides: ["article.cls"],
                               project: { _ in Data("old".utf8) }, distribution: data)
        _ = try job.read("article.cls")
        let lock = try saved(job)
        let changed = make("1", .bundled, files: ["size10.clo"])
        check(.modifiedRelease(original.id),
              try Resolver(catalog: Catalog(releases: [changed]), locked: lock,
                           project: { _ in XCTFail(); return nil }, distribution: data))
    }

    func testResolverSnapshotAndRestoreAtBothLimits() throws {
        let c = try Catalog(releases: [])
        func project(_ name: String) -> Data? { name.hasSuffix(".tex") ? Data("X".utf8) : nil }
        let resolver = try Resolver(catalog: c, project: project, distribution: data)
        for i in 0..<255 { XCTAssertNotNil(try resolver.read("file\(i).tex")) }
        let hits = try saved(resolver)
        for i in 255..<1024 { XCTAssertNil(try resolver.read("file\(i).sty")) }
        let full = try saved(resolver)
        let restored = try Resolver(catalog: c, locked: full, project: project, distribution: data)
        XCTAssertTrue(try restored.revalidate(full))
        XCTAssertThrowsError(try restored.read("one-more.sty")) {
            XCTAssertTrue(($0 as? BarenError)?.requirement == .hostInputLimit)
        }
        let more = try Resolver(catalog: c, project: project, distribution: data)
        XCTAssertTrue(try more.revalidate(hits))
        XCTAssertThrowsError(try more.read("one-more.tex")) {
            XCTAssertTrue(($0 as? BarenError)?.requirement == .hostInputLimit)
        }
    }

    func testMalformedOrFutureLocksCannotGrantAccess() throws {
        let resolver = try Resolver(catalog: .standard(), project: { _ in Data("old".utf8) }, distribution: data)
        _ = try resolver.read("chapter.tex")
        let encoded = try JSONEncoder().encode(resolver.snapshot())
        var raw = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        let files = try XCTUnwrap(raw["files"] as? [[String: Any]])
        var item = try XCTUnwrap(files.first)
        func invalid(_ records: [[String: Any]]) throws {
            raw["files"] = records
            let bad = try JSONSerialization.data(withJSONObject: raw)
            XCTAssertThrowsError(try JSONDecoder().decode(Lock.self, from: bad))
        }
        try invalid(files + files)
        for path in ["/x", "../x", "./chapter.tex", "a/./b", ""] {
            var other = item
            other["path"] = path
            try invalid([other])
        }
        item["sha256"] = "not a digest"
        try invalid([item])
        raw["formatVersion"] = 2
        try invalid(files)
    }
}
