import Foundation

/// An npm-style semver range: `>=20.12`, `^20.11.0`, `22`, `~18.17`,
/// `20.12.0 - 22.0.0`, and `||` alternatives.
///
/// This exists to answer one question — does an installed Node satisfy what a
/// project asked for — so it covers the range forms package.json and .nvmrc
/// actually contain, and fails closed (returns nil) on anything it does not
/// understand rather than guessing.
public struct VersionRange: Equatable, Sendable, CustomStringConvertible {
    public struct Comparator: Equatable, Sendable {
        public enum Comparison: Equatable, Sendable {
            case equal
            case greater
            case greaterOrEqual
            case less
            case lessOrEqual
        }

        public let comparison: Comparison
        public let version: SemanticVersion

        public init(_ comparison: Comparison, _ version: SemanticVersion) {
            self.comparison = comparison
            self.version = version
        }

        func contains(_ candidate: SemanticVersion) -> Bool {
            switch comparison {
            case .equal: return candidate == version
            case .greater: return candidate > version
            case .greaterOrEqual: return candidate >= version
            case .less: return candidate < version
            case .lessOrEqual: return candidate <= version
            }
        }
    }

    /// Written form, kept for display ("≥ 20.12" comes from this).
    public let raw: String
    private let alternatives: [[Comparator]]

    /// A range that accepts every version.
    public static let any = VersionRange(raw: "*", alternatives: [[]])

    public init?(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        var alternatives: [[Comparator]] = []
        for clause in trimmed.components(separatedBy: "||") {
            guard let comparators = Self.parse(clause: clause) else { return nil }
            alternatives.append(comparators)
        }
        guard !alternatives.isEmpty else { return nil }

        self.raw = trimmed
        self.alternatives = alternatives
    }

    private init(raw: String, alternatives: [[Comparator]]) {
        self.raw = raw
        self.alternatives = alternatives
    }

    public var description: String { raw }

    /// True when the range places no upper or lower bound on the version.
    public var isUnbounded: Bool {
        alternatives.contains { $0.isEmpty }
    }

    public func contains(_ version: SemanticVersion) -> Bool {
        alternatives.contains { set in set.allSatisfy { $0.contains(version) } }
    }

    // MARK: - Parsing

    private static func parse(clause: String) -> [Comparator]? {
        let trimmed = clause.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        if trimmed == "*" || trimmed.lowercased() == "x" { return [] }

        if let hyphenated = parseHyphen(trimmed) { return hyphenated }

        var pieces: [String] = []
        for token in trimmed.split(whereSeparator: { $0 == " " || $0 == "\t" }) {
            let text = String(token)
            // ">= 20.12" is one comparator with a space in it.
            if [">=", "<=", ">", "<", "=", "^", "~", "~>"].contains(text) {
                pieces.append(text)
                continue
            }
            if let last = pieces.last, [">=", "<=", ">", "<", "=", "^", "~", "~>"].contains(last) {
                pieces[pieces.count - 1] = last + text
            } else {
                pieces.append(text)
            }
        }

        var comparators: [Comparator] = []
        for piece in pieces {
            guard let parsed = parseComparator(piece) else { return nil }
            comparators.append(contentsOf: parsed)
        }
        return comparators
    }

    /// `1.2.3 - 2.3.4` is inclusive at both ends.
    private static func parseHyphen(_ text: String) -> [Comparator]? {
        let parts = text.components(separatedBy: " - ")
        guard parts.count == 2 else { return nil }
        guard let lower = Partial(parts[0]), let upper = Partial(parts[1]) else { return nil }

        var comparators = [Comparator(.greaterOrEqual, lower.floor)]
        if upper.isComplete {
            comparators.append(Comparator(.lessOrEqual, upper.floor))
        } else {
            comparators.append(Comparator(.less, upper.ceiling))
        }
        return comparators
    }

    private static func parseComparator(_ token: String) -> [Comparator]? {
        var text = token.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return nil }
        if text == "*" || text.lowercased() == "x" { return [] }

        if text.hasPrefix("^") {
            guard let partial = Partial(String(text.dropFirst())) else { return nil }
            return caret(partial)
        }

        if text.hasPrefix("~") {
            var body = String(text.dropFirst())
            if body.hasPrefix(">") { body.removeFirst() }
            guard let partial = Partial(body) else { return nil }
            return tilde(partial)
        }

