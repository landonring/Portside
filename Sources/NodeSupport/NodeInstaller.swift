import Foundation
import CryptoKit

/// Errors the Node installer can report, phrased for the sheet.
public enum NodeInstallError: LocalizedError, Equatable {
    case download(String)
    case checksum(expected: String, actual: String)
    case extract(String)
    case verify(String)
    case noMatch(String)
    case cancelled

    public var errorDescription: String? {
        switch self {
        case .download(let message):
            return message
        case .checksum:
            return "The download did not match the SHA-256 nodejs.org publishes, so it was thrown away and nothing was installed."
        case .extract(let message):
            return message
        case .verify(let message):
            return "The new Node did not run after unpacking (\(message))."
        case .noMatch(let range):
            return "No published Node release satisfies \(range)."
        case .cancelled:
            return "Cancelled."
        }
    }
}

/// A Node version Portside installed and owns.
public struct NodeRuntime: Identifiable, Equatable, Sendable {
    public let version: SemanticVersion
    public let directory: URL

    public init(version: SemanticVersion, directory: URL) {
        self.version = version
        self.directory = directory
    }

    public var id: String { version.description }
    public var displayVersion: String { "v\(version.description)" }
    public var binDirectory: String { directory.appendingPathComponent("bin").path }
}

/// Downloads, verifies and unpacks official Node builds into Application
/// Support. Nothing outside that folder is touched, so a managed Node never
/// replaces the one the rest of the Mac uses.
public enum NodeInstaller {
    public enum Phase: Equatable, Sendable {
        case downloading(received: Int64, total: Int64)
        case verifying
        case installing
    }

    // MARK: - Locations

    public static var rootDirectory: URL {
        let base = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first ?? URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Library/Application Support", isDirectory: true)

        return base
            .appendingPathComponent("Portside", isDirectory: true)
            .appendingPathComponent("node", isDirectory: true)
    }

    public static func installedRuntimes() -> [NodeRuntime] {
        let manager = FileManager.default
        let entries = (try? manager.contentsOfDirectory(
            at: rootDirectory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )) ?? []

        return entries.compactMap { url in
            let name = url.lastPathComponent
            guard name.hasPrefix("v"),
                  let version = SemanticVersion(String(name.dropFirst())),
                  manager.isExecutableFile(atPath: url.appendingPathComponent("bin/node").path) else {
                return nil
            }
            return NodeRuntime(version: version, directory: url)
        }
        .sorted { $0.version > $1.version }
    }

