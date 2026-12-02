import Foundation
import Network

/// Owns one share link per running service.
@MainActor
final class ShareManager: ObservableObject {
    @Published private(set) var sessions: [String: ShareSession] = [:]
    /// Keyed by service, so a failure on one server never appears on another.
    @Published private(set) var failures: [String: String] = [:]

    private var proxies: [String: PortProxy] = [:]

    func session(for service: Service) -> ShareSession? {
        sessions[service.id]
    }

    func failure(for service: Service) -> String? {
        failures[service.id]
    }

    func isSharing(_ service: Service) -> Bool {
        sessions[service.id] != nil
    }

    func toggle(_ service: Service) {
        if isSharing(service) {
            stop(service)
        } else {
            start(service)
        }
    }

    func start(_ service: Service) {
        guard sessions[service.id] == nil else { return }
        failures[service.id] = nil

        let handle = ShareNamer.random()
        let lanAddress = LocalLink.primaryIPv4()
        let hostName = LocalLink.bonjourName()

        do {
            let proxy = try PortProxy(
                targetHost: service.probeHost,
                targetPort: service.port,
                onReady: { [weak self] port in
                    Task { @MainActor in
                        self?.register(
                            service: service,
                            name: handle,
                            port: port,
                            lanAddress: lanAddress,
                            hostName: hostName
                        )
                    }
                },
                onFailure: { [weak self] message in
                    Task { @MainActor in
                        self?.tearDown(serviceID: service.id, reason: message)
                    }
                }
            )
            proxies[service.id] = proxy
            proxy.start()
        } catch {
            failures[service.id] = "Couldn't open a sharing port: \(error.localizedDescription)"
        }
    }

    func stop(_ service: Service) {
        tearDown(serviceID: service.id, reason: nil)
    }

    /// Drops shares whose service is no longer listening, so a link stops working
    /// the moment its server does.
    func prune(activeIDs: Set<String>) {
        for id in sessions.keys where !activeIDs.contains(id) {
            tearDown(serviceID: id, reason: nil)
        }
        // A share that failed before it registered would otherwise leave its
        // error keyed to a service that no longer exists.
        for id in failures.keys where !activeIDs.contains(id) {
            failures[id] = nil
        }
    }

    private func register(
        service: Service,
        name: String,
        port: UInt16,
        lanAddress: String?,
        hostName: String
    ) {
        sessions[service.id] = ShareSession(
            id: service.id,
            name: name,
            port: port,
            lanAddress: lanAddress,
            hostName: hostName
        )
    }

    private func tearDown(serviceID: String, reason: String?) {
        sessions.removeValue(forKey: serviceID)
        if let proxy = proxies.removeValue(forKey: serviceID) {
            proxy.stop()
        }
        failures[serviceID] = reason.map { "Couldn't share: \($0)" }
    }
}
