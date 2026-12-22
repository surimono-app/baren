import Foundation
import XCTest
@testable import BarenCore

final class TeXPackageCatalogTests: XCTestCase {
    typealias Catalog = TeXPackageCatalog
    private let a = String(repeating: "a", count: 64)
    private let b = String(repeating: "b", count: 64)

    private func release(_ version: String = "1", package: String = "classes",
                         origin: Catalog.Origin = .bundled, files: [Catalog.File]? = nil,
                         dependencies: [Catalog.Dependency] = []) -> Catalog.Release {
        .init(id: .init(package: package, version: version, origin: origin, location: "fixture"),
              files: files ?? [.init(path: "paper.cls", sha256: a), .init(path: "size.clo", sha256: b)],
              dependencies: dependencies)
    }

    func testInventoryRoundTripsAllOriginsWithoutResolvingOverlaps() throws {
        let old = release("1", origin: .installed)
        let downloaded = release("2", origin: .installed)
        let user = release("2", origin: .user)
        let bundle = release(package: "shared", files: [
            .init(path: "z.sty", sha256: a), .init(path: "paper.cls", sha256: b)
        ], dependencies: [.init(package: "z", version: "2"), .init(package: "a", version: "3")])
        let all = [downloaded, bundle, old, user]
        let catalog = try Catalog(releases: all)
        let snapshot = try catalog.inventory()
        XCTAssertEqual(snapshot.formatVersion, 1)
        XCTAssertEqual(snapshot.releases.map(\.id), [user.id, bundle.id, old.id, downloaded.id])
        XCTAssertEqual(snapshot.releases[1].files.map(\.path), ["paper.cls", "z.sty"])
        XCTAssertEqual(snapshot.releases[1].dependencies.map(\.package), ["a", "z"])
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let json = try encoder.encode(snapshot)
        XCTAssertEqual(json, try encoder.encode(Catalog(releases: all.reversed()).inventory()))
        let copy = try JSONDecoder().decode(Catalog.self, from: json)
        for name in ["paper.cls", "size.clo", "z.sty", "./paper.cls", "missing.tex"] {
            XCTAssertEqual(try copy.lookup(name).candidates, try catalog.lookup(name).candidates)
        }
        XCTAssertTrue(try copy.lookup("paper.cls").ambiguous)
        XCTAssertTrue(try Catalog(releases: []).inventory().releases.isEmpty)
    }

    func testInventoryDescribesTheWholeBundleBeforeOpeningAFile() throws {
        let catalog = try Catalog.standard()
        let classes = try XCTUnwrap(catalog.inventory().releases.first { $0.id.package == "latex-classes" })
        XCTAssertEqual(classes.id.origin, .bundled)
        XCTAssertEqual(classes.files.map(\.path), ["article.cls", "size10.clo", "size11.clo", "size12.clo"])
        for file in classes.files {
            let provider = try XCTUnwrap(catalog.lookup(file.path).candidates.first { $0.id == classes.id })
            XCTAssertEqual(file.sha256, provider.fileSHA256)
            XCTAssertEqual(classes.dependencies, provider.dependencies)
        }
    }

    func testArticleAndSizeBelongToOneCheckedRelease() throws {
        let catalog = try Catalog.standard()
        let article = try catalog.lookup("article.cls")
        let item = try XCTUnwrap(article.candidates.first)
        XCTAssertEqual(item.id.version, "2024-06-29-v1.4n")
        XCTAssertEqual(item.fileSHA256, "44171ebeb4bbfd734a0fff29351073a0b51ed7407cd09dbd7a4530c669d3f833")
        XCTAssertEqual(item.id.origin, .bundled)
        for n in [10, 11, 12] {
            let files = try catalog.lookup("size\(n).clo").candidates
            XCTAssertEqual(files.map(\.id), [item.id])
            XCTAssertEqual(files.first?.manifestSHA256, item.manifestSHA256)
            XCTAssertNotEqual(files.first?.fileSHA256, item.fileSHA256)
        }
        XCTAssertTrue(try catalog.lookup("unknown.sty").candidates.isEmpty)
    }

