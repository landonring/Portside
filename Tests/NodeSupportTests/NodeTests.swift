import XCTest
@testable import NodeSupport

final class SemanticVersionTests: XCTestCase {
    func testParsesFullAndPartialVersions() {
        XCTAssertEqual(SemanticVersion("v22.12.0"), SemanticVersion(major: 22, minor: 12, patch: 0))
        XCTAssertEqual(SemanticVersion("22.12"), SemanticVersion(major: 22, minor: 12, patch: 0))
        XCTAssertEqual(SemanticVersion("22"), SemanticVersion(major: 22, minor: 0, patch: 0))
        XCTAssertEqual(SemanticVersion("22.12.0+sha.1"), SemanticVersion(major: 22, minor: 12, patch: 0))
        XCTAssertNil(SemanticVersion("node"))
        XCTAssertNil(SemanticVersion("22.12.0.1"))
        XCTAssertNil(SemanticVersion("22.-1.0"))
    }

    func testOrdersNumericallyNotLexically() {
        XCTAssertLessThan(SemanticVersion("9.9.9")!, SemanticVersion("20.0.0")!)
        XCTAssertLessThan(SemanticVersion("20.9.0")!, SemanticVersion("20.12.0")!)
        XCTAssertLessThan(SemanticVersion("24.11.0")!, SemanticVersion("25.0.0")!)
        XCTAssertLessThan(SemanticVersion("1.0.0-rc.1")!, SemanticVersion("1.0.0")!)
    }
}

final class VersionRangeTests: XCTestCase {
    private func satisfies(_ range: String, _ version: String) -> Bool {
        guard let range = VersionRange(range), let version = SemanticVersion(version) else {
            XCTFail("could not parse \(range) or \(version)")
            return false
        }
        return range.contains(version)
    }

    func testCommonRanges() {
        XCTAssertFalse(satisfies(">=20.12", "20.9.0"))
        XCTAssertTrue(satisfies(">=20.12", "20.12.0"))
        XCTAssertTrue(satisfies(">=20.12", "24.11.0"))
        XCTAssertTrue(satisfies(">= 20.12", "20.12.1"))

        XCTAssertTrue(satisfies("^20.11.0", "20.11.5"))
        XCTAssertFalse(satisfies("^20.11.0", "21.0.0"))
        XCTAssertTrue(satisfies("^0.2.3", "0.2.9"))
        XCTAssertFalse(satisfies("^0.2.3", "0.3.0"))
        XCTAssertTrue(satisfies("^0.0.3", "0.0.3"))
        XCTAssertFalse(satisfies("^0.0.3", "0.0.4"))

        XCTAssertTrue(satisfies("~18.17.0", "18.17.9"))
        XCTAssertFalse(satisfies("~18.17.0", "18.18.0"))

        XCTAssertTrue(satisfies("22", "22.20.0"))
        XCTAssertFalse(satisfies("22", "24.0.0"))
        XCTAssertTrue(satisfies("20.x", "20.9.0"))
        XCTAssertFalse(satisfies("20.x", "21.0.0"))

        XCTAssertTrue(satisfies("20.12.0 - 22.0.0", "21.5.0"))
        XCTAssertFalse(satisfies("20.12.0 - 22.0.0", "22.0.1"))

        XCTAssertTrue(satisfies(">=20 <21 || >=22", "20.5.0"))
        XCTAssertTrue(satisfies(">=20 <21 || >=22", "22.1.0"))
        XCTAssertFalse(satisfies(">=20 <21 || >=22", "21.0.0"))

        XCTAssertTrue(satisfies("*", "0.1.0"))
    }

    func testRejectsWhatItCannotUnderstand() {
        XCTAssertNil(VersionRange("20.19+"))
        XCTAssertNil(VersionRange("workspace:*"))
        XCTAssertNil(VersionRange(">=latest"))
        XCTAssertNil(VersionRange(""))
    }
}

