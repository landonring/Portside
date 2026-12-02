import Foundation
import Combine
import Darwin

/// Owns the running-service list, the discovered-project list, the polling loop,
/// the filter and the selection.
///
/// Selection is a single string with a `service:` or `project:` prefix so the
/// sidebar can hold both kinds of row in one list with one selection.
@MainActor
final class ServiceStore: ObservableObject {
    @Published private(set) var services: [Service] = [] {
        didSet { runningProjectPaths = Self.runningPaths(in: services) }
    }
    @Published private(set) var projects: [RunnableProject] = []
    @Published private(set) var isRefreshing = false
    @Published private(set) var isDiscovering = false
    @Published private(set) var lastRefresh: Date?
    @Published private(set) var hasScanned = false
    @Published private(set) var hasDiscovered = false

    @Published var query = ""
    @Published var selection: String?
    /// Transient one-line feedback, shown in the sidebar footer.
    @Published private(set) var statusMessage: String?

    let preferences: Preferences

    private var pollingTask: Task<Void, Never>?
    private var statusTask: Task<Void, Never>?
    private var healthCache: [String: (health: Health, http: Bool, stamp: Date)] = [:]
    private var hasAutoSelected = false
    private let healthCacheLifetime: TimeInterval = 2.5

    static let servicePrefix = "service:"
    static let projectPrefix = "project:"
    static let groupPrefix = "group:"

    init(preferences: Preferences) {
        self.preferences = preferences
    }

    deinit {
        pollingTask?.cancel()
        statusTask?.cancel()
    }

    // MARK: - Derived lists

    /// Services after the current filter, in the order the sidebar shows them.
    var visibleServices: [Service] {
        ServiceGrouping.filter(services, query: query)
    }

    /// Projects after the filter, with anything already running removed.
    ///
    /// Paths are canonicalised before comparing: the kernel reports a process
    /// working directory as `/private/var/...` while discovery may see
    /// `/var/...`, and without this a started project would also stay listed as
    /// startable.
    var discoverableProjects: [RunnableProject] {
        let running = runningProjectPaths
        return ServiceGrouping
            .filterProjects(projects, query: query)
            .filter { !running.contains($0.canonicalPath) }
    }

    /// Rebuilt when `services` changes, not on every redraw: canonicalising a
    /// path is a syscall, and the sidebar reads this several times per pass.
    private(set) var runningProjectPaths: Set<String> = []

    private static func runningPaths(in services: [Service]) -> Set<String> {
        Set(services.compactMap { $0.project.map { PathTools.canonical($0.path) } })
    }

    func selectedService() -> Service? {
        guard let selection, selection.hasPrefix(Self.servicePrefix) else { return nil }
        let id = String(selection.dropFirst(Self.servicePrefix.count))
        return visibleServices.first { $0.id == id }
    }

    /// The project group currently selected in the sidebar.
    func selectedGroup() -> ServiceGroup? {
        guard let selection, selection.hasPrefix(Self.groupPrefix) else { return nil }
        let id = String(selection.dropFirst(Self.groupPrefix.count))
        return ServiceGrouping
            .groups(from: visibleServices, grouped: preferences.groupByProject)
            .first { $0.id == id }
    }

    func select(_ group: ServiceGroup) {
        selection = Self.groupPrefix + group.id
    }

    func selectedProject() -> RunnableProject? {
        guard let selection, selection.hasPrefix(Self.projectPrefix) else { return nil }
        let path = String(selection.dropFirst(Self.projectPrefix.count))
        return projects.first { $0.path == path }
    }

    func select(_ service: Service) {
        selection = Self.servicePrefix + service.id
    }

    func select(_ project: RunnableProject) {
        selection = Self.projectPrefix + project.path
    }