        var comparison: Comparator.Comparison = .equal
        if text.hasPrefix(">=") {
            comparison = .greaterOrEqual
            text.removeFirst(2)
        } else if text.hasPrefix("<=") {
            comparison = .lessOrEqual
            text.removeFirst(2)
        } else if text.hasPrefix(">") {
            comparison = .greater
            text.removeFirst()
        } else if text.hasPrefix("<") {
            comparison = .less
            text.removeFirst()
        } else if text.hasPrefix("=") {
            comparison = .equal
            text.removeFirst()
        }

        guard let partial = Partial(text) else { return nil }

        switch comparison {
        case .equal:
            if partial.isComplete {
                return [Comparator(.equal, partial.floor)]
            }
            // A bare partial means the whole series: 22 → 22.x.
            return [Comparator(.greaterOrEqual, partial.floor), Comparator(.less, partial.ceiling)]
        case .greaterOrEqual:
            return [Comparator(.greaterOrEqual, partial.floor)]
        case .greater:
            // `>1.2` means 1.3.0 and up, not 1.2.1 and up.
            return partial.isComplete
                ? [Comparator(.greater, partial.floor)]
                : [Comparator(.greaterOrEqual, partial.ceiling)]
        case .lessOrEqual:
            return partial.isComplete
                ? [Comparator(.lessOrEqual, partial.floor)]
                : [Comparator(.less, partial.ceiling)]
        case .less:
            return [Comparator(.less, partial.floor)]
        }
    }

    /// `^1.2.3` → `>=1.2.3 <2.0.0`; `^0.2.3` → `<0.3.0`; `^0.0.3` → `<0.0.4`.
    private static func caret(_ partial: Partial) -> [Comparator]? {
        guard let major = partial.major else { return nil }
        let lower = Comparator(.greaterOrEqual, partial.floor)

        if major > 0 {
            return [lower, Comparator(.less, SemanticVersion(major: major + 1, minor: 0, patch: 0))]
        }
        guard let minor = partial.minor else {
            return [lower, Comparator(.less, SemanticVersion(major: 1, minor: 0, patch: 0))]
        }
        if minor > 0 {
            return [lower, Comparator(.less, SemanticVersion(major: 0, minor: minor + 1, patch: 0))]
        }
        guard let patch = partial.patch else {
            return [lower, Comparator(.less, SemanticVersion(major: 0, minor: 1, patch: 0))]
        }
        return [lower, Comparator(.less, SemanticVersion(major: 0, minor: 0, patch: patch + 1))]
    }

    /// `~1.2.3` → `>=1.2.3 <1.3.0`; `~1` → `<2.0.0`.
    private static func tilde(_ partial: Partial) -> [Comparator]? {
        guard let major = partial.major else { return nil }
        let lower = Comparator(.greaterOrEqual, partial.floor)

        if let minor = partial.minor {
            return [lower, Comparator(.less, SemanticVersion(major: major, minor: minor + 1, patch: 0))]
        }
        return [lower, Comparator(.less, SemanticVersion(major: major + 1, minor: 0, patch: 0))]
    }

    /// A version written to some precision, so `22` can stand for `22.x` and
    /// `20.12` for `20.12.x`.
    private struct Partial {
        let major: Int?
        let minor: Int?
        let patch: Int?

        init?(_ text: String) {
            var body = text.trimmingCharacters(in: .whitespaces)
            if body.hasPrefix("v") || body.hasPrefix("V") { body.removeFirst() }
            guard !body.isEmpty else { return nil }

            let parts = body.split(separator: ".", omittingEmptySubsequences: false)
            guard parts.count <= 3 else { return nil }

            var numbers: [Int?] = []
            var sawWildcard = false
            for part in parts {
                let piece = String(part).lowercased()
                if piece == "*" || piece == "x" {
                    sawWildcard = true
                    numbers.append(nil)
                    continue
                }
                // A digit after a wildcard ("1.x.3") is not a valid range.
                if sawWildcard { return nil }
                guard let number = Int(piece), number >= 0 else { return nil }
                numbers.append(number)
            }

            guard let first = numbers.first, first != nil else { return nil }
            major = first
            minor = numbers.count > 1 ? numbers[1] : nil
            patch = numbers.count > 2 ? numbers[2] : nil
        }

        var isComplete: Bool {
            major != nil && minor != nil && patch != nil
        }

        var floor: SemanticVersion {
            SemanticVersion(major: major ?? 0, minor: minor ?? 0, patch: patch ?? 0)
        }

        /// The exclusive bound implied by the precision written: `1.2` → 1.3.0.
        var ceiling: SemanticVersion {
            guard let major else { return SemanticVersion(major: Int.max, minor: 0, patch: 0) }
            guard let minor else { return SemanticVersion(major: major + 1, minor: 0, patch: 0) }
            return SemanticVersion(major: major, minor: minor + 1, patch: 0)
        }
    }
}