    public static func size(of runtime: NodeRuntime) -> Int64 {
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileAllocatedSizeKey, .fileSizeKey]
        guard let walker = FileManager.default.enumerator(
            at: runtime.directory,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles]
        ) else { return 0 }

        var total: Int64 = 0
        for case let url as URL in walker {
            guard let values = try? url.resourceValues(forKeys: Set(keys)),
                  values.isRegularFile == true else { continue }
            total += Int64(values.fileAllocatedSize ?? values.fileSize ?? 0)
        }
        return total
    }

    public static func remove(_ runtime: NodeRuntime) throws {
        try FileManager.default.removeItem(at: runtime.directory)
    }

    // MARK: - Install

    public static func install(
        _ release: NodeCatalog.Release,
        architecture: String = NodeCatalog.architecture,
        progress: @escaping @Sendable (Phase) -> Void
    ) async throws -> NodeRuntime {
        let manager = FileManager.default
        let work = manager.temporaryDirectory
            .appendingPathComponent("portside-node-\(UUID().uuidString)", isDirectory: true)
        try manager.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: work) }

        // 1. Download to a scratch folder.
        let archive = work.appendingPathComponent(release.archiveName(architecture))
        try await download(release.archiveURL(architecture), to: archive) { received, total in
            progress(.downloading(received: received, total: total))
        }
        guard manager.fileExists(atPath: archive.path) else {
            throw NodeInstallError.download("The download finished without a file.")
        }

        // Cancelling must stop the work, not just hide the sheet: every phase
        // boundary checks before touching the disk again.
        try Task.checkCancellation()

        // 2. Check it against the checksum the Node project publishes.
        progress(.verifying)
        let expected = try await publishedChecksum(for: release, fileName: archive.lastPathComponent)
        let actual = try sha256(of: archive)
        guard actual.caseInsensitiveCompare(expected) == .orderedSame else {
            throw NodeInstallError.checksum(expected: expected, actual: actual)
        }

        try Task.checkCancellation()

        // 3. Unpack next to the download, then move the release into place in
        // one step so an interrupted install never leaves half a runtime.
        progress(.installing)
        let unpacked = work.appendingPathComponent("unpacked", isDirectory: true)
        try manager.createDirectory(at: unpacked, withIntermediateDirectories: true)
        try unpack(archive, into: unpacked)

        let extracted = unpacked.appendingPathComponent(release.directoryName(architecture))
        guard manager.isExecutableFile(atPath: extracted.appendingPathComponent("bin/node").path) else {
            throw NodeInstallError.extract("The Node archive did not contain a runnable node binary.")
        }

        try Task.checkCancellation()

        try manager.createDirectory(at: rootDirectory, withIntermediateDirectories: true)
        let destination = rootDirectory.appendingPathComponent("v\(release.version.description)", isDirectory: true)
        if manager.fileExists(atPath: destination.path) {
            try manager.removeItem(at: destination)
        }
        try manager.moveItem(at: extracted, to: destination)
        // Past this point the runtime is committed; a cancel from here on simply
        // leaves a working install, which the caller can reuse.

        let runtime = NodeRuntime(version: release.version, directory: destination)

        // 4. Prove it runs before telling the app it succeeded.
        let reported = (try? versionString(of: runtime))?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard reported == release.displayVersion else {
            try? manager.removeItem(at: destination)
            throw NodeInstallError.verify(reported ?? "no output")
        }

        return runtime
    }

    /// Runs `node --version` from an installed runtime.
    public static func versionString(of runtime: NodeRuntime) throws -> String {
        let process = Process()
        process.executableURL = runtime.directory.appendingPathComponent("bin/node")
        process.arguments = ["--version"]

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice

        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        guard process.terminationStatus == 0 else {
            throw NodeInstallError.verify("node exited \(process.terminationStatus)")
        }
        return String(decoding: data, as: UTF8.self)
    }

    // MARK: - Network

    private static func publishedChecksum(for release: NodeCatalog.Release, fileName: String) async throws -> String {
        var request = URLRequest(url: release.checksumURL)
        request.timeoutInterval = 30
        request.cachePolicy = .reloadRevalidatingCacheData

        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw NodeInstallError.download("nodejs.org answered \(http.statusCode) for the checksum file.")
        }
        guard let text = String(data: data, encoding: .utf8) else {
            throw NodeInstallError.download("The Node checksum file was not readable.")
        }

        for line in text.split(separator: "\n") {
            let fields = line.split(separator: " ", omittingEmptySubsequences: true)
            guard fields.count >= 2 else { continue }
            // Lines are "hash  filename" or "hash *filename".
            let name = fields[1].trimmingCharacters(in: CharacterSet(charactersIn: "*"))
            if name == fileName { return String(fields[0]) }
        }

        throw NodeInstallError.download("The Node checksum file did not list \(fileName), so the download could not be verified.")
    }

    private static func download(
        _ url: URL,
        to destination: URL,
        progress: @escaping @Sendable (Int64, Int64) -> Void
    ) async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 60
        configuration.timeoutIntervalForResource = 900
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.urlCache = nil

        let delegate = DownloadDelegate(destination: destination, progress: progress)
        let session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        let task = session.downloadTask(with: URLRequest(url: url))
        let box = TaskBox(task)

        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                delegate.attach(continuation)
                task.resume()
            }
        } onCancel: {
            box.cancel()
        }
    }

    /// Holds the URLSession task for the cancellation handler, which runs on an
    /// arbitrary thread.
    private final class TaskBox: @unchecked Sendable {
        private let task: URLSessionDownloadTask

        init(_ task: URLSessionDownloadTask) { self.task = task }
        func cancel() { task.cancel() }
    }

    private final class DownloadDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
        private let destination: URL
        private let progress: @Sendable (Int64, Int64) -> Void

        private let lock = NSLock()
        private var continuation: CheckedContinuation<Void, Error>?
        private var moved = false
        private var moveFailure: Error?
        private var lastPercent = -1

        init(destination: URL, progress: @escaping @Sendable (Int64, Int64) -> Void) {
            self.destination = destination
            self.progress = progress
        }

        func attach(_ continuation: CheckedContinuation<Void, Error>) {
            lock.lock()
            self.continuation = continuation
            lock.unlock()
        }

        private func finish(_ result: Result<Void, Error>) {
            lock.lock()
            let pending = continuation
            continuation = nil
            lock.unlock()

            pending?.resume(with: result)
        }

        func urlSession(
            _ session: URLSession,
            downloadTask: URLSessionDownloadTask,
            didWriteData bytesWritten: Int64,
            totalBytesWritten: Int64,
            totalBytesExpectedToWrite: Int64
        ) {
            guard totalBytesExpectedToWrite > 0 else { return }

            let percent = Int(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite) * 100)
            lock.lock()
            let changed = percent != lastPercent
            if changed { lastPercent = percent }
            lock.unlock()

            // One update per percent: a callback per chunk would redraw the bar
            // thousands of times during a 50 MB download.
            if changed {
                progress(totalBytesWritten, totalBytesExpectedToWrite)
            }
        }

        func urlSession(
            _ session: URLSession,
            downloadTask: URLSessionDownloadTask,
            didFinishDownloadingTo location: URL
        ) {
            // The file at `location` is deleted as soon as this returns.
            do {
                let manager = FileManager.default
                if manager.fileExists(atPath: destination.path) {
                    try manager.removeItem(at: destination)
                }
                try manager.moveItem(at: location, to: destination)

                lock.lock()
                moved = true
                lock.unlock()
            } catch {
                lock.lock()
                moveFailure = error
                lock.unlock()
            }
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            lock.lock()
            let moveFailure = self.moveFailure
            let moved = self.moved
            lock.unlock()

            if let error {
                let nsError = error as NSError
                if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled {
                    finish(.failure(NodeInstallError.cancelled))
                } else {
                    finish(.failure(NodeInstallError.download(error.localizedDescription)))
                }
                return
            }
            if let moveFailure {
                finish(.failure(NodeInstallError.download(moveFailure.localizedDescription)))
                return
            }
            guard moved else {
                finish(.failure(NodeInstallError.download("The download finished without a file.")))
                return
            }
            finish(.success(()))
        }
    }

    // MARK: - Disk helpers

    private static func unpack(_ archive: URL, into directory: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        process.arguments = ["-xzf", archive.path, "-C", directory.path]

        let errorPipe = Pipe()
        process.standardOutput = FileHandle.nullDevice
        process.standardError = errorPipe
        process.standardInput = FileHandle.nullDevice

        try process.run()
        let data = errorPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        guard process.terminationStatus == 0 else {
            let message = String(decoding: data, as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            throw NodeInstallError.extract(
                message.isEmpty ? "The Node archive could not be unpacked." : "The Node archive could not be unpacked: \(message)"
            )
        }
    }

    /// Streams the file through SHA-256, so a 50 MB download never has to sit in
    /// memory as one `Data`.
    private static func sha256(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }

        var hasher = SHA256()
        while true {
            let chunk = handle.readData(ofLength: 1 << 20)
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }

        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
