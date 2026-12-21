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
