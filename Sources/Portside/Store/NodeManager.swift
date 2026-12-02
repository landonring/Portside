import Foundation
import SwiftUI
import NodeSupport

/// Decides which Node a project runs on, and installs one when it has to.
///
/// A project can state its Node version in `.nvmrc`, `.node-version`, or
/// package.json (`volta.node`, `engines.node`). When nothing installed satisfies
/// that, the app offers to download the official build; the runtime then lives
/// in Application Support and is used only for that project, by putting its
/// `bin` first on the command's PATH.
@MainActor
final class NodeManager: ObservableObject {
    struct Prompt: Identifiable {
        enum Trigger: Equatable {
            /// Raised before a start, from a declared requirement.
            case beforeStart
            /// Raised after a failed start, from what Node printed.
            case afterFailure
        }

        /// Either download a release, or use one already installed. Both paths
        /// exist because a satisfying runtime that is not yet attached to this
        /// project should not force a second 50 MB download.
        enum Action: Equatable {
            case install(NodeCatalog.Release)
            case reuse(NodeRuntime)
        }

        let id = UUID()
        let project: RunnableProject
        let requirement: NodeRequirement
        let current: String?
        let action: Action
        let trigger: Trigger

        var release: NodeCatalog.Release? {
            if case .install(let release) = action { return release }
            return nil
        }

        var existing: NodeRuntime? {
            if case .reuse(let runtime) = action { return runtime }
            return nil
        }

        var versionText: String {
            switch action {
            case .install(let release): return "v\(release.version)"
            case .reuse(let runtime): return runtime.displayVersion
            }
        }
    }

    enum Resolution {
        /// Start with this `bin` directory in front of PATH, or the system Node
        /// when nil.
        case use(String?)
        case ask(Prompt)
        case unavailable(String)
    }

    struct Progress: Equatable {
        var headline: String
        var detail: String
        var fraction: Double?
    }

    enum InstallState: Equatable {
        case idle
        case working(Progress)
        case failed(String)

        var isWorking: Bool {
            if case .working = self { return true }
            return false
        }
    }

    @Published private(set) var runtimes: [NodeRuntime] = []
    @Published private(set) var runtimeSizes: [String: Int64] = [:]
    @Published private(set) var systemVersion: String?
    @Published private(set) var installState: InstallState = .idle
    @Published var prompt: Prompt?

    private var catalog: [NodeCatalog.Release]?
    private var catalogTask: Task<[NodeCatalog.Release], Error>?
    private var installTask: Task<Void, Never>?
    private var didLoadSystemNode = false
    /// Auto-prompts the user already answered with "start anyway", so a failing
    /// project does not ask again on every refresh.
    private var declined: Set<String> = []

    init() {
        runtimes = NodeInstaller.installedRuntimes()
        loadSizes(for: runtimes)
    }

    // MARK: - Runtimes

    func refreshRuntimes() {
        let found = NodeInstaller.installedRuntimes()
        let changed = found.map(\.id) != runtimes.map(\.id)
        runtimes = found
        if changed { loadSizes(for: found) }
    }

    private func loadSizes(for runtimes: [NodeRuntime]) {
        guard !runtimes.isEmpty else {
            runtimeSizes = [:]
            return
        }

        Task { [weak self] in
            let sizes = await Task.detached(priority: .utility) { () -> [String: Int64] in
                var result: [String: Int64] = [:]
                for runtime in runtimes {
                    result[runtime.id] = NodeInstaller.size(of: runtime)
                }
                return result
            }.value

            guard let self else { return }
            self.runtimeSizes = sizes
        }
    }

    func runtime(forBinDirectory bin: String) -> NodeRuntime? {
        runtimes.first { $0.binDirectory == bin }
    }

    func remove(_ runtime: NodeRuntime) throws {
        try NodeInstaller.remove(runtime)
        forgetAssignments(to: runtime)
        refreshRuntimes()
    }