    func testSupplementKeepsStandardMembershipWithoutReplacingItsSource() throws {
        let standard = try Catalog.standard()
        let builtIn = try XCTUnwrap(standard.lookup("article.cls").candidates.first)
        let old = Catalog.Release(
            id: .init(package: builtIn.id.package, version: "older", origin: .installed, location: "cache"),
            files: [.init(path: "article.cls", sha256: a)])
        let user = Catalog.Release(
            id: .init(package: builtIn.id.package, version: "user", origin: .user, location: "manual"),
            files: [.init(path: "article.cls", sha256: b)])
        let combined = try Catalog.standard(adding: [old, user])
        let entries = try combined.lookup("article.cls").candidates
        XCTAssertEqual(entries.map(\.id), [user.id, builtIn.id, old.id])
        XCTAssertEqual(entries[1], builtIn)
        XCTAssertEqual(try combined.lookup("size10.clo").candidates, try standard.lookup("size10.clo").candidates)
        XCTAssertTrue(try combined.lookup("./article.cls").candidates.isEmpty)
        XCTAssertThrowsError(try Catalog.standard(adding: [release("other")]))
        XCTAssertThrowsError(try Catalog.standard(adding: [old, old]))
        let editions = (1...513).map { release(String($0), origin: .installed) }
        let full = try Catalog.standard(adding: Array(editions.prefix(511)))
        XCTAssertEqual(try full.lookup("paper.cls").candidates.count, 511)
        XCTAssertThrowsError(try Catalog.standard(adding: Array(editions.prefix(512))))
        XCTAssertThrowsError(try Catalog.standard(adding: editions))
        let many = (1...8189).map { Catalog.File(path: "file\($0).sty", sha256: a) }
        let allowed = release("max", origin: .installed, files: Array(many.prefix(8188)))
        XCTAssertEqual(try Catalog.standard(adding: [allowed]).lookup("file8188.sty").candidates.first?.id, allowed.id)
        XCTAssertThrowsError(try Catalog.standard(adding: [release("many", origin: .installed, files: many)]))
    }

    func testPlanMatchesBoundReleasesWithoutOpeningDeclaredDependencies() throws {
        let empty = Data()
        let root = release("1", package: "main", origin: .installed,
                           files: [.init(path: "start.sty", sha256: DisplayCatalogDigest.sha256(empty))],
                           dependencies: [.init(package: "helper", version: "2"),
                                          .init(package: "shared", version: "3")])
        let helper = release("2", package: "helper", origin: .installed,
                             dependencies: [.init(package: "shared", version: "3")])
        let old = release("1", package: "helper", origin: .user)
        let shared = release("3", package: "shared", origin: .installed,
                             dependencies: [.init(package: "main", version: "1")])
        let unused = release("1", package: "unused", origin: .installed)
        let catalog = try Catalog.standard(adding: [old, helper, root, shared, unused])
        let plan = try catalog.requiredReleases(for: [root.id])
        XCTAssertEqual(plan.map(\.id), [helper.id, root.id, shared.id])
        XCTAssertEqual(try catalog.requiredReleases(for: [shared.id, root.id, shared.id]), plan)
        XCTAssertEqual(try catalog.requiredReleases(for: [root.id, helper.id]), plan)
        XCTAssertEqual(try catalog.requiredReleases(for: []), [])
        let job = try TeXPackageResolver(catalog: catalog, preferred: [root.id], project: { _ in nil }) { id, name in
            XCTAssertEqual(id, root.id)
            XCTAssertEqual(name, "start.sty")
            return empty
        }
        _ = try job.read("start.sty")
        XCTAssertEqual(try job.snapshot().releases, plan)

        let missing = try Catalog(releases: [root, old, shared])
        XCTAssertThrowsError(try missing.requiredReleases(for: [root.id])) {
            XCTAssertEqual($0 as? TeXPackageResolutionError, .requiredVersion("helper", "2"))
        }
        XCTAssertThrowsError(try missing.requiredReleases(for: [helper.id])) {
            XCTAssertEqual($0 as? TeXPackageResolutionError, .unavailable(helper.id))
        }
        XCTAssertThrowsError(try catalog.requiredReleases(for: [root.id, old.id])) {
            XCTAssertEqual($0 as? TeXPackageResolutionError, .requiredVersion("helper", "2"))
        }
        for ids in [[helper.id, old.id], [old.id, helper.id]] {
            XCTAssertThrowsError(try catalog.requiredReleases(for: ids)) {
                XCTAssertEqual($0 as? TeXPackageResolutionError, .ambiguousVersion("helper"))
            }
        }
        XCTAssertThrowsError(try catalog.requiredReleases(for: Array(repeating: root.id, count: 513)))
    }

