import Foundation
import Network

/// A TCP listener that forwards every connection to a local port.
///
/// Dev servers habitually bind to `127.0.0.1`, which no other device can reach.
/// Forwarding through a listener on all interfaces makes the site available on
/// the LAN without changing how the project itself starts, and without sending
/// traffic through anyone else's server.
final class PortProxy {
    private let targetHost: NWEndpoint.Host
    private let targetPort: NWEndpoint.Port
    private let listener: NWListener
    private let queue = DispatchQueue(label: "com.landonring.portside.proxy")

    private var connections: [UUID: (front: NWConnection, back: NWConnection)] = [:]
    private let onReady: (UInt16) -> Void
    private let onFailure: (String) -> Void
    private var announced = false

    init(
        targetHost: String,
        targetPort: UInt16,
        onReady: @escaping (UInt16) -> Void,
        onFailure: @escaping (String) -> Void
    ) throws {
        self.targetHost = NWEndpoint.Host(targetHost)
        self.targetPort = NWEndpoint.Port(rawValue: targetPort) ?? .any
        self.onReady = onReady
        self.onFailure = onFailure

        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        listener = try NWListener(using: parameters, on: .any)
    }

    func start() {
        listener.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                guard !self.announced, let port = self.listener.port?.rawValue else { return }
                self.announced = true
                self.onReady(port)
            case .failed(let error):
                self.onFailure(error.localizedDescription)
            default:
                break
            }
        }

        listener.newConnectionHandler = { [weak self] connection in
            self?.accept(connection)
        }

        listener.start(queue: queue)
    }

    func stop() {
        listener.cancel()
        queue.async { [weak self] in
            guard let self else { return }
            for pair in self.connections.values {
                pair.front.cancel()
                pair.back.cancel()
            }
            self.connections.removeAll()
        }
    }

    // MARK: - Forwarding

    private func accept(_ front: NWConnection) {
        let back = NWConnection(host: targetHost, port: targetPort, using: .tcp)
        let id = UUID()

        front.start(queue: queue)
        back.start(queue: queue)
        connections[id] = (front, back)

        front.stateUpdateHandler = { [weak self] state in
            if case .failed = state { self?.close(id) }
        }
        back.stateUpdateHandler = { [weak self] state in
            if case .failed = state { self?.close(id) }
        }

        pump(from: front, to: back, id: id)
        pump(from: back, to: front, id: id)
    }

    /// Half-close aware copy: forwarded bytes are flushed before the far side is
    /// told the stream ended, so an HTTP response is never truncated.
    private func pump(from source: NWConnection, to sink: NWConnection, id: UUID) {
        source.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isComplete, error in
            guard let self else { return }

            if let data, !data.isEmpty {
                sink.send(content: data, completion: .contentProcessed { _ in })
            }

            if isComplete || error != nil {
                sink.send(
                    content: nil,
                    contentContext: .finalMessage,
                    isComplete: true,
                    completion: .contentProcessed { _ in self.close(id) }
                )
                return
            }

            self.pump(from: source, to: sink, id: id)
        }
    }

    private func close(_ id: UUID) {
        guard let pair = connections.removeValue(forKey: id) else { return }
        pair.front.cancel()
        pair.back.cancel()
    }
}