    func sizeText(for runtime: NodeRuntime) -> String {
        guard let bytes = runtimeSizes[runtime.id], bytes > 0 else { return "—" }
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    // MARK: - System Node

    func loadSystemNodeIfNeeded() {
        guard !didLoadSystemNode else { return }
        didLoadSystemNode = true
        systemVersion = Self.detectSystemNode()
    }

    nonisolated static func detectSystemNode() -> String? {
        guard let path = ShellEnvironment.locate("node") else { return nil }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = ["--version"]
        process.standardInput = FileHandle.nullDevice

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            return nil
        }

        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        let text = String(decoding: data, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    // MARK: - Assignments

    /// A runtime installed after a failure has to stay attached to the project:
    /// the project never declared a version, so the only record that it needs
    /// this Node is the one the install left behind.
    private enum AssignmentKey {
        static let map = "portside.nodeAssignments"
    }

    private var assignments: [String: String] {
        (UserDefaults.standard.dictionary(forKey: AssignmentKey.map) as? [String: String]) ?? [:]
    }

    private func assign(_ runtime: NodeRuntime, to project: RunnableProject) {
        var map = assignments
        map[project.path] = runtime.id
        UserDefaults.standard.set(map, forKey: AssignmentKey.map)
    }

    private func assignedRuntime(for project: RunnableProject) -> NodeRuntime? {
        guard let version = assignments[project.path] else { return nil }
        return runtimes.first { $0.id == version }
    }

    private func forgetAssignments(to runtime: NodeRuntime) {
        let map = assignments.filter { $0.value != runtime.id }
        UserDefaults.standard.set(map, forKey: AssignmentKey.map)
    }

    // MARK: - Planning a start

    /// Checks the project's Node requirement against what is installed.
    func prepareStart(for project: RunnableProject) async -> Resolution {
        loadSystemNodeIfNeeded()
        // Pick up runtimes installed or removed since this manager was created.
        refreshRuntimes()

        // Only a Node project can have a Node requirement; a `.nvmrc` next to a
        // Go service is not a reason to install anything.
        guard hasManifest(project) else { return .use(nil) }

        let requirement = NodeRequirement.detect(in: project.path)

        switch NodeResolver.choose(
            requirement: requirement?.range,
            requiresNode: commandNeedsNode(project),
            assigned: assignedRuntime(for: project),
            installed: runtimes,
            system: systemVersion.flatMap(SemanticVersion.init)
        ) {
        case .runtime(let runtime):
            return .use(runtime.binDirectory)
        case .system:
            return .use(nil)
        case .install:
            // With no declared version and no Node on the Mac, any current LTS
            // will do; there is nothing to compare against.
            guard let wanted = requirement
                ?? NodeRequirement(raw: "lts", range: .any, source: .missing) else {
                return .use(nil)
            }
            do {
                let target = try await release(for: wanted)
                return .ask(Prompt(
                    project: project,
                    requirement: wanted,
                    current: systemVersion,
                    action: .install(target),
                    trigger: .beforeStart
                ))
            } catch {
                // Never block a start on the network: fall back to what is installed.
                return .unavailable(error.localizedDescription)
            }
        }
    }

    /// Whether the start command itself needs a Node binary. A `bun run dev`
    /// project with no Node installed should not be offered one.
    private func commandNeedsNode(_ project: RunnableProject) -> Bool {
        let tool = project.command.split(separator: " ").first.map(String.init) ?? ""
        return ["npm", "pnpm", "yarn", "npx", "node"].contains(tool)
    }

    /// Offers a new Node after a project failed and its log named a version.
    ///
    /// Returns a line to show when no prompt appears, so an explicit "Install
    /// Node" click never silently does nothing.
    @discardableResult
    func offerRepair(for project: RunnableProject, log: String, force: Bool = false) async -> String? {
        guard prompt == nil, !installState.isWorking else {
            return "Finish the open Node install first."
        }
        guard hasManifest(project) else { return nil }
        guard let requirement = NodeRequirement.inferred(fromLog: log) else {
            return "That log does not name a Node version."
        }

        loadSystemNodeIfNeeded()

        let key = Self.declineKey(project: project, requirement: requirement)
        if declined.contains(key) && !force { return nil }

        // The failed run used the system Node, so an assignment that already
        // satisfies the message cannot help: it was created after the run.
        if let assigned = assignedRuntime(for: project),
           requirement.range.contains(assigned.version) {
            return "\(project.name) already uses Portside \(assigned.displayVersion); the failure is something else."
        }

        switch NodeResolver.choose(
            requirement: requirement.range,
            requiresNode: true,
            assigned: nil,
            installed: runtimes,
            system: systemVersion.flatMap(SemanticVersion.init)
        ) {
        case .system:
            return "This Mac's Node already satisfies \(requirement.summary); the failure is something else."

        case .runtime(let existing):
            // A runtime sitting in Application Support that is not attached to
            // this project is offered as-is; downloading a second copy of the
            // same Node would be nonsense.
            present(Prompt(
                project: project,
                requirement: requirement,
                current: systemVersion,
                action: .reuse(existing),
                trigger: .afterFailure
            ))
            return nil

        case .install:
            guard let target = try? await release(for: requirement) else {
                return "Couldn't find a Node release for \(requirement.summary)."
            }
            present(Prompt(
                project: project,
                requirement: requirement,
                current: systemVersion,
                action: .install(target),
                trigger: .afterFailure
            ))
            return nil
        }
    }

    /// Shows a prompt with a clean install state, so a failure from a previous
    /// project never leaks into a new sheet.
    func present(_ prompt: Prompt) {
        installState = .idle
        self.prompt = prompt
    }

    func decline(_ prompt: Prompt) {
        declined.insert(Self.declineKey(project: prompt.project, requirement: prompt.requirement))
        dismissPrompt()
    }

    /// Attaches an already-installed runtime to a project without downloading.
    func adopt(_ runtime: NodeRuntime, for project: RunnableProject) {
        assign(runtime, to: project)
        declined.removeAll()
        dismissPrompt()
    }

    func dismissPrompt() {
        prompt = nil
        installState = .idle
    }

    private static func declineKey(project: RunnableProject, requirement: NodeRequirement) -> String {
        "\(project.path)|\(requirement.raw)"
    }

    /// One line for the project pane: what it needs and what will run it.
    /// Goes through the same resolver as the start, so the pane cannot promise a
    /// runtime the start will not use.
    func nodeSummary(for project: RunnableProject) -> String? {
        guard hasManifest(project) else { return nil }

        let requirement = NodeRequirement.detect(in: project.path)

        switch NodeResolver.choose(
            requirement: requirement?.range,
            requiresNode: commandNeedsNode(project),
            assigned: assignedRuntime(for: project),
            installed: runtimes,
            system: systemVersion.flatMap(SemanticVersion.init)
        ) {
        case .runtime(let runtime):
            if let requirement {
                return "\(requirement.raw) · Portside \(runtime.displayVersion)"
            }
            return "Portside \(runtime.displayVersion)"

        case .system:
            guard let requirement else { return nil }
            guard let systemVersion else { return "\(requirement.raw) · not installed" }
            return "\(requirement.raw) · system \(systemVersion)"

        case .install:
            guard let requirement else { return "not installed" }
            return "\(requirement.raw) · not installed"
        }
    }

    private func hasManifest(_ project: RunnableProject) -> Bool {
        FileManager.default.fileExists(
            atPath: (project.path as NSString).appendingPathComponent("package.json")
        )
    }

    // MARK: - Catalog

    private func release(for requirement: NodeRequirement) async throws -> NodeCatalog.Release {
        let releases = try await catalogue()
        guard let release = NodeCatalog.choose(from: releases, matching: requirement.range) else {
            throw NodeInstallError.noMatch(requirement.raw)
        }
        return release
    }

    private func catalogue() async throws -> [NodeCatalog.Release] {
        if let catalog { return catalog }
        if let catalogTask { return try await catalogTask.value }

        let task = Task { try await NodeCatalog.releases() }
        catalogTask = task

        do {
            let releases = try await task.value
            catalog = releases
            catalogTask = nil
            return releases
        } catch {
            catalogTask = nil
            throw error
        }
    }

    // MARK: - Installing

    func install(_ prompt: Prompt, completion: @escaping (NodeRuntime) -> Void) {
        guard let release = prompt.release, !installState.isWorking else { return }
        installTask?.cancel()

        installState = .working(Progress(
            headline: "Downloading Node \(release.version)",
            detail: "Starting…",
            fraction: nil
        ))

        installTask = Task { [weak self] in
            guard let self else { return }
            do {
                let runtime = try await NodeInstaller.install(release) { phase in
                    Task { @MainActor [weak self] in
                        self?.apply(phase, to: release)
                    }
                }

                // The runtime is on disk either way, so record it even if the
                // user cancelled late: otherwise it is invisible until relaunch.
                self.refreshRuntimes()
                self.installState = .idle
                self.installTask = nil

                guard !Task.isCancelled else { return }
                self.declined.removeAll()
                self.assign(runtime, to: prompt.project)
                completion(runtime)
            } catch {
                guard !Task.isCancelled else {
                    self.installState = .idle
                    return
                }
                if case NodeInstallError.cancelled = error {
                    self.installState = .idle
                    self.installTask = nil
                    return
                }
                self.installState = .failed(error.localizedDescription)
                self.installTask = nil
            }
        }
    }

    /// Cancels without freeing the manager for a new install until the running
    /// task has actually stopped; otherwise a quick retry can race the old
    /// download into the same folder.
    func cancelInstall() {
        guard installState.isWorking else { return }
        installTask?.cancel()
        installState = .working(Progress(
            headline: "Cancelling…",
            detail: "Stopping the install",
            fraction: nil
        ))
    }

    private func apply(_ phase: NodeInstaller.Phase, to release: NodeCatalog.Release) {
        switch phase {
        case .downloading(let received, let total):
            let fraction = total > 0 ? Double(received) / Double(total) : nil
            let detail = total > 0
                ? "\(Self.bytes(received)) of \(Self.bytes(total))"
                : "Starting…"
            installState = .working(Progress(
                headline: "Downloading Node \(release.version)",
                detail: detail,
                fraction: fraction
            ))
        case .verifying:
            installState = .working(Progress(
                headline: "Checking the download",
                detail: "SHA-256 against nodejs.org",
                fraction: nil
            ))
        case .installing:
            installState = .working(Progress(
                headline: "Installing Node \(release.version)",
                detail: "Unpacking into Application Support",
                fraction: nil
            ))
        }
    }

    private static func bytes(_ count: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: max(0, count), countStyle: .file)
    }
}
