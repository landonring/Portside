import Foundation

/// How a listening port answers right now.
enum Health: String {
    case checking
    case up
    case refusing
    case unreachable

    var label: String {
        switch self {
        case .checking: return "Checking"
        case .up: return "Responding"
        case .refusing: return "Not accepting"
        case .unreachable: return "Unreachable"
        }
    }
}

/// One listening socket, joined with the process and project that owns it.
struct Service: Identifiable, Hashable {
    let pid: pid_t
    let port: UInt16
    let family: Int
    let address: String
    let processName: String
    let exePath: String
    let cwd: String
    let project: Project?
    let startDate: Date
    let memoryBytes: UInt64

    var health: Health = .checking
    var respondsToHTTP: Bool = false

    var id: String { "\(pid)-\(port)" }

    /// What the row calls this service.
    var displayName: String {
        project?.name ?? processName
    }

    var kindLabel: String {
        project?.kind.label ?? "Background"
    }

    var kindSymbol: String {
        project?.kind.symbolName ?? "gearshape"
    }

    /// Where a health probe — and the Open button — should point.
    ///
    /// A wildcard bind is addressed on loopback of its own family, since that is
    /// always reachable. Anything specific is addressed where it is bound.
    /// Probing 127.0.0.1 against a server bound to ::1 reports a healthy server
    /// as refusing, which is the single most misleading thing this app can do.
    var probeHost: String {
        switch address {
        case "", "0.0.0.0", "*":
            return "127.0.0.1"
        case "::", "[::]", "0:0:0:0:0:0:0:0":
            return "::1"
        default:
            // Strip a zone id: it is valid in a display address but not usable
            // by inet_pton or inside a URL authority.
            return address.split(separator: "%").first.map(String.init) ?? address
        }
    }

    /// The bound address as it should read to a human, bracketed when it is IPv6.
    var displayAddress: String {
        switch address {
        case "", "*":
            return "0.0.0.0"
        case "::", "0:0:0:0:0:0:0:0":
            return "[::]"
        default:
            return address.contains(":") ? "[\(address)]" : address
        }
    }

    var urlString: String {
        let host = probeHost
        let hostPart = host.contains(":") ? "[\(host)]" : host
        return "http://\(hostPart):\(port)/"
    }

    var url: URL? { URL(string: urlString) }

    /// The Open button's URL, unique to this server run.
    ///
    /// A restarted dev server can come back with a new dependency-optimizer
    /// hash — Vite's "Outdated Optimize Dep" is the loud case. A browser tab
    /// left over from the previous run keeps requesting the old module URLs and
    /// gets 504s forever, because opening the same URL only focuses that tab.
    /// One stable token per run makes the browser navigate and load fresh
    /// modules, while repeated Opens in the same run still reuse one tab.
    var openURL: URL? {
        guard let base = url,
              var components = URLComponents(url: base, resolvingAgainstBaseURL: false) else {
            return nil
        }
        var items = components.queryItems ?? []
        items.append(URLQueryItem(name: Self.openRunQueryName, value: String(pid)))
        components.queryItems = items
        return components.url
    }

    private static let openRunQueryName = "portside_run"

    var uptime: TimeInterval {
        max(0, Date().timeIntervalSince(startDate))
    }

    var uptimeText: String {
        Self.durationText(uptime)
    }

    /// The same "2m", "1h 54m" shape used for a process and for a whole project.
    static func durationText(_ interval: TimeInterval) -> String {
        let seconds = Int(max(0, interval))
        if seconds < 60 { return "\(seconds)s" }
        if seconds < 3_600 { return "\(seconds / 60)m" }
        if seconds < 86_400 {
            let hours = seconds / 3_600
            let minutes = (seconds % 3_600) / 60
            return minutes == 0 ? "\(hours)h" : "\(hours)h \(minutes)m"
        }
        return "\(seconds / 86_400)d"
    }

    var memoryText: String {
        ByteCountFormatter.string(fromByteCount: Int64(memoryBytes), countStyle: .memory)
    }

    var shortSubtitle: String {
        "\(kindLabel) · :\(port) · \(uptimeText)"
    }

    /// The one ordering used by the list, the CLI and the store.
    static func sortedByPort(_ services: [Service]) -> [Service] {
        services.sorted { left, right in
            if left.port != right.port { return left.port < right.port }
            return left.pid < right.pid
        }
    }
}