final class NodeRequirementTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("portside-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func write(_ name: String, _ contents: String) throws {
        try contents.data(using: .utf8)!.write(to: directory.appendingPathComponent(name))
    }

    func testNVMRCWins() throws {
        try write(".nvmrc", "v20.12.0\n")
        try write("package.json", #"{"engines":{"node":">=22"}}"#)

        let requirement = try XCTUnwrap(NodeRequirement.detect(in: directory.path))
        XCTAssertEqual(requirement.source, .nvmrc)
        XCTAssertTrue(requirement.range.contains(SemanticVersion("20.12.0")!))
        XCTAssertFalse(requirement.range.contains(SemanticVersion("20.11.0")!))
    }

    func testEnginesIsUsedWhenNoPinFile() throws {
        try write("package.json", #"{"engines":{"node":">=20.12"}}"#)

        let requirement = try XCTUnwrap(NodeRequirement.detect(in: directory.path))
        XCTAssertEqual(requirement.source, .engines)
        XCTAssertTrue(requirement.range.contains(SemanticVersion("22.1.0")!))
        XCTAssertFalse(requirement.range.contains(SemanticVersion("20.9.0")!))
        XCTAssertEqual(requirement.summary, "Node 20.12 or newer")
    }

    func testVoltaPinBeatsEngines() throws {
        try write(
            "package.json",
            #"{"engines":{"node":">=18"},"volta":{"node":"20.9.0"}}"#
        )

        let requirement = try XCTUnwrap(NodeRequirement.detect(in: directory.path))
        XCTAssertEqual(requirement.source, .volta)
        XCTAssertTrue(requirement.range.contains(SemanticVersion("20.9.0")!))
        XCTAssertFalse(requirement.range.contains(SemanticVersion("20.9.1")!))
    }

    func testLTSTokenAndSystem() throws {
        try write(".nvmrc", "lts/*")
        let lts = try XCTUnwrap(NodeRequirement.detect(in: directory.path))
        XCTAssertTrue(lts.range.isUnbounded)

        try write(".nvmrc", "lts/iron")
        let iron = try XCTUnwrap(NodeRequirement.detect(in: directory.path))
        XCTAssertTrue(iron.range.contains(SemanticVersion("20.19.0")!))
        XCTAssertFalse(iron.range.contains(SemanticVersion("24.11.0")!))

        try write(".nvmrc", "system")
        XCTAssertNil(NodeRequirement.detect(in: directory.path))
    }

    func testRuntimeFailureMessages() {
        let vite = """
        You are using Node.js 20.9.0. Vite requires Node.js version 20.19+ or 22.12+. Please upgrade your Node.js version.
        """
        let viteRequirement = NodeRequirement.inferred(fromLog: vite)
        XCTAssertEqual(viteRequirement?.raw, ">=20.19.0")
        XCTAssertFalse(viteRequirement!.range.contains(SemanticVersion("20.9.0")!))
        XCTAssertTrue(viteRequirement!.range.contains(SemanticVersion("24.11.0")!))

        let next = "You are using Node.js 18.17.0. For Next.js, Node.js version >= v20.9.0 is required."
        XCTAssertEqual(NodeRequirement.inferred(fromLog: next)?.raw, ">=20.9.0")

        let styleText = "SyntaxError: The requested module 'node:util' does not provide an export named 'styleText'"
        XCTAssertEqual(NodeRequirement.inferred(fromLog: styleText)?.raw, ">=20.12.0")

        let engine = """
        npm WARN EBADENGINE Unsupported engine {
        npm WARN EBADENGINE   package: 'vite@7.0.0',
        npm WARN EBADENGINE   required: { node: '^20.19.0 || >=22.12.0' },
        npm WARN EBADENGINE   current: { node: 'v20.9.0', npm: '10.1.0' }
        """
        let engineRequirement = NodeRequirement.inferred(fromLog: engine)
        XCTAssertEqual(engineRequirement?.raw, "^20.19.0 || >=22.12.0")
        XCTAssertFalse(engineRequirement!.range.contains(SemanticVersion("20.9.0")!))

        XCTAssertNil(NodeRequirement.inferred(fromLog: "Error: EADDRINUSE: address already in use"))
        XCTAssertNil(NodeRequirement.inferred(fromLog: ""))
    }
}

final class NodeCatalogTests: XCTestCase {
    private func release(_ version: String, lts: String?, arm: Bool = true) -> NodeCatalog.Release {
        var files = ["headers", "src", "osx-x64-tar"]
        if arm { files.append("osx-arm64-tar") }
        return NodeCatalog.Release(version: SemanticVersion(version)!, lts: lts, files: files)
    }

    func testPrefersNewestLTS() throws {
        let releases = [
            release("20.19.0", lts: "Iron"),
            release("22.20.0", lts: "Jod"),
            release("24.11.0", lts: "Krypton"),
            release("25.2.0", lts: nil)
        ]
        let range = try XCTUnwrap(VersionRange(">=20.12"))

        XCTAssertEqual(NodeCatalog.choose(from: releases, matching: range, architecture: "arm64")?.version.description, "24.11.0")
        XCTAssertEqual(NodeCatalog.choose(from: releases, matching: range, architecture: "x64")?.version.description, "24.11.0")
    }

    func testFallsBackToCurrentAndRespectsArchitecture() throws {
        let releases = [
            release("25.2.0", lts: nil),
            release("26.0.0", lts: nil, arm: false)
        ]
        XCTAssertEqual(
            NodeCatalog.choose(from: releases, matching: VersionRange.any, architecture: "arm64")?.version.description,
            "25.2.0"
        )
        let tooNew = try XCTUnwrap(VersionRange(">=26"))
        XCTAssertNil(NodeCatalog.choose(from: releases, matching: tooNew, architecture: "arm64"))
    }

    func testPinnedVersionOnly() throws {
        let releases = [release("20.19.0", lts: "Iron"), release("22.20.0", lts: "Jod")]
        let range = try XCTUnwrap(VersionRange("20.19.0"))
        XCTAssertEqual(
            NodeCatalog.choose(from: releases, matching: range, architecture: "arm64")?.version.description,
            "20.19.0"
        )
    }
}

final class NodeResolverTests: XCTestCase {
    private func runtime(_ version: String) -> NodeRuntime {
        NodeRuntime(
            version: SemanticVersion(version)!,
            directory: URL(fileURLWithPath: "/tmp/node/v\(version)")
        )
    }

    private func choose(
        _ requirement: String?,
        requiresNode: Bool = false,
        assigned: NodeRuntime? = nil,
        installed: [NodeRuntime] = [],
        system: String? = nil
    ) -> NodeResolver.Choice {
        NodeResolver.choose(
            requirement: requirement.flatMap(VersionRange.init),
            requiresNode: requiresNode,
            assigned: assigned,
            installed: installed,
            system: system.flatMap(SemanticVersion.init)
        )
    }

    func testDeclaredRequirementPrefersAssignmentThenManagedThenSystem() {
        let assigned = runtime("22.20.0")
        let managed = runtime("24.11.0")

        XCTAssertEqual(choose(">=20.12", assigned: assigned, installed: [managed], system: "20.9.0"), .runtime(assigned))
        XCTAssertEqual(choose(">=20.12", installed: [managed], system: "20.9.0"), .runtime(managed))
        XCTAssertEqual(choose(">=20.12", installed: [managed], system: "22.0.0"), .runtime(managed))
        XCTAssertEqual(choose(">=20.12", installed: [], system: "22.0.0"), .system)
        XCTAssertEqual(choose(">=26", installed: [managed], system: "20.9.0"), .install)
    }

    func testRuntimesThatDoNotSatisfyAreIgnored() {
        XCTAssertEqual(choose("22", installed: [runtime("24.11.0")], system: "20.9.0"), .install)
        XCTAssertEqual(choose("22", installed: [runtime("24.11.0")], system: "22.1.0"), .system)
    }

    func testNoRequirementUsesOnlyADeliberateAssignment() {
        let assigned = runtime("22.20.0")
        XCTAssertEqual(choose(nil, assigned: assigned, installed: [runtime("24.11.0")], system: "20.9.0"), .runtime(assigned))
        XCTAssertEqual(choose(nil, installed: [runtime("24.11.0")], system: "20.9.0"), .system)
    }

    func testNoNodeAtAllAsksForOne() {
        XCTAssertEqual(choose(nil, requiresNode: true, system: nil), .install)
        XCTAssertEqual(
            choose(nil, requiresNode: true, installed: [runtime("24.11.0")], system: nil),
            .runtime(runtime("24.11.0"))
        )
        // A command that does not need Node (bun, for example) is left alone.
        XCTAssertEqual(choose(nil, requiresNode: false, system: nil), .system)
    }
}

final class NodeShellTests: XCTestCase {
    func testPathPrefixQuotesSpaces() {
        let command = NodeShell.command(
            "npm run dev",
            binDirectory: "/Users/test/Library/Application Support/Portside/node/v24.11.0/bin"
        )
        XCTAssertEqual(
            command,
            "export PATH='/Users/test/Library/Application Support/Portside/node/v24.11.0/bin':\"$PATH\"; npm run dev"
        )
    }

    func testNoRuntimeLeavesCommandAlone() {
        XCTAssertEqual(NodeShell.command("npm run dev", binDirectory: nil), "npm run dev")
    }
}