    func testPlanningVersionsDoesNotSelectTheOwnerOfASharedFilename() throws {
        let one = release(package: "one")
        let two = release(package: "two")
        let selected = [one.id, two.id]
        let catalog = try Catalog(releases: [two, one])
        XCTAssertEqual(try catalog.requiredReleases(for: selected).map(\.id), selected)
        let job = try TeXPackageResolver(catalog: catalog, preferred: selected,
                                         project: { _ in nil }, distribution: { _, _ in XCTFail(); return nil })
        XCTAssertThrowsError(try job.read("paper.cls")) {
            XCTAssertEqual($0 as? TeXPackageResolutionError, .ambiguousPackage("paper.cls"))
        }
    }

    func testPlanRequiresExplicitLocationForEqualPriorityEditions() throws {
        let main = release("1", package: "main", origin: .installed,
                           dependencies: [.init(package: "shared", version: "1")])
        let a = release("1", package: "shared", origin: .installed)
        let b = Catalog.Release(
            id: .init(package: "shared", version: "1", origin: .installed, location: "second"),
            files: a.files)
        let pool = try Catalog(releases: [b, main, a])
        XCTAssertThrowsError(try pool.requiredReleases(for: [main.id])) {
            XCTAssertEqual($0 as? TeXPackageResolutionError, .ambiguousVersion("shared"))
        }
        XCTAssertEqual(try pool.requiredReleases(for: [main.id, b.id]).map(\.id), [main.id, b.id])
    }

    func testExplicitLocalScopeAndSubdirectoriesNeverFallBackToBasename() throws {
        let catalog = try Catalog.standard()
        let local = try catalog.lookup("././article.cls")
        XCTAssertEqual(local.path, "article.cls")
        XCTAssertTrue(local.projectOnly)
        XCTAssertTrue(local.candidates.isEmpty)
        XCTAssertTrue(try catalog.lookup("other/article.cls").candidates.isEmpty)
        XCTAssertTrue(try catalog.lookup("Article.cls").candidates.isEmpty)
        for bad in ["", ".", "/article.cls", "../article.cls", "x/../x", "a\0b"] {
            XCTAssertThrowsError(try catalog.lookup(bad))
        }
    }

    func testLookupListsAlternativesWithoutSelectingNewestOrMixingOwners() throws {
        let bundled = release(), cached = release("2", origin: .installed)
        let other = release("2", package: "other", origin: .user)
        let list = try Catalog(releases: [cached, other, bundled])
        let found = try list.lookup("paper.cls")
        XCTAssertEqual(found.candidates.map(\.id), [other.id, bundled.id, cached.id])
        XCTAssertTrue(found.ambiguous)
        XCTAssertFalse(try Catalog(releases: [cached, bundled]).lookup("paper.cls").ambiguous)
    }

    func testPackageIdentityTracksAllFilesAndDeclaredDependencies() throws {
        let deps = [Catalog.Dependency(package: "base", version: "2024"),
                    Catalog.Dependency(package: "graphics", version: "2")]
        let normal = release(dependencies: deps)
        let reordered = release(files: normal.files.reversed(), dependencies: deps.reversed())
        let modified = release(files: [.init(path: "paper.cls", sha256: a),
                                      .init(path: "size.clo", sha256: a)], dependencies: deps)
        func candidate(_ release: Catalog.Release) throws -> Catalog.Candidate {
            try XCTUnwrap(Catalog(releases: [release]).lookup("paper.cls").candidates.first)
        }
        let first = try candidate(normal)
        XCTAssertEqual(first, try candidate(reordered))
        XCTAssertEqual(first.dependencies, deps)
        XCTAssertNotEqual(first.manifestSHA256, try candidate(modified).manifestSHA256)
        XCTAssertNotEqual(first.manifestSHA256, try candidate(release()).manifestSHA256)
        XCTAssertEqual(first.fileSHA256, try candidate(modified).fileSHA256)
    }

