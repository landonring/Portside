import Foundation

/// One shareable link for a running service.
///
/// The link points at a listener Portside owns on a random port, which forwards
/// to the service. That way a dev server bound only to `127.0.0.1` is still
/// reachable from a phone, and the original port stays private.
struct ShareSession: Identifiable, Equatable {
    let id: String
    /// A memorable random handle, e.g. `brave-otter-4821`.
    let name: String
    let port: UInt16
    let lanAddress: String?
    let hostName: String

    var lanURL: String? {
        lanAddress.map { "http://\($0):\(port)/" }
    }

    /// `<computer>.local` resolves on macOS, iOS and any device with Bonjour,
    /// which covers the cases where the raw IP gets reassigned by DHCP.
    var localURL: String {
        "http://\(hostName):\(port)/"
    }

    /// The link shown first: the IP is the one that works everywhere.
    var primaryURL: String {
        lanURL ?? localURL
    }
}
