import Foundation
import AppKit
import Darwin
import NodeSupport

/// Finds listeners that belong to a project folder and are not us.
///
/// A started command is `bash -lc "npm run dev"`. Bash execs npm, and npm forks
/// the actual server, so terminating the process we hold leaves the server
/// running. Sweeping the folder catches whatever survives.
enum ListenerSweep {
    static func pids(for path: String) -> [pid_t] {
        let processes = ProcessScanner.processes()
        let listeners = ProcessScanner.listeners()
        let byPid = Dictionary(uniqueKeysWithValues: processes.map { ($0.pid, $0) })
        let target = PathTools.canonical(path)
        let ownPid = getpid()

        return listeners.compactMap { listener in
            // An unreadable working directory is empty, and canonicalising that
            // would resolve against our own cwd and match a project folder we
            // happen to have been launched from.
            guard listener.pid != ownPid,
                  let process = byPid[listener.pid],
                  !process.workingDirectory.isEmpty else { return nil }
            return PathTools.canonical(process.workingDirectory) == target ? listener.pid : nil
        }
    }

    static func terminate(_ path: String) {
        for pid in Set(pids(for: path)) {
            kill(pid, SIGTERM)
        }
    }
}

/// Starts and stops the dev servers Portside discovered.
///
/// Child output goes to a log file rather than a pipe: an unread pipe fills and
/// deadlocks the child, and the log is genuinely useful when a start fails.
@MainActor
final class ServerRunner: ObservableObject {
    enum State: Equatable {
        case idle
        case starting
        case running(pid: Int32)
        case failed(String)
    }

    /// A lock-guarded mirror of the live children, used only by the terminate
    /// notification. That callback is not main-actor isolated, but it runs at a
    /// moment when a task hop would lose the race with process exit, so it needs
    /// a synchronous, thread-safe view.
    private final class LiveProcesses: @unchecked Sendable {
        private struct Entry {
            let process: Process
            let path: String
        }

        private let lock = NSLock()
        private var entries: [Entry] = []

        func add(_ process: Process, path: String) {
            lock.lock()
            entries.append(Entry(process: process, path: path))
            lock.unlock()
        }

        func remove(_ process: Process) {
            lock.lock()
            entries.removeAll { $0.process === process }
            lock.unlock()
        }

        /// Runs to completion before the app exits, so it kills the shell *and*
        /// whatever the shell started in that folder.
        func terminateAll() {
            lock.lock()
            let all = entries
            entries.removeAll()
            lock.unlock()

            for entry in all where entry.process.isRunning {
                entry.process.terminate()
            }

            for path in Set(all.map(\.path)) {
                ListenerSweep.terminate(path)
            }
        }
    }

    @Published private(set) var states: [String: State] = [:]

    private let live = LiveProcesses()
    private var processes: [String: Process] = [:]
    private var handles: [String: FileHandle] = [:]

    /// Bumped on every start so a deferred stop sweep cannot kill a server that
    /// was deliberately restarted within the sweep's grace period.
    private var generation: [String: Int] = [:]
    private var terminateObserver: NSObjectProtocol?

