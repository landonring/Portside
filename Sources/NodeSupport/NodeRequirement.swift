import Foundation

/// The Node version a project asks for, and where that ask came from.
public struct NodeRequirement: Equatable, Sendable {
    public enum Source: String, Equatable, Sendable {
        case nvmrc
        case nodeVersion
        case volta
        case engines
        case runtime
        /// No Node is installed at all, so the project's npm-based command has
        /// no version to compare against.
        case missing

        /// What the sheet says next to the requirement.
        public var label: String {
            switch self {
            case .nvmrc: return ".nvmrc"
            case .nodeVersion: return ".node-version"
            case .volta: return "package.json · volta"
            case .engines: return "package.json · engines.node"
            case .runtime: return "the error output"
            case .missing: return "no Node on this Mac"
            }
        }
    }

    /// The range as written, e.g. `>=20.12` or `22`.
    public let raw: String
    public let range: VersionRange
    public let source: Source

    public init?(raw: String, range: VersionRange?, source: Source) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let range else { return nil }
        self.raw = trimmed
        self.range = range
        self.source = source
    }

    public init?(raw: String, source: Source) {
        self.init(raw: raw, range: VersionRange(raw), source: source)
    }

    /// One sentence for the sheet: "Node 20.12 or newer".
    public var summary: String {
        if range.isUnbounded { return "a recent Node" }
        var text = raw
        if text.hasPrefix("v") || text.hasPrefix("V") { text.removeFirst() }
        if text.hasPrefix(">=") {
            return "Node \(text.dropFirst(2).trimmingCharacters(in: .whitespaces)) or newer"
        }
        if text.hasPrefix(">") {
            return "Node above \(text.dropFirst().trimmingCharacters(in: .whitespaces))"
        }
        if text.hasPrefix("^") || text.hasPrefix("~") {
            return "Node \(text.dropFirst().trimmingCharacters(in: .whitespaces)) or newer"
        }
        return "Node \(text)"
    }

    // MARK: - Declared requirements

    /// Reads `.nvmrc`, `.node-version`, or package.json (volta, then engines).
    /// The first one that yields a usable range wins: a developer who wrote a
    /// pin file meant it more than a broad `engines` hint.
    public static func detect(in directory: String) -> NodeRequirement? {
        let manager = FileManager.default

        func contents(_ name: String) -> String? {
            let path = (directory as NSString).appendingPathComponent(name)
            guard let data = manager.contents(atPath: path), data.count < 64_000 else { return nil }
            return String(decoding: data, as: UTF8.self)
        }

        if let text = contents(".nvmrc"), let requirement = pin(text, source: .nvmrc) {
            return requirement
        }
        if let text = contents(".node-version"), let requirement = pin(text, source: .nodeVersion) {
            return requirement
        }

        guard let text = contents("package.json"),
              let data = text.data(using: .utf8),
              let manifest = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }

        if let volta = manifest["volta"] as? [String: Any],
           let pinned = volta["node"] as? String,
           let requirement = NodeRequirement(raw: pinned, source: .volta) {
            return requirement
        }

        if let engines = manifest["engines"] as? [String: Any],
           let range = engines["node"] as? String,
           let requirement = NodeRequirement(raw: range, source: .engines) {
            return requirement
        }

        return nil
    }

    /// `.nvmrc` holds a version or an alias. Aliases we cannot resolve without
    /// nvm's own tables (a named LTS) fall back to "any current release".
    private static func pin(_ text: String, source: Source) -> NodeRequirement? {
        var line = text.split(separator: "\n").first.map(String.init) ?? ""
        if let hash = line.firstIndex(of: "#") {
            line = String(line[..<hash])
        }
        line = line.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !line.isEmpty else { return nil }

        if line == "system" { return nil }
        if line == "lts/*" || line.hasPrefix("lts/") {
            // A named alias (`lts/iron`) is a major version; an alias we do not
            // know still means "an LTS", which is any current release.
            let name = String(line.dropFirst(4))
            if name != "*", let major = ltsMajors[name] {
                return NodeRequirement(raw: "\(major)", source: source)
            }
            return NodeRequirement(raw: "lts", range: .any, source: source)
        }
        if line == "node" || line == "stable" || line == "latest" || line == "current" {
            return NodeRequirement(raw: "lts", range: .any, source: source)
        }

        var version = line
        if version.hasPrefix("v") { version.removeFirst() }
        guard version.range(
            of: #"^\d+(\.\d+){0,2}(\.(x|\*))?$"#,
            options: .regularExpression
        ) != nil else { return nil }

        return NodeRequirement(raw: version, source: source)
    }

    /// LTS codenames, so `lts/iron` in an `.nvmrc` pins Node 20 instead of
    /// meaning "whatever LTS is around". Codenames newer than this table fall
    /// back to any LTS rather than guessing.
    private static let ltsMajors: [String: Int] = [
        "argon": 4, "boron": 6, "carbon": 8, "dubnium": 10,
        "erbium": 12, "fermium": 14, "gallium": 16, "hydrogen": 18,
        "iron": 20, "jod": 22, "krypton": 24
    ]

    // MARK: - Runtime failures

    /// Node tells you what it wants when it refuses to run a tool, so a failed
    /// start is a second chance to detect the requirement. Only messages that
    /// name a concrete minimum are used; anything vaguer is ignored rather than
    /// offering an upgrade that may not help.
    public static func inferred(fromLog text: String) -> NodeRequirement? {
        guard !text.isEmpty else { return nil }

        var minimums: [SemanticVersion] = []
        var ranges: [String] = []

        for pattern in minimumPatterns {
            guard let expression = try? NSRegularExpression(
                pattern: pattern,
                options: [.caseInsensitive, .dotMatchesLineSeparators]
            ) else { continue }

            let range = NSRange(text.startIndex..<text.endIndex, in: text)
            for match in expression.matches(in: text, range: range) {
                guard match.numberOfRanges > 1,
                      let captured = Range(match.range(at: 1), in: text) else { continue }
                if let version = SemanticVersion(String(text[captured])) {
                    minimums.append(version)
                }
            }
        }

        for pattern in rangePatterns {
            guard let expression = try? NSRegularExpression(
                pattern: pattern,
                options: [.caseInsensitive, .dotMatchesLineSeparators]
            ) else { continue }

            let range = NSRange(text.startIndex..<text.endIndex, in: text)
            for match in expression.matches(in: text, range: range) {
                guard match.numberOfRanges > 1,
                      let captured = Range(match.range(at: 1), in: text) else { continue }
                let candidate = String(text[captured]).trimmingCharacters(in: .whitespaces)
                if VersionRange(candidate) != nil {
                    ranges.append(candidate)
                }
            }
        }

        if let strictest = minimums.max() {
            return NodeRequirement(raw: ">=\(strictest)", source: .runtime)
        }
        if let declared = ranges.first {
            return NodeRequirement(raw: declared, source: .runtime)
        }

        // A builtin that exists only in newer Node: `node:util`'s `styleText`
        // arrived in 20.12, and is the usual reason a 20.9 Mac cannot run a
        // current Vite or Rolldown.
        if text.range(of: #"export named .{0,3}styleText"#, options: .regularExpression) != nil {
            return NodeRequirement(raw: ">=20.12.0", source: .runtime)
        }

        return nil
    }

    /// Messages that name a minimum version, most specific first.
    private static let minimumPatterns = [
        #"requires Node\.js version (\d+(?:\.\d+){0,2})\+"#,
        #"Node\.js version >= ?v?(\d+(?:\.\d+){0,2})"#,
        #"Node\.js version (\d+(?:\.\d+){0,2})\+ (?:is )?(?:now )?required"#,
        #"(?:requires|needs) Node(?:\.js)? (?:version )?(?:>= ?)?v?(\d+(?:\.\d+){0,2})\+?"#
    ]

    /// `required: { node: '^20.19.0 || >=22.12.0' }` from npm's engine check.
    private static let rangePatterns = [
        #"required:\s*\{\s*node:\s*['"]([^'"]+)['"]"#
    ]
}
