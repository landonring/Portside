import Foundation
import Darwin

/// Answers "is something actually accepting connections on this port?".
///
/// A non-blocking connect plus `poll` is used instead of a higher-level API so
/// the check stays cheap enough to run on every port on every refresh tick.
/// The host matters: a server bound to `::1` is invisible on `127.0.0.1`.
enum TCPProbe {
    enum Status {
        case open
        case refused
        case timedOut

        var health: Health {
            switch self {
            case .open: return .up
            case .refused: return .refusing
            case .timedOut: return .unreachable
            }
        }
    }

    static func status(host: String, port: UInt16, timeout: TimeInterval = 0.8) -> Status {
        let isIPv6 = host.contains(":")
        let family = isIPv6 ? AF_INET6 : AF_INET

        let descriptor = socket(family, SOCK_STREAM, 0)
        guard descriptor >= 0 else { return .timedOut }
        defer { close(descriptor) }

        let originalFlags = fcntl(descriptor, F_GETFL, 0)
        _ = fcntl(descriptor, F_SETFL, originalFlags | O_NONBLOCK)

        let connectResult: Int32

        if isIPv6 {
            var address = sockaddr_in6()
            address.sin6_family = sa_family_t(AF_INET6)
            address.sin6_port = port.bigEndian
            guard inet_pton(AF_INET6, host, &address.sin6_addr) == 1 else {
                return .timedOut
            }
            connectResult = withUnsafePointer(to: &address) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { socketAddress in
                    connect(descriptor, socketAddress, socklen_t(MemoryLayout<sockaddr_in6>.size))
                }
            }
        } else {
            var address = sockaddr_in()
            address.sin_family = sa_family_t(AF_INET)
            address.sin_port = port.bigEndian
            guard inet_pton(AF_INET, host, &address.sin_addr) == 1 else {
                return .timedOut
            }
            connectResult = withUnsafePointer(to: &address) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { socketAddress in
                    connect(descriptor, socketAddress, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }

        if connectResult == 0 { return .open }

        let connectError = errno
        if connectError != EINPROGRESS {
            return connectError == ECONNREFUSED ? .refused : .timedOut
        }

        var pollDescriptor = pollfd(fd: descriptor, events: Int16(POLLOUT), revents: 0)
        let milliseconds = Int32(max(1, timeout * 1_000))
        let ready = poll(&pollDescriptor, 1, milliseconds)

        if ready <= 0 { return .timedOut }

        var socketError: Int32 = 0
        var length = socklen_t(MemoryLayout<Int32>.size)
        guard getsockopt(descriptor, SOL_SOCKET, SO_ERROR, &socketError, &length) == 0 else {
            return .timedOut
        }

        if socketError == 0 { return .open }
        return socketError == ECONNREFUSED ? .refused : .timedOut
    }
}

/// Whether a port answers a plain HTTP request, used to distinguish a web server
/// from something else that merely holds a socket open.
enum HTTPProbe {
    static func responds(host: String, port: UInt16, timeout: TimeInterval = 0.8) async -> Bool {
        // IPv6 literals must be bracketed inside a URL.
        let hostPart = host.contains(":") ? "[\(host)]" : host
        guard let url = URL(string: "http://\(hostPart):\(port)/") else { return false }

        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = "HEAD"
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData

        do {
            let (_, response) = try await URLSession.shared.data(for: request)
            return response is HTTPURLResponse
        } catch {
            return false
        }
    }
}
