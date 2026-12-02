import Foundation
import AppKit
import CoreImage

/// The machine's LAN address and Bonjour name, used to build shareable links.
enum LocalLink {
    /// The IPv4 address another device on the same network should dial.
    ///
    /// Prefers a wired/Wi-Fi `en*` interface, then a bridge, and only falls back
    /// to the remaining interfaces. VPN and link-local addresses score lowest so
    /// a phone on the same Wi-Fi never gets handed a `utun` address.
    static func primaryIPv4() -> String? {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return nil }
        defer { freeifaddrs(head) }

        var best: (score: Int, address: String)?

        for pointer in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let flags = Int32(pointer.pointee.ifa_flags)
            guard flags & IFF_UP != 0, flags & IFF_LOOPBACK == 0 else { continue }
            guard let address = pointer.pointee.ifa_addr,
                  address.pointee.sa_family == UInt8(AF_INET) else { continue }

            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(
                address,
                socklen_t(address.pointee.sa_len),
                &host,
                socklen_t(host.count),
                nil,
                0,
                NI_NUMERICHOST
            ) == 0 else { continue }

            let name = String(cString: pointer.pointee.ifa_name)
            let text = String(cString: host)
            guard !text.hasPrefix("169.254.") else { continue }

            let score: Int
            if name == "en0" {
                score = 100
            } else if name.hasPrefix("en") {
                score = 80
            } else if name.hasPrefix("bridge") {
                score = 60
            } else if name.hasPrefix("utun") || name.hasPrefix("llw") || name.hasPrefix("awdl") {
                score = 5
            } else {
                score = 30
            }

            if best == nil || score > best!.score {
                best = (score, text)
            }
        }

        return best?.address
    }

    /// `<Name>.local` as other devices should resolve it.
    static func bonjourName() -> String {
        var host = ProcessInfo.processInfo.hostName
        if host.hasSuffix(".") { host.removeLast() }
        if host.hasSuffix(".local") { host.removeLast(6) }
        if host.isEmpty { host = "portside" }
        return "\(host).local"
    }
}

/// Renders a QR code for a share link, drawn as a crisp non-interpolated image.
enum QRCode {
    static func image(for string: String, scale: CGFloat = 8) -> NSImage? {
        guard let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(Data(string.utf8), forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let output = filter.outputImage else { return nil }

        let scaled = output.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let rep = NSCIImageRep(ciImage: scaled)
        let image = NSImage(size: rep.size)
        image.addRepresentation(rep)
        return image
    }
}

/// Random, human-readable names for share links.
enum ShareNamer {
    private static let adjectives = [
        "brave", "calm", "clever", "cosmic", "crisp", "eager", "fuzzy", "gentle",
        "golden", "happy", "lucky", "mellow", "nimble", "quiet", "rapid", "sunny",
        "swift", "tidy", "vivid", "warm"
    ]

    private static let nouns = [
        "otter", "falcon", "harbor", "meadow", "pebble", "pine", "river", "sparrow",
        "stone", "summit", "thistle", "tiger", "willow", "comet", "lantern", "orbit"
    ]

    static func random() -> String {
        let adjective = adjectives.randomElement() ?? "swift"
        let noun = nouns.randomElement() ?? "otter"
        let number = Int.random(in: 1000...9999)
        return "\(adjective)-\(noun)-\(number)"
    }
}