    func testProjectMembersRoundTripWithoutBecomingProviders() throws {
        let base = release()
        func edition(_ names: [String]) -> Catalog.Release {
            .init(id: base.id, files: base.files, projectMembers: names)
        }
        let names = ["cover.cls", "front.sty"]
        let catalog = try Catalog(releases: [edition(Array(names.reversed()))])
        let packed = try catalog.inventory()
        XCTAssertEqual(packed.formatVersion, 2)
        XCTAssertEqual(packed.releases.first?.projectMembers, names)
        let bytes = try JSONEncoder().encode(packed)
        let copy = try JSONDecoder().decode(Catalog.self, from: bytes)
        XCTAssertEqual(try copy.projectOwners(for: "front.sty"), [base.id])
        XCTAssertEqual(try copy.projectOwners(for: "paper.cls"), [base.id])
        for name in ["./front.sty", "part/front.sty", "Front.sty", "unknown.sty"] {
            XCTAssertEqual(try copy.projectOwners(for: name), [])
        }
        XCTAssertTrue(try copy.lookup("front.sty").candidates.isEmpty)
        let digest = try XCTUnwrap(copy.lookup("paper.cls").candidates.first?.manifestSHA256)
        for members in [names, Array(names.reversed())] {
            let same = try Catalog(releases: [edition(members)])
            XCTAssertEqual(try same.lookup("paper.cls").candidates.first?.manifestSHA256, digest)
        }
        for members in [[], ["cover.cls"], ["cover.cls", "other.sty"]] {
            let other = try Catalog(releases: [edition(members)])
            XCTAssertNotEqual(try other.lookup("paper.cls").candidates.first?.manifestSHA256, digest)
        }
        var raw = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        for version in [0, 1, 3] {
            raw["formatVersion"] = version
            XCTAssertThrowsError(try JSONDecoder().decode(Catalog.self, from: JSONSerialization.data(withJSONObject: raw)))
        }
        let releases = try XCTUnwrap(raw["releases"] as? [[String: Any]])
        for invalid: Any in [NSNull(), [String](), ["path/to"], ["other", "other"], ["paper.cls"]] {
            var modified = releases
            modified[0]["projectMembers"] = invalid
            let data = try JSONSerialization.data(withJSONObject: ["formatVersion": 2, "releases": modified])
            XCTAssertThrowsError(try JSONDecoder().decode(Catalog.self, from: data))
        }
        let limit = (0..<8190).map { "member\($0)" }
        XCTAssertNoThrow(try Catalog(releases: [edition(limit)]))
        XCTAssertThrowsError(try Catalog(releases: [edition(limit), release("2")]))
        XCTAssertThrowsError(try Catalog(releases: [edition(limit + ["extra"])]))
        let old = try JSONEncoder().encode(Catalog(releases: [base]).inventory())
        XCTAssertFalse(String(decoding: old, as: UTF8.self).contains("projectMembers"))
    }

    func testCatalogFormatAndSizeLimits() throws {
        func decode(_ version: Int, _ releases: [Catalog.Release]) throws -> Catalog {
            let data = try JSONEncoder().encode(releases)
            let envelope = "{\"formatVersion\":\(version),\"releases\":" + String(decoding: data, as: UTF8.self) + "}"
            return try JSONDecoder().decode(Catalog.self, from: Data(envelope.utf8))
        }
        XCTAssertEqual(try decode(1, [release()]).lookup("paper.cls").candidates.count, 1)
        XCTAssertThrowsError(try decode(2, []))
        XCTAssertThrowsError(try decode(1, (1...513).map { release(String($0)) }))
        let deps = (1...65).map { Catalog.Dependency(package: "part\($0)", version: "1") }
        XCTAssertThrowsError(try decode(1, [release(dependencies: deps)]))
        let files = (1...8193).map { Catalog.File(path: "part\($0).tex", sha256: a) }
        XCTAssertThrowsError(try decode(1, [release(files: files)]))
        XCTAssertThrowsError(try decode(1, [release(files: Array(files.prefix(4096))),
                                           release("2", files: Array(files.dropFirst(4096)))]))
    }

    func testRejectInvalidReleasesAndDuplicateNamesBeforeLookup() throws {
        let one = release()
        XCTAssertThrowsError(try Catalog(releases: [one, one]))
        for other in [
            release(""), release(package: ".."), release(package: "dir/n"), release(files: []),
            release(files: [.init(path: "x.tex", sha256: "bad")]),
            release(files: [.init(path: "./a.tex", sha256: a)]),
            release(files: [.init(path: "a/b.tex", sha256: a)]),
            release(files: [.init(path: "x.tex", sha256: a), .init(path: "x.tex", sha256: b)]),
            release(dependencies: [.init(package: "classes", version: "1")]),
            release(dependencies: [.init(package: "a", version: "1"), .init(package: "a", version: "2")])
        ] {
            XCTAssertThrowsError(try Catalog(releases: [other]), String(describing: other.id))
        }
    }
}
