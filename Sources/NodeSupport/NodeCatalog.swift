import Foundation

/// The published Node releases and which one a requirement resolves to.
///
/// `nodejs.org/dist/index.json` is the same index nvm and fnm read, so the app
/// never carries a hardcoded list that goes stale.
public enum NodeCatalog {
    public struct Release: Identifiable, Equatable, Sendable {
        public let version: SemanticVersion
        /// The LTS codename ("Jod"), or nil for a Current release.
        public let lts: String?
        public let files: [String]

        public var id: String { version.description }
        public var isLTS: Bool { lts != nil }

        public init(version: SemanticVersion, lts: String?, files: [String]) {
            self.version = version
            self.lts = lts
            self.files = files
        }

        public var displayVersion: String { "v\(version.description)" }

        /// The index lists platforms as `osx-arm64-tar`, `osx-x64-tar`, …
        public func supports(_ architecture: String) -> Bool {
            files.contains("osx-\(architecture)-tar")
        }

        public func archiveName(_ architecture: String) -> String {
            "node-v\(version.description)-darwin-\(architecture).tar.gz"
        }

        public func archiveURL(_ architecture: String) -> URL {
            URL(string: "https://nodejs.org/dist/v\(version.description)/\(archiveName(architecture))")!
        }

        public var checksumURL: URL {
            URL(string: "https://nodejs.org/dist/v\(version.description)/SHASUMS256.txt")!
        }

        public func directoryName(_ architecture: String) -> String {
            "node-v\(version.description)-darwin-\(architecture)"
        }
    }

    public static let indexURL = URL(string: "https://nodejs.org/dist/index.json")!

    /// The architecture of the running slice of the app, which is also the
    /// build of Node that can execute on this Mac.
    public static var architecture: String {
        #if arch(arm64)
        return "arm64"
        #else
        return "x64"
        #endif
    }

    public static func releases(session: URLSession = .shared) async throws -> [Release] {
        var request = URLRequest(url: indexURL)
        request.timeoutInterval = 30
        request.cachePolicy = .reloadRevalidatingCacheData

        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw NodeInstallError.download("nodejs.org answered \(http.statusCode) for its release list.")
        }

        guard let entries = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            throw NodeInstallError.download("The Node release list was not readable.")
        }

        return entries.compactMap { entry in
            guard let raw = entry["version"] as? String,
                  let version = SemanticVersion(raw),
                  version.prerelease == nil else { return nil }
            // `lts` is `false` for Current releases and a codename for LTS ones.
            let lts = entry["lts"] as? String
            let files = entry["files"] as? [String] ?? []
            return Release(version: version, lts: lts, files: files)
        }
    }

    /// Picks the release to install: the newest LTS that satisfies the range,
    /// falling back to the newest Current release when only one of those can.
    ///
    /// LTS by default because a dev server should get the boring version, and
    /// because installers and native modules lag behind Current.
    public static func choose(
        from releases: [Release],
        matching range: VersionRange,
        architecture: String = NodeCatalog.architecture
    ) -> Release? {
        let candidates = releases.filter {
            $0.supports(architecture) && range.contains($0.version)
        }
        guard !candidates.isEmpty else { return nil }

        if let lts = candidates.filter(\.isLTS).max(by: { $0.version < $1.version }) {
            return lts
        }
        return candidates.max(by: { $0.version < $1.version })
    }
}
