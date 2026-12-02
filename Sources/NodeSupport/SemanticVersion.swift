import Foundation

/// A three-part version. Node releases are always `major.minor.patch`, so one
/// or two components are also accepted and the missing ones filled with zero.
public struct SemanticVersion: Hashable, Comparable, Sendable, CustomStringConvertible {
    public let major: Int
    public let minor: Int
    public let patch: Int
    /// Anything after `-`, kept for display only. Node's published releases are
    /// stable, so the range code never needs to order two prereleases.
    public let prerelease: String?

    public init(major: Int, minor: Int, patch: Int, prerelease: String? = nil) {
        self.major = major
        self.minor = minor
        self.patch = patch
        self.prerelease = prerelease
    }

    /// Parses `v22.12.0`, `22.12`, `22`, and tolerates build metadata.
    public init?(_ text: String) {
        var value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasPrefix("v") || value.hasPrefix("V") {
            value.removeFirst()
        }
        if value.isEmpty { return nil }

        // Build metadata is irrelevant to ordering.
        if let plus = value.firstIndex(of: "+") {
            value = String(value[..<plus])
        }

        var prerelease: String?
        if let dash = value.firstIndex(of: "-") {
            prerelease = String(value[value.index(after: dash)...])
            value = String(value[..<dash])
        }

        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...3).contains(parts.count) else { return nil }

        var digits: [Int] = []
        for part in parts {
            guard let number = Int(part), number >= 0 else { return nil }
            digits.append(number)
        }

        self.major = digits[0]
        self.minor = digits.count > 1 ? digits[1] : 0
        self.patch = digits.count > 2 ? digits[2] : 0
        self.prerelease = prerelease
    }

    public var description: String {
        let base = "\(major).\(minor).\(patch)"
        return prerelease.map { "\(base)-\($0)" } ?? base
    }

    public static func < (lhs: SemanticVersion, rhs: SemanticVersion) -> Bool {
        if lhs.major != rhs.major { return lhs.major < rhs.major }
        if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
        if lhs.patch != rhs.patch { return lhs.patch < rhs.patch }

        // A prerelease sorts before its own release (`1.0.0-rc` < `1.0.0`).
        switch (lhs.prerelease, rhs.prerelease) {
        case (nil, nil): return false
        case (nil, _): return false
        case (_, nil): return true
        case let (left?, right?): return left.localizedStandardCompare(right) == .orderedAscending
        }
    }
}
