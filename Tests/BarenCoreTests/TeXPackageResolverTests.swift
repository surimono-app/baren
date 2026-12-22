import Foundation
import XCTest
@testable import BarenCore

final class TeXPackageResolverTests: XCTestCase {
    typealias Catalog = TeXPackageCatalog
    typealias Resolver = TeXPackageResolver
    typealias Failure = TeXPackageResolutionError

    private func release(_ version: String = "1", _ origin: Catalog.Origin = .bundled,
                         package: String = "classes", files: [String] = ["article.cls", "size10.clo"],
                         dependencies: [Catalog.Dependency] = []) -> Catalog.Release {
        let id = Catalog.ID(package: package, version: version, origin: origin, location: origin.rawValue)
        let records = files.map { Catalog.File(path: $0, sha256: DisplayCatalogDigest.sha256(bytes(id, $0))) }
        return Catalog.Release(id: id, files: records, dependencies: dependencies)
    }

    private func bytes(_ id: Catalog.ID, _ path: String) -> Data {
        Data((id.package + id.version + id.location + "/" + path).utf8)
    }

    private func checkFailure<T>(_ expected: Failure, _ f: @autoclosure () throws -> T,
                                 file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try f(), file: file, line: line) { error in
            XCTAssertEqual(error as? Failure, expected, file: file, line: line)
        }
    }

    func testExpandedBundlePreservesOldIdentityAndKeepsClassFilesTogether() throws {
        let file = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Tools/tex-package-catalog.json")
        let catalog = try JSONDecoder().decode(Catalog.self, from: Data(contentsOf: file))
        let old = try Catalog.standard()
        let original = try XCTUnwrap(old.lookup("article.cls").candidates.first)
        let expanded = try XCTUnwrap(catalog.lookup("article.cls").candidates.first)
        XCTAssertEqual(expanded.id.package, original.id.package)
        XCTAssertNotEqual(expanded.id, original.id)
        XCTAssertNotEqual(expanded.manifestSHA256, original.manifestSHA256)
        for path in ["article.cls", "size10.clo", "size11.clo", "size12.clo"] {
            let item = try XCTUnwrap(catalog.lookup(path).candidates.first)
            XCTAssertEqual(item.id, expanded.id)
            XCTAssertEqual(item.fileSHA256, try old.lookup(path).candidates.first?.fileSHA256)
        }
        for path in ["book.cls", "bk12.clo", "report.cls", "letter.cls", "fleqn.clo"] {
            XCTAssertEqual(try catalog.lookup(path).candidates.map(\.id), [expanded.id])
        }
        let math = try XCTUnwrap(catalog.lookup("amsmath.sty").candidates.first)
        XCTAssertEqual(math.id.package, "amsmath")
        XCTAssertEqual(try catalog.lookup("amsgen.sty").candidates.map(\.id), [math.id])

        let both = try Catalog(releases: old.inventory().releases + catalog.inventory().releases)
        let ambiguous = try Resolver(catalog: both, project: { _ in nil }, distribution: bytes)
        checkFailure(.ambiguousVersion("latex-classes"), try ambiguous.read("article.cls"))
        let prior = try Resolver(catalog: both, preferred: [original.id], project: { _ in nil }, distribution: bytes)
        checkFailure(.sourceConflict("report.cls", "latex-classes"), try prior.read("report.cls"))
        let project = try Resolver(catalog: catalog, project: { $0 == "report.cls" ? Data() : nil },
                                   distribution: bytes)
        XCTAssertNotNil(try project.read("report.cls"))
        checkFailure(.sourceConflict("size10.clo", "latex-classes"), try project.read("size10.clo"))
    }

    func testAcademicDependenciesRespectAnExplicitFullPackage() throws {
        // Use the shipped metadata graph, replacing only content hashes with those of the
        // test provider. The archive-backed CLI tests cover the actual class contents.
        struct Index: Decodable { let releases: [Catalog.Release] }
        let tools = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Tools")
        let tiers = ["graphics", "essentials", "publications", "bibliography", "documents", "classes", "academic"]
        var packages = [String: Catalog.Release]()
        for name in ["tex-package-catalog.json"] + tiers.map({ "texlive-\($0)-2024.json" }) {
            let data = try Data(contentsOf: tools.appendingPathComponent(name))
            for r in try JSONDecoder().decode(Index.self, from: data).releases {
                let files = r.files.map { Catalog.File(path: $0.path, sha256: DisplayCatalogDigest.sha256(bytes(r.id, $0.path))) }
                packages[r.id.package] = Catalog.Release(id: r.id, files: files, dependencies: r.dependencies,
                                                          projectMembers: r.projectMembers)
            }
        }
        let subset = try Catalog(releases: Array(packages.values))
        XCTAssertTrue(try subset.lookup("hyperref.sty").candidates.isEmpty)
        for (first, second) in [("hyperref.sty", "nameref.sty"), ("nameref.sty", "hyperref.sty")] {
            let mixed = try Resolver(catalog: subset, project: { $0 == "hyperref.sty" ? Data() : nil },
                                     distribution: bytes)
            XCTAssertNotNil(try mixed.read(first))
            checkFailure(.sourceConflict(second, "hyperref"), try mixed.read(second))
        }
        let partial = try XCTUnwrap(packages["hyperref"])
        let full = release("7.01l", .installed, package: "hyperref", files: ["nameref.sty", "hyperref.sty"],
                           dependencies: partial.dependencies)
        let installed = release("2.5l", .installed, package: "etoolbox", files: ["etoolbox.sty", "etoolbox.def"])
        let bundled = try XCTUnwrap(packages["etoolbox"])
        let memoir = try XCTUnwrap(packages["memoir"])
        let catalog = try Catalog(releases: Array(packages.values) + [full, installed])
        let defaults = try Resolver(catalog: catalog, project: { _ in nil }, distribution: bytes)
        XCTAssertEqual(try defaults.read("memoir.cls")?.provider, memoir.id)
        XCTAssertEqual(try defaults.read("nameref.sty")?.provider, partial.id)
        checkFailure(.sourceConflict("hyperref.sty", "hyperref"), try defaults.read("hyperref.sty"))

        for toolbox in [bundled, installed] {
            for name in ["memoir", "elsarticle", "llncs"] {
                let document = try XCTUnwrap(packages[name])
                let choices = [full.id, toolbox.id]
                let plan = try catalog.requiredReleases(for: [document.id] + choices)
                XCTAssertTrue(plan.contains { $0.id == packages["refcount"]?.id })
                XCTAssertEqual(plan.filter { $0.id.package == "hyperref" }.map(\.id), [full.id])
                XCTAssertEqual(plan.filter { $0.id.package == "etoolbox" }.map(\.id), [toolbox.id])
                let job = try Resolver(catalog: catalog, preferred: choices, project: { _ in nil }, distribution: bytes)
                XCTAssertEqual(try job.read(name + ".cls")?.provider, document.id)
                for path in ["nameref.sty", "hyperref.sty"] {
                    XCTAssertEqual(try job.read(path)?.provider, full.id)
                }
                XCTAssertEqual(try job.read("etoolbox.sty")?.provider, toolbox.id)
            }
        }
    }

    func testPartialOwnerAndSeparateSupplierRequireAnExplicitChoice() throws {
        let base = release(files: ["size10.clo"])
        let partial = Catalog.Release(id: base.id, files: base.files, projectMembers: ["article.cls"])
        let other = release(package: "other", files: ["article.cls"])
        let catalog = try Catalog(releases: [other, partial])
        let match = try catalog.lookup("article.cls")
        XCTAssertEqual(match.candidates.map(\.id), [other.id])
        XCTAssertTrue(match.ambiguous)
        XCTAssertFalse(try catalog.lookup("./article.cls").ambiguous)
        let query = try Resolver(catalog: catalog, project: { _ in nil }, distribution: bytes)
        checkFailure(.ambiguousPackage("article.cls"), try query.read("article.cls"))
        let selected = try Resolver(catalog: catalog, preferred: [other.id], project: { _ in nil },
                                    distribution: bytes)
        XCTAssertEqual(try selected.read("article.cls")?.provider, other.id)
        checkFailure(.sourceConflict("article.cls", "classes"), try selected.read("size10.clo"))
    }

    func testProjectOnlyCompanionsRespectOverridesAndLocks() throws {
        let supplied = release(files: ["size10.clo"])
        let partial = Catalog.Release(id: supplied.id, files: supplied.files, projectMembers: ["article.cls"])
        let catalog = try Catalog(releases: [partial])
        var opened = [String]()
        func load(_ id: Catalog.ID, _ path: String) -> Data? {
            opened.append(path)
            return bytes(id, path)
        }
        let absent = try Resolver(catalog: catalog, project: { _ in nil }, distribution: load)
        XCTAssertNil(try absent.read("article.cls"))
        XCTAssertNil(try absent.read("./article.cls"))
        let miss = try absent.snapshot()
        XCTAssertTrue(miss.releases.isEmpty)
        XCTAssertTrue(miss.files.allSatisfy(\.missing))
        XCTAssertTrue(opened.isEmpty)
        let full = release("2", .installed)
        let both = try Catalog(releases: [partial, full])
        let changed = try Resolver(catalog: both, locked: miss, project: { _ in nil }, distribution: load)
        checkFailure(.presenceChanged("article.cls"), try changed.read("article.cls"))
        let local: (String) -> Data? = { $0.hasSuffix("article.cls") ? Data("local".utf8) : nil }
        for name in ["article.cls", "./article.cls", "chapter/article.cls"] {
            let job = try Resolver(catalog: catalog, project: local, distribution: load)
            XCTAssertNotNil(try job.read(name))
            checkFailure(.sourceConflict("size10.clo", "classes"), try job.read("size10.clo"))
            XCTAssertThrowsError(try job.snapshot())
        }
        XCTAssertTrue(opened.isEmpty)
        let authorized = try Resolver(catalog: catalog, projectOverrides: ["article.cls"],
                                      project: local, distribution: load)
        XCTAssertEqual(try authorized.read("article.cls")?.data, local("article.cls"))
        XCTAssertEqual(try authorized.read("size10.clo")?.provider, partial.id)
        let lock = try authorized.snapshot()
        XCTAssertEqual(lock.files.filter(\.isOverride).map(\.path), ["article.cls"])
        let restored = try Resolver(catalog: both, locked: lock, project: local, distribution: load)
        XCTAssertTrue(try restored.revalidate(lock))
        XCTAssertEqual(opened, ["size10.clo", "size10.clo"])
        let missing = try Resolver(catalog: both, locked: lock, project: { _ in nil }, distribution: load)
        checkFailure(.missingProjectFile("article.cls"), try missing.read("article.cls"))
        let old = try Catalog(releases: [supplied])
        checkFailure(.modifiedRelease(partial.id), try Resolver(catalog: old, locked: lock,
                                                                project: local, distribution: load))
        // A new unselected inventory cannot take ownership away from a pinned project.
        let original = try Resolver(catalog: old, project: local, distribution: load)
        XCTAssertNotNil(try original.read("article.cls"))
        XCTAssertNotNil(try original.read("size10.clo"))
        let earlier = try original.snapshot()
        let updated = Catalog.Release(id: full.id, files: supplied.files, projectMembers: ["article.cls"])
        let expanded = try Catalog(releases: [supplied, updated])
        let fixed = try Resolver(catalog: expanded, locked: earlier, project: local, distribution: load)
        XCTAssertTrue(try fixed.revalidate(earlier))
    }

    func testRegularPreferenceAndExplicitLocalScope() throws {
        let bundle = release(), user = release("2", .user), extra = release("3", .installed)
        for (releases, expected) in [([bundle, user, extra], user), ([extra, bundle], bundle), ([extra], extra)] {
            var calls = [String]()
            let session = try Resolver(catalog: Catalog(releases: releases), project: { _ in nil }) { id, path in
                calls.append(path)
                return self.bytes(id, path)
            }
            XCTAssertNil(try session.read("./article.cls"))
            XCTAssertNil(try session.read("article.cls", projectOnly: true))
            XCTAssertNil(try session.read("other/article.cls"))
            XCTAssertNil(try session.read("absent.sty"))
            XCTAssertTrue(calls.isEmpty)
            let a = try XCTUnwrap(session.read("article.cls"))
            XCTAssertEqual(a.provider, expected.id)
            XCTAssertEqual(a.data, bytes(expected.id, "article.cls"))
            XCTAssertTrue(a.distribution)
            XCTAssertNil(try session.read("./article.cls"))
            XCTAssertEqual(try session.read("article.cls")?.provider, expected.id)
            XCTAssertEqual(calls, ["article.cls"])
        }
    }

    func testOrdinaryProjectClassCannotSilentlyMixWithAnotherEditionInEitherOrder() throws {
        let catalog = try Catalog(releases: [release()])
        for localFirst in [true, false] {
            for name in ["article.cls", "./article.cls", "custom/article.cls"] {
                var loaded = [String]()
                let session = try Resolver(catalog: catalog, project: {
                    $0.hasSuffix("article.cls") ? Data("older".utf8) : nil
                }) { id, key in
                    loaded.append(key)
                    return self.bytes(id, key)
                }
                if localFirst {
                    XCTAssertFalse(try XCTUnwrap(session.read(name)).distribution)
                    checkFailure(.sourceConflict("size10.clo", "classes"), try session.read("size10.clo"))
                    XCTAssertTrue(loaded.isEmpty)
                } else {
                    XCTAssertTrue(try XCTUnwrap(session.read("size10.clo")).distribution)
                    checkFailure(.sourceConflict(name.hasPrefix("./") ? "article.cls" : name, "classes"), try session.read(name))
                }
                XCTAssertThrowsError(try session.read("other.tex"))
            }
        }
    }

    func testCompleteProjectWinsAndExplicitOverrideIsScopedToTheNamedFile() throws {
        let catalog = try Catalog(releases: [release()])
        let local = try Resolver(catalog: catalog, project: { Data($0.utf8) }) { _, _ in XCTFail(); return nil }
        XCTAssertFalse(try XCTUnwrap(local.read("article.cls")).distribution)
        XCTAssertFalse(try XCTUnwrap(local.read("size10.clo")).distribution)
        for first in ["article.cls", "size10.clo"] {
            let session = try Resolver(catalog: catalog, projectOverrides: ["article.cls"], project: {
                $0 == "article.cls" ? Data("custom".utf8) : nil
            }, distribution: bytes)
            _ = try session.read(first)
            XCTAssertFalse(try XCTUnwrap(session.read("article.cls")).distribution)
            XCTAssertTrue(try XCTUnwrap(session.read("size10.clo")).distribution)
        }
        let missing = try Resolver(catalog: catalog, projectOverrides: ["article.cls"], project: { _ in nil },
                                   distribution: bytes)
        checkFailure(.missingOverride("article.cls"), try missing.read("article.cls"))
    }

    func testAnUnchosenNewVersionCannotWinOrSupplyAMissingCompanion() throws {
        let one = release("1", .installed), two = release("2", .installed, files: ["article.cls"])
        let catalog = try Catalog(releases: [one, two])
        let ambiguous = try Resolver(catalog: catalog, project: { _ in nil }, distribution: bytes)
        checkFailure(.ambiguousVersion("classes"), try ambiguous.read("article.cls"))
        let pinned = try Resolver(catalog: catalog, preferred: [two.id], project: { _ in nil }, distribution: bytes)
        XCTAssertEqual(try pinned.read("article.cls")?.provider, two.id)
        checkFailure(.sourceConflict("size10.clo", "classes"), try pinned.read("size10.clo"))
        let other = try Resolver(catalog: catalog, preferred: [one.id], project: { _ in nil }, distribution: bytes)
        XCTAssertEqual(try other.read("size10.clo")?.provider, one.id)
        XCTAssertEqual(try other.read("article.cls")?.provider, one.id)
        checkFailure(.unavailable(two.id),
                     try Resolver(catalog: Catalog(releases: [one]), preferred: [two.id],
                                  project: { _ in nil }, distribution: bytes))
    }

    func testConflictAcrossOwnersAndExplicitSelection() throws {
        let a = release(), b = release("1", .installed, package: "other")
        let catalog = try Catalog(releases: [a, b])
        let session = try Resolver(catalog: catalog, project: { _ in nil }, distribution: bytes)
        checkFailure(.ambiguousPackage("article.cls"), try session.read("article.cls"))
        let chosen = try Resolver(catalog: catalog, preferred: [b.id], project: { _ in nil }, distribution: bytes)
        XCTAssertEqual(try chosen.read("article.cls")?.provider, b.id)
    }

    func testOneChosenOwnerCannotSupplyAnotherOwnersCompanionInEitherOrder() throws {
        let classes = release()
        let other = release("2", .installed, package: "other", files: ["size10.clo", "other.sty"])
        let catalog = try Catalog(releases: [classes, other])
        for projectClass in [false, true] {
            for ambiguousFirst in [false, true] {
                let resolver = try Resolver(catalog: catalog, preferred: [other.id], project: {
                    projectClass && $0 == "article.cls" ? Data("local".utf8) : nil
                }, distribution: bytes)
                XCTAssertEqual(try resolver.read("other.sty")?.provider, other.id)
                let (first, second) = ambiguousFirst ? ("size10.clo", "article.cls") : ("article.cls", "size10.clo")
                XCTAssertNotNil(try resolver.read(first))
                checkFailure(.sourceConflict("size10.clo", "classes"), try resolver.read(second))
            }
        }
    }

    func testOverlappingPackageCannotBeIntroducedByATransitiveDependency() throws {
        let classes = release()
        let other = release("2", .installed, package: "other", files: ["size10.clo"],
                            dependencies: [.init(package: "classes", version: "1")])
        let catalog = try Catalog(releases: [classes, other])
        let resolver = try Resolver(catalog: catalog, preferred: [other.id], project: { _ in nil }) { _, _ in
            XCTFail("The conflicting package must not be opened")
            return nil
        }
        checkFailure(.sourceConflict("size10.clo", "classes"), try resolver.read("size10.clo"))
    }

    func testExactDependencyCannotOverrideUserSelectionOrExpandAnOverride() throws {
        let one = release(), two = release("2", .installed)
        let wrapper = release(package: "wrapper", files: ["wrapper.cls"], dependencies: [.init(package: "classes", version: "2")])
        let catalog = try Catalog(releases: [one, two, wrapper])
        let chosen = try Resolver(catalog: catalog, preferred: [one.id], project: { _ in nil }, distribution: bytes)
        checkFailure(.requiredVersion("classes", "2"), try chosen.read("wrapper.cls"))
        let single = try Resolver(catalog: catalog, projectOverrides: ["article.cls"], project: {
            $0 == "wrapper.cls" ? nil : Data($0.utf8)
        }, distribution: bytes)
        XCTAssertEqual(try single.read("wrapper.cls")?.provider, wrapper.id)
        XCTAssertFalse(try XCTUnwrap(single.read("article.cls")).distribution)
        checkFailure(.sourceConflict("size10.clo", "classes"), try single.read("size10.clo"))
    }

    func testResolverAcceptsAllVersionsAtTheLimitUsingAnExactChoice() throws {
        let releases = (1...512).map { release(String($0)) }
        let last = try XCTUnwrap(releases.last)
        let resolver = try Resolver(catalog: Catalog(releases: releases),
                                    preferred: [last.id], project: { _ in nil }, distribution: bytes)
        XCTAssertEqual(try resolver.read("article.cls")?.provider, last.id)
        XCTAssertEqual(try resolver.read("size10.clo")?.provider, last.id)
    }

    func testOverrideStillBindsTheOwnerCompanionsAndDependencyVersion() throws {
        let classes = release()
        let other = release("2", .installed, package: "other", files: ["size10.clo", "other.sty"])
        let catalog = try Catalog(releases: [classes, other])
        for first in ["article.cls", "size10.clo"] {
            var opened = [String]()
            let resolver = try Resolver(catalog: catalog, preferred: [other.id], projectOverrides: ["article.cls"],
                                        project: { $0 == "article.cls" ? Data("custom".utf8) : nil }) { id, key in
                opened.append(key)
                return self.bytes(id, key)
            }
            XCTAssertNotNil(try resolver.read(first))
            let second = first == "article.cls" ? "size10.clo" : "./article.cls"
            checkFailure(.sourceConflict("size10.clo", "classes"), try resolver.read(second))
            XCTAssertEqual(opened, first == "article.cls" ? [] : ["size10.clo"])
        }
        let alternate = release("2", .installed)
        let wrapper = release(package: "outer", files: ["outer.cls"], dependencies: [.init(package: "classes", version: "2")])
        let all = try Catalog(releases: [classes, alternate, wrapper])
        let custom = try Resolver(catalog: all, projectOverrides: ["outer.cls"],
                                  project: { $0 == "outer.cls" ? Data("custom".utf8) : nil }, distribution: bytes)
        XCTAssertFalse(try XCTUnwrap(custom.read("./outer.cls")).distribution)
        XCTAssertEqual(try custom.read("article.cls")?.provider, alternate.id)
    }

    func testDependenciesSelectExactVersionWithoutSpeculativeIOAndHandleCycles() throws {
        let one = release(), two = release("2", .installed, dependencies: [.init(package: "wrapper", version: "1")])
        let outer = release(package: "wrapper", files: ["wrap.sty"], dependencies: [.init(package: "classes", version: "2")])
        let catalog = try Catalog(releases: [one, two, outer])
        var loaded = [String]()
        let session = try Resolver(catalog: catalog, project: { _ in nil }) { id, key in
            loaded.append(key)
            return self.bytes(id, key)
        }
        XCTAssertEqual(try session.read("wrap.sty")?.provider, outer.id)
        XCTAssertEqual(loaded, ["wrap.sty"])
        XCTAssertEqual(try session.read("article.cls")?.provider, two.id)
        let conflict = try Resolver(catalog: catalog, project: { _ in nil }, distribution: bytes)
        XCTAssertEqual(try conflict.read("article.cls")?.provider, one.id)
        checkFailure(.requiredVersion("classes", "2"), try conflict.read("wrap.sty"))
        let absent = try Resolver(catalog: Catalog(releases: [outer]), project: { _ in nil }, distribution: bytes)
        checkFailure(.requiredVersion("classes", "2"), try absent.read("wrap.sty"))
    }

    func testDamagedOrUnavailableFilesNeverBecomeMissesOrRetries() throws {
        let one = release(), fallback = release("2", .installed)
        let catalog = try Catalog(releases: [one, fallback])
        enum Denied: Error { case access }
        let denied = try Resolver(catalog: catalog, project: { _ in throw Denied.access }) { _, _ in XCTFail(); return nil }
        XCTAssertThrowsError(try denied.read("article.cls")) { XCTAssertTrue($0 is Denied) }
        let missing = try Resolver(catalog: catalog, project: { _ in nil }) { id, _ in
            XCTAssertEqual(id, one.id)
            return nil
        }
        checkFailure(.missingFile(one.id, "article.cls"), try missing.read("article.cls"))
        let broken = try Resolver(catalog: catalog, project: { _ in nil }) { _, _ in Data() }
        checkFailure(.modifiedFile(one.id, "article.cls"), try broken.read("article.cls"))
        checkFailure(.modifiedFile(one.id, "article.cls"), try broken.read("./another.sty"))
        let deniedProvider = try Resolver(catalog: catalog, project: { _ in nil }) { _, _ in throw Denied.access }
        XCTAssertThrowsError(try deniedProvider.read("article.cls")) { XCTAssertTrue($0 is Denied) }
    }

    func testActualExistenceProbeHonorsLocalScopeAndPropagatesDamage() throws {
        let catalog = try Catalog(releases: [release()])
        let source = #"\IfFileExists{./article.cls}{\errmessage{local}}{}\IfFileExists{article.cls}{OK}{\errmessage{absent}}\end"#
        for corrupt in [false, true] {
            var opened = [String]()
            let session = try Resolver(catalog: catalog, project: { _ in nil }) { id, path in
                opened.append(path)
                return corrupt ? Data() : self.bytes(id, path)
            }
            let host = try HostInputs(entry: "main.tex", source: .text(source), dependencyLimit: 255, probeLimit: 1024) { path, local in
                try session.read(path, projectOnly: local).map { ($0.data, $0.distribution) }
            }
            let result = Result { try Baren.compileProject(entry: "main.tex", project: .host(host), maxPasses: 5) }
            if corrupt {
                XCTAssertThrowsError(try result.get())
                XCTAssertEqual(host.failure as? Failure, .modifiedFile(self.release().id, "article.cls"))
            } else {
                XCTAssertNoThrow(try result.get())
                XCTAssertNil(host.failure)
            }
            XCTAssertEqual(opened, ["article.cls"])
        }
    }

    func testInvalidChoiceAndChangedProjectCannotFallThroughToBundle() throws {
        let one = release()
        let catalog = try Catalog(releases: [one])
        XCTAssertThrowsError(try Resolver(catalog: catalog, preferred: [one.id, one.id],
                                          project: { _ in nil }, distribution: bytes))
        XCTAssertThrowsError(try Resolver(catalog: catalog, projectOverrides: ["./article.cls"],
                                          project: { _ in nil }, distribution: bytes))
        var visible = false
        let session = try Resolver(catalog: catalog, project: { _ in visible ? Data() : nil },
                                   distribution: bytes)
        XCTAssertNil(try session.read("./article.cls"))
        visible = true
        XCTAssertThrowsError(try session.read("article.cls"))
        let names = try Resolver(catalog: catalog, project: { _ in nil }, distribution: bytes)
        XCTAssertNil(try names.read("./\u{e9}.tex"))
        XCTAssertThrowsError(try names.read("e\u{301}.tex"))
    }

    func testReentrantHostCannotPublishAPartialSelection() throws {
        var resolver: Resolver?
        defer { resolver = nil }
        resolver = try Resolver(catalog: Catalog.standard(), project: { _ in
            _ = try? resolver?.read("article.cls")
            return Data("local".utf8)
        }, distribution: bytes)
        XCTAssertThrowsError(try resolver?.read("article.cls"))
    }

    func testReserveMainFileBeforeLoadingOrRestoringPackages() throws {
        let mib = 1 << 20
        let regular = Data(repeating: 0x20, count: mib)
        let catalog = try Catalog(releases: [])
        let project: (String) -> Data? = { name in name == "one.tex" ? Data([32]) : regular }
        for invalid in [Int.min, -1, mib + 1, Int.max] {
            XCTAssertThrowsError(try Resolver(catalog: catalog, entryByteCount: invalid,
                                              project: { _ in XCTFail(); return nil }, distribution: bytes)) {
                let error = $0 as? BarenError
                XCTAssertEqual(error?.description, invalid < 0 ? "Invalid TeX main input size" : "Input exceeds 1 MiB: main file")
                XCTAssertEqual(error?.requirement, invalid < 0 ? nil : .hostInputLimit)
            }
        }
        let r = try Resolver(catalog: catalog, entryByteCount: mib - 1, project: project, distribution: bytes)
        for i in 0..<7 { XCTAssertNotNil(try r.read("file\(i).tex")) }
        XCTAssertNotNil(try r.read("one.tex"))
        XCTAssertNotNil(try r.read("one.tex"))
        let lock = try r.snapshot()
        let locked = try Resolver(catalog: catalog, locked: lock, entryByteCount: mib,
                                  project: project, distribution: bytes)
        XCTAssertThrowsError(try locked.revalidate(lock)) {
            XCTAssertEqual(($0 as? BarenError)?.description,
                           "Baren project inputs exceed 8 MiB including the main file: one.tex")
        }
        XCTAssertThrowsError(try locked.snapshot())
        XCTAssertThrowsError(try r.read("too-much.tex")) {
            XCTAssertEqual(($0 as? BarenError)?.description, "Baren project inputs exceed 8 MiB including the main file: too-much.tex")
            XCTAssertEqual(($0 as? BarenError)?.requirement, .hostInputLimit)
        }

        let png = Data([137, 80, 78, 71, 13, 10, 26, 10, 0, 0, 0, 13, 73, 72, 68, 82])
            + Data(repeating: 0, count: 17) + Data([0, 0, 0, 0, 73, 69, 78, 68, 174, 66, 96, 130])
        let image = try Resolver(catalog: catalog, entryByteCount: mib,
                                 project: { $0.hasSuffix(".tex") ? regular : png }, distribution: bytes)
        for i in 0..<7 { _ = try image.read("file\(i).tex") }
        XCTAssertNotNil(try image.read("plot.png"))
        XCTAssertThrowsError(try image.read("same.PNG")) {
            XCTAssertEqual(($0 as? BarenError)?.description, "Baren project inputs exceed 8 MiB including the main file: same.PNG")
            XCTAssertEqual(($0 as? BarenError)?.requirement, .hostInputLimit)
        }
    }

    func testPNGAllowanceIsSeparateEvenWithReservedMainInput() throws {
        let mib = 1 << 20
        let header: [UInt8] = [137, 80, 78, 71, 13, 10, 26, 10, 0, 0, 0, 13, 73, 72, 68, 82]
        let end: [UInt8] = [0, 0, 0, 0, 73, 69, 78, 68, 174, 66, 96, 130]
        func envelope(_ count: Int) -> Data {
            Data(header) + Data(repeating: 0, count: count - header.count - end.count) + Data(end)
        }
        for extra in 0...1 {
            let block = envelope(mib)
            let resolver = try Resolver(catalog: Catalog(releases: []), entryByteCount: mib, project: { name in
                if name == "partial.png" { return envelope(mib - 45 + extra) }
                if name == "last.png" { return envelope(45) }
                return block
            }, distribution: bytes)
            for i in 0..<7 { XCTAssertNotNil(try resolver.read("plot\(i).png")) }
            XCTAssertNotNil(try resolver.read("partial.png"))
            if extra == 0 {
                XCTAssertNotNil(try resolver.read("last.png"))
                XCTAssertNotNil(try resolver.read("last.png"))
            } else {
                XCTAssertThrowsError(try resolver.read("last.png")) {
                    XCTAssertEqual(($0 as? BarenError)?.description, "Baren PNG inputs exceed 8 MiB: last.png")
                    XCTAssertEqual(($0 as? BarenError)?.requirement, .hostInputLimit)
                }
                XCTAssertThrowsError(try resolver.snapshot())
            }
        }
    }

    func testDependencyLimitDiagnosticMatchesCompilerForUnrecognizedPNG() throws {
        let mib = 1 << 20
        let regular = Data(repeating: 0, count: mib)
        let r = try Resolver(catalog: Catalog(releases: []), project: { _ in regular }, distribution: bytes)
        for i in 0..<8 { XCTAssertNotNil(try r.read("file\(i).tex")) }
        XCTAssertThrowsError(try r.read("ninth.png")) {
            let expected = "Baren project inputs exceed 8 MiB including the main file: ninth.png"
            XCTAssertEqual(($0 as? BarenError)?.description, expected)
            XCTAssertEqual(($0 as? BarenError)?.requirement, .hostInputLimit)
        }
    }

    func testLimitsApplyToUniqueReadsAndIncludeNegativeProbes() throws {
        let catalog = try Catalog(releases: [])
        let absent = try Resolver(catalog: catalog, project: { _ in nil }, distribution: bytes)
        for i in 0..<1024 { XCTAssertNil(try absent.read("file\(i).tex")) }
        XCTAssertNil(try absent.read("file0.tex"))
        XCTAssertThrowsError(try absent.read("./file0.tex")) { XCTAssertTrue(($0 as? BarenError)?.requirement == .hostInputLimit) }
        let small = try Resolver(catalog: catalog, project: { _ in Data() }, distribution: bytes)
        for i in 0..<255 { XCTAssertNotNil(try small.read("file\(i).tex")) }
        XCTAssertNotNil(try small.read("./file0.tex"))
        XCTAssertThrowsError(try small.read("other.tex")) { XCTAssertTrue(($0 as? BarenError)?.requirement == .hostInputLimit) }
        let one = Data(repeating: 0, count: 1_048_576)
        var png = one
        png.replaceSubrange(0..<16, with: [137, 80, 78, 71, 13, 10, 26, 10, 0, 0, 0, 13, 73, 72, 68, 82])
        png.replaceSubrange((png.count - 12)..<png.count, with: [0, 0, 0, 0, 73, 69, 78, 68, 174, 66, 96, 130])
        let large = try Resolver(catalog: catalog, project: { $0.hasSuffix(".png") ? png : one }, distribution: bytes)
        for i in 0..<8 {
            XCTAssertNotNil(try large.read("file\(i).tex"))
            XCTAssertNotNil(try large.read("file\(i).png"))
        }
        XCTAssertThrowsError(try large.read("file8.tex")) { XCTAssertTrue(($0 as? BarenError)?.requirement == .hostInputLimit) }
        let oversized = try Resolver(catalog: catalog, project: { _ in one + Data([0]) }, distribution: bytes)
        XCTAssertThrowsError(try oversized.read("single.tex")) { XCTAssertTrue(($0 as? BarenError)?.requirement == .hostInputLimit) }
    }

    func testCatalogAtItsLimitsAndMissingInputScope() throws {
        let deps = (1...64).map { Catalog.Dependency(package: "dep\($0)", version: "1") }
        let releases = (1...512).map { n in
            release(String(n), files: (1...16).map { "part\($0).tex" }, dependencies: n == 1 ? deps : [])
        }
        let catalog = try Catalog(releases: releases)
        let full = try catalog.lookup(MissingTeXInput(path: "part1.tex", projectOnly: false))
        XCTAssertEqual(full.candidates.count, 512)
        XCTAssertEqual(full.candidates.first?.dependencies.count, 64)
        XCTAssertTrue(try catalog.lookup(MissingTeXInput(path: "part1.tex", projectOnly: true)).candidates.isEmpty)
    }
}
