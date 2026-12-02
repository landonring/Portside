import Foundation
import Darwin

/// Joins listeners, processes and project metadata into services.
///
/// Runs off the main actor: it touches the whole process table, so it is the one
/// piece of work that must never happen on the UI thread.
enum ScannerEngine {
    /// Directories that only ever hold macOS components. Deliberately excludes
    /// /usr/bin and /usr/sbin: that is where python3 and friends live, and a dev
    /// server launched from there is exactly what this app exists to show.
    private static let systemPrefixes = [
        "/System/",
        "/usr/libexec/",
        "/Library/Apple/"
    ]

    /// Daemons that ship with macOS and are noise in a dev list.
    private static let noiseNames: Set<String> = [
        "rapportd", "sharingd", "ControlCenter", "mDNSResponder", "remoted",
        "airportd", "identityservicesd", "cloudd", "nesessionmanager",
        "com.apple.WebKit.Networking", "Safari", "Spotlight", "syslogd"
    ]

    static func scan(showSystem: Bool) -> [Service] {
        let processes = ProcessScanner.processes()
        let listeners = ProcessScanner.listeners()
        guard !listeners.isEmpty else { return [] }

        var processByPid: [pid_t: ScannedProcess] = [:]
        processByPid.reserveCapacity(processes.count)
        for process in processes {
            processByPid[process.pid] = process
        }

        let ownPid = getpid()
        let ownUid = getuid()
        let resolver = ProjectResolver.shared

        var services: [Service] = []
        var indexByKey: [String: Int] = [:]

        for listener in listeners {
            if listener.pid == ownPid { continue }
            guard let process = processByPid[listener.pid] else { continue }

            if !showSystem {
                // Root-owned daemons are never something the user started.
                if process.uid != ownUid { continue }
                if noiseNames.contains(process.name) { continue }
                if isSystemPath(process.executablePath) { continue }
            }

            let key = "\(listener.pid)-\(listener.port)"
            let project = resolver.project(forWorkingDirectory: process.workingDirectory)

            // Apps that listen for their own reasons (music players, launchers,
            // updaters) run from `/` and have no project. A real dev server
            // always has a working directory it was launched from.
            if !showSystem, project == nil {
                let directory = process.workingDirectory
                if directory.isEmpty || directory == "/" { continue }
            }

            // One process can hold both an IPv4 and an IPv6 socket on the same
            // port. Show it once, and prefer the IPv4 socket: `0.0.0.0:3000`
            // reads better than `[::]:3000` and opens on 127.0.0.1.
            if let existing = indexByKey[key] {
                if listener.family == 4, services[existing].family != 4 {
                    services[existing] = makeService(listener, process, project)
                }
                continue
            }

            indexByKey[key] = services.count
            services.append(makeService(listener, process, project))
        }

        return services
    }

    private static func makeService(
        _ listener: ScannedListener,
        _ process: ScannedProcess,
        _ project: Project?
    ) -> Service {
        Service(
            pid: listener.pid,
            port: listener.port,
            family: listener.family,
            address: listener.address,
            processName: process.name,
            exePath: process.executablePath,
            cwd: process.workingDirectory,
            project: project,
            startDate: process.startDate,
            memoryBytes: ProcessScanner.footprint(pid: listener.pid)
        )
    }

    private static func isSystemPath(_ path: String) -> Bool {
        guard !path.isEmpty else { return true }
        return systemPrefixes.contains { path.hasPrefix($0) }
    }
}