    init() {
        // Never leave a server running after Portside quits.
        terminateObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.live.terminateAll()
        }
    }

    deinit {
        if let terminateObserver {
            NotificationCenter.default.removeObserver(terminateObserver)
        }
    }

    func state(for project: RunnableProject) -> State {
        states[project.path] ?? .idle
    }

    // MARK: - Start

    /// - Parameter nodeBin: a Portside-managed Node `bin` directory to put in
    ///   front of PATH for this run, or nil to use whatever the Mac has.
    func start(_ project: RunnableProject, nodeBin: String? = nil) {
        guard processes[project.path] == nil else { return }

        generation[project.path, default: 0] += 1

        let logURL = ServerRunner.logURL(for: project)
        let fileManager = FileManager.default
        try? fileManager.createDirectory(
            at: logURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        fileManager.createFile(atPath: logURL.path, contents: nil)

        guard let handle = try? FileHandle(forWritingTo: logURL) else {
            states[project.path] = .failed("Could not open a log file.")
            return
        }
        try? handle.truncate(atOffset: 0)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: ShellEnvironment.shell)
        // A login shell, given the PATH a terminal would have. Without this a
        // GUI-launched app inherits only /usr/bin:/bin, and anything installed
        // elsewhere (`bun`, `pnpm`, nvm's node) fails with exit 127.
        process.arguments = ["-lc", NodeShell.command(project.command, binDirectory: nodeBin)]
        process.environment = ShellEnvironment.variables
        process.currentDirectoryURL = URL(fileURLWithPath: project.path)
        process.standardOutput = handle
        process.standardError = handle
        process.standardInput = FileHandle.nullDevice

        let runGeneration = generation[project.path, default: 0]
        process.terminationHandler = { [weak self] finished in
            let status = finished.terminationStatus
            Task { @MainActor in
                self?.handleTermination(
                    project: project,
                    status: status,
                    runGeneration: runGeneration
                )
            }
        }

        do {
            try process.run()
        } catch {
            try? handle.close()
            states[project.path] = .failed(error.localizedDescription)
            return
        }

        processes[project.path] = process
        handles[project.path] = handle
        live.add(process, path: project.path)
        states[project.path] = .starting

        let pid = process.processIdentifier
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            guard let self else { return }
            if case .starting = self.states[project.path] ?? .idle,
               self.processes[project.path]?.isRunning == true {
                self.states[project.path] = .running(pid: pid)
            }
        }
    }

    // MARK: - Stop

    func stop(_ project: RunnableProject) {
        stopProcess(for: project)
        states[project.path] = .idle

        // The shell's children outlive it, so the folder is swept once they have
        // had a moment to exit on their own. The generation check keeps a quick
        // stop-then-start from losing the new server to this sweep.
        let expected = generation[project.path, default: 0]
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 700_000_000)
            guard let self,
                  self.generation[project.path, default: 0] == expected else { return }
            await self.sweepListeners(for: project.path)
        }
    }

    /// Hands a project back to the startable list when it is stopped from
    /// outside the runner — the service pane kills the listening PID directly,
    /// so the shell exits non-zero a moment later. The generation bump keeps
    /// that exit from being reported as a crash.
    func relinquish(path: String) {
        guard processes[path] != nil else { return }

        generation[path, default: 0] += 1
        if let process = processes.removeValue(forKey: path) {
            live.remove(process)
        }
        if let handle = handles.removeValue(forKey: path) {
            try? handle.close()
        }
        states[path] = .idle
    }

    private func stopProcess(for project: RunnableProject) {
        guard let process = processes[project.path] else { return }
        if process.isRunning {
            process.terminate()
        }
        live.remove(process)
        if let handle = handles.removeValue(forKey: project.path) {
            try? handle.close()
        }
        processes.removeValue(forKey: project.path)
    }

    private func handleTermination(
        project: RunnableProject,
        status: Int32,
        runGeneration: Int
    ) {
        // A stopped run reports its exit a moment later. Without this check that
        // report would land on the run the user just restarted and mark it failed.
        guard generation[project.path, default: 0] == runGeneration else { return }

        if let handle = handles.removeValue(forKey: project.path) {
            try? handle.close()
        }
        if let process = processes.removeValue(forKey: project.path) {
            live.remove(process)
        }

        switch states[project.path] {
        case .starting?:
            states[project.path] = status == 0
                ? .failed("Exited immediately.")
                : .failed(ServerRunner.describe(status))
        case .running?:
            // A clean exit returns the project to the startable list; a crash
            // stays visible with its status instead of looking like a normal stop.
            states[project.path] = status == 0 ? .idle : .failed(ServerRunner.describe(status))
        default:
            break
        }
    }

    /// Exit codes worth naming, because the number on its own tells the user
    /// nothing about what to do next.
    private static func describe(_ status: Int32) -> String {
        switch status {
        case 126: return "Not executable (exit 126)."
        case 127: return "Command not found (exit 127). Is it installed?"
        default: return "Exited with status \(status)."
        }
    }

    private func sweepListeners(for path: String) async {
        let stale = await Task.detached(priority: .utility) {
            ListenerSweep.pids(for: path)
        }.value

        for pid in Set(stale) {
            kill(pid, SIGTERM)
        }
    }

    // MARK: - Logs

    static func logURL(for project: RunnableProject) -> URL {
        let base = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first ?? URL(fileURLWithPath: NSHomeDirectory())

        let safeName = project.name.replacingOccurrences(
            of: "[^A-Za-z0-9._-]",
            with: "-",
            options: .regularExpression
        )

        return base
            .appendingPathComponent("Portside", isDirectory: true)
            .appendingPathComponent("logs", isDirectory: true)
            .appendingPathComponent("\(safeName)-\(stableFingerprint(project.path)).log")
    }

    /// FNV-1a rather than `hashValue`: the standard hash is salted per process,
    /// so it would give a project a new log file on every launch.
    private static func stableFingerprint(_ string: String) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in string.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return String(hash & 0xFFFF_FFFF, radix: 16)
    }

    /// Last few lines of a project's log, for surfacing a failure.
    static func logTail(for project: RunnableProject, lines: Int = 12) -> String {
        guard let data = try? Data(contentsOf: logURL(for: project)) else { return "" }
        let text = String(decoding: data.suffix(8_000), as: UTF8.self)
        let all = text.split(separator: "\n", omittingEmptySubsequences: false)
        return all.suffix(lines).joined(separator: "\n")
    }
}
