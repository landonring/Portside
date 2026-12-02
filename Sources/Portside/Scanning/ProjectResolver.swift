import Foundation

/// Maps a working directory to the project containing it.
///
/// This is the piece `lsof` cannot give you: a socket belongs to a process, and
/// the process's working directory is what tells you *which repo* it belongs to.
final class ProjectResolver {
    static let shared = ProjectResolver()

    /// Marker files, most specific first. A directory matching any of these is
    /// treated as a project root.
    private static let manifestOrder = [
        "package.json",
        "deno.json", "deno.jsonc",
        "Cargo.toml",
        "pyproject.toml", "requirements.txt", "setup.py", "Pipfile", "manage.py",
        "go.mod",
        "Gemfile", "config.ru",
        "Package.swift",
        "pom.xml", "build.gradle", "build.gradle.kts",
        "composer.json"
    ]

    private struct CacheEntry {
        let project: Project?
        let stamp: Date
    }

    private var directoryCache: [String: CacheEntry] = [:]
    private var packageKindCache: [String: (kind: ProjectKind, modified: Date?)] = [:]
    private let lock = NSLock()
    private let cacheLifetime: TimeInterval = 20
    private let homePath = NSHomeDirectory()
    private let maximumDepth = 16

    private init() {}

    /// Whether `path` is the root of a Git working tree. A worktree's `.git` is
    /// a file and a clone's is a directory; both count.
    static func isRepositoryRoot(at path: String) -> Bool {
        FileManager.default.fileExists(atPath: (path as NSString).appendingPathComponent(".git"))
    }

    func project(forWorkingDirectory directory: String) -> Project? {
        guard !directory.isEmpty, directory.hasPrefix("/") else { return nil }

        lock.lock()
        if let entry = directoryCache[directory], Date().timeIntervalSince(entry.stamp) < cacheLifetime {
            lock.unlock()
            return entry.project
        }
        lock.unlock()

        let resolved = search(from: directory)

        lock.lock()
        directoryCache[directory] = CacheEntry(project: resolved, stamp: Date())
        if directoryCache.count > 800 { directoryCache.removeAll(keepingCapacity: true) }
        lock.unlock()

        return resolved
    }

    private func search(from directory: String) -> Project? {
        var current = directory
        var result: Project?

        for _ in 0..<maximumDepth {
            if let found = project(inDirectory: current) {
                result = found
                break
            }
            // Never climb above the user's home directory: a manifest in ~ is
            // almost always an accident, and above that is other people's stuff.
            if current == homePath || current == "/" { break }

            let parent = (current as NSString).deletingLastPathComponent
            if parent.isEmpty || parent == current { break }
            current = parent
        }

        return result
    }

    private func project(inDirectory directory: String) -> Project? {
        let fileManager = FileManager.default

        for manifest in Self.manifestOrder {
            let candidate = (directory as NSString).appendingPathComponent(manifest)
            guard fileManager.fileExists(atPath: candidate) else { continue }

            let kind = kindForManifest(manifest, at: candidate)
            let name = (directory as NSString).lastPathComponent
            return Project(path: directory, name: name.isEmpty ? directory : name, kind: kind)
        }

        if Self.isRepositoryRoot(at: directory) {
            let name = (directory as NSString).lastPathComponent
            return Project(path: directory, name: name.isEmpty ? directory : name, kind: .gitRepo)
        }

        return nil
    }

    private func kindForManifest(_ manifest: String, at path: String) -> ProjectKind {
        switch manifest {
        case "package.json":
            return nodeKind(at: path)
        case "deno.json", "deno.jsonc":
            return .deno
        case "Cargo.toml":
            return .rust
        case "pyproject.toml", "requirements.txt", "setup.py", "Pipfile", "manage.py":
            return .python
        case "go.mod":
            return .go
        case "Gemfile", "config.ru":
            return .ruby
        case "Package.swift":
            return .swift
        case "pom.xml", "build.gradle", "build.gradle.kts":
            return .java
        case "composer.json":
            return .php
        default:
            return .unknown
        }
    }

    /// Reads package.json to name the framework rather than just saying "Node".
    private func nodeKind(at path: String) -> ProjectKind {
        let attributes = try? FileManager.default.attributesOfItem(atPath: path)
        let modified = attributes?[.modificationDate] as? Date

        lock.lock()
        if let cached = packageKindCache[path], cached.modified == modified {
            lock.unlock()
            return cached.kind
        }
        lock.unlock()

        var kind = ProjectKind.node

        if let data = FileManager.default.contents(atPath: path),
           let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            var dependencies = Set<String>()
            if let list = object["dependencies"] as? [String: Any] {
                dependencies.formUnion(list.keys)
            }
            if let list = object["devDependencies"] as? [String: Any] {
                dependencies.formUnion(list.keys)
            }

            if dependencies.contains("next") {
                kind = .next
            } else if dependencies.contains("nuxt") || dependencies.contains("nuxt3") {
                kind = .nuxt
            } else if dependencies.contains("astro") {
                kind = .astro
            } else if dependencies.contains("@sveltejs/kit") || dependencies.contains("svelte") {
                kind = .svelte
            } else if dependencies.contains("vite") {
                kind = .vite
            } else if dependencies.contains("react-scripts") {
                kind = .reactScripts
            } else if dependencies.contains("expo") {
                kind = .expo
            }
        }

        lock.lock()
        packageKindCache[path] = (kind, modified)
        lock.unlock()

        return kind
    }
}