    /// Shows a line of feedback in the sidebar footer and clears it shortly after.
    func reportStatus(_ message: String) {
        statusTask?.cancel()
        statusMessage = message
        statusTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            guard !Task.isCancelled else { return }
            self?.statusMessage = nil
        }
    }

    // MARK: - Polling

    func startPolling() {
        pollingTask?.cancel()
        pollingTask = Task { [weak self] in
            guard let self else { return }

            while !Task.isCancelled {
                await self.refresh()

                let interval = max(0.5, self.preferences.refreshInterval)
                try? await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
            }
        }
    }

    func refresh() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }

        let showSystem = preferences.showSystemListeners

        let scanned = await Task.detached(priority: .userInitiated) {
            ScannerEngine.scan(showSystem: showSystem)
        }.value

        let probed = await applyHealth(to: scanned)
        let previous = services

        services = Service.sortedByPort(probed)
        lastRefresh = Date()
        hasScanned = true
        selectFirstIfNeeded()
        reconcileSelection(previous: previous)
    }

    // MARK: - Discovery

    func rescanProjects() async {
        guard !isDiscovering else { return }
        isDiscovering = true
        defer { isDiscovering = false }

        let roots = preferences.scanRoots
        let found = await Task.detached(priority: .utility) {
            ProjectScanner.scan(roots)
        }.value

        projects = found
        hasDiscovered = true
        reportStatus(
            found.isEmpty
                ? "No startable projects found."
                : "Found \(found.count) startable project\(found.count == 1 ? "" : "s")."
        )
    }

    // MARK: - Health

    private func applyHealth(to incoming: [Service]) async -> [Service] {
        guard !incoming.isEmpty else { return [] }

        let now = Date()
        var needsProbe: [Service] = []
        var cached: [String: (Health, Bool)] = [:]

        for service in incoming {
            let key = healthKey(for: service)
            if let entry = healthCache[key],
               now.timeIntervalSince(entry.stamp) < healthCacheLifetime {
                cached[service.id] = (entry.health, entry.http)
            } else {
                needsProbe.append(service)
            }
        }

        let fresh = await probe(needsProbe)

        for service in incoming {
            guard let value = fresh[service.id] else { continue }
            healthCache[healthKey(for: service)] = (value.0, value.1, now)
        }

        var results: [Service] = []
        results.reserveCapacity(incoming.count)

        for service in incoming {
            var copy = service
            if let entry = cached[service.id] ?? fresh[service.id] {
                copy.health = entry.0
                copy.respondsToHTTP = entry.1
            }
            results.append(copy)
        }

        let liveKeys = Set(incoming.map(healthKey(for:)))
        healthCache = healthCache.filter { liveKeys.contains($0.key) }

        return results
    }

    private func healthKey(for service: Service) -> String {
        "\(service.probeHost):\(service.port)"
    }

    private func probe(_ services: [Service]) async -> [String: (Health, Bool)] {
        guard !services.isEmpty else { return [:] }

        return await withTaskGroup(of: (String, Health, Bool).self) { group in
            for service in services {
                group.addTask {
                    let status = await Task.detached(priority: .utility) {
                        TCPProbe.status(host: service.probeHost, port: service.port)
                    }.value

                    var speaksHTTP = false
                    if status == .open {
                        speaksHTTP = await HTTPProbe.responds(host: service.probeHost, port: service.port)
                    }

                    return (service.id, status.health, speaksHTTP)
                }
            }

            var results: [String: (Health, Bool)] = [:]
            for await (id, health, http) in group {
                results[id] = (health, http)
            }
            return results
        }
    }

    // MARK: - Selection

    /// Opens on something rather than an empty pane, once.
    ///
    /// A grouped list selects the project, not a port: the first screen then
    /// reads as one row per project and the detail pane explains the project.
    private func selectFirstIfNeeded() {
        guard selection == nil, !hasAutoSelected else { return }
        hasAutoSelected = true

        if preferences.groupByProject,
           let first = ServiceGrouping.groups(from: services, grouped: true).first {
            selection = Self.groupPrefix + first.id
            return
        }

        if let first = services.first {
            selection = Self.servicePrefix + first.id
        }
    }

    /// Keeps the detail pane on the same logical service across a restart, which
    /// changes its pid. Anything else clears the selection rather than silently
    /// retargeting the pane at whatever happens to be first in the list.
    private func reconcileSelection(previous: [Service]) {
        guard let selection, selection.hasPrefix(Self.servicePrefix) else { return }

        let id = String(selection.dropFirst(Self.servicePrefix.count))
        if services.contains(where: { $0.id == id }) { return }

        if let previousService = previous.first(where: { $0.id == id }),
           let replacement = services.first(where: {
               $0.port == previousService.port && $0.project?.path == previousService.project?.path
           }) {
            self.selection = Self.servicePrefix + replacement.id
            return
        }

        self.selection = nil
    }
}
