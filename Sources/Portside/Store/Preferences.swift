import Foundation
import Combine

/// User settings, persisted in UserDefaults and published for the UI.
final class Preferences: ObservableObject {
    private enum Key {
        static let refreshInterval = "portside.refreshInterval"
        static let groupByProject = "portside.groupByProject"
        static let showSystemListeners = "portside.showSystemListeners"
        static let openTargetPath = "portside.openTargetPath"
        static let extraScanRoots = "portside.extraScanRoots"
        static let appearance = "portside.appearance"
    }

    private let defaults: UserDefaults

    @Published var refreshInterval: Double {
        didSet { defaults.set(refreshInterval, forKey: Key.refreshInterval) }
    }

    @Published var groupByProject: Bool {
        didSet { defaults.set(groupByProject, forKey: Key.groupByProject) }
    }

    @Published var showSystemListeners: Bool {
        didSet { defaults.set(showSystemListeners, forKey: Key.showSystemListeners) }
    }

    /// Bundle path of the browser to open URLs in. Empty means the system default.
    @Published var openTargetPath: String {
        didSet { defaults.set(openTargetPath, forKey: Key.openTargetPath) }
    }

    /// Extra folders to search for startable projects, on top of the defaults.
    @Published var extraScanRoots: [String] {
        didSet { defaults.set(extraScanRoots, forKey: Key.extraScanRoots) }
    }

    /// Light, dark, or whatever macOS is using.
    @Published var appearance: AppearanceMode {
        didSet { defaults.set(appearance.rawValue, forKey: Key.appearance) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults

        let storedInterval = defaults.double(forKey: Key.refreshInterval)
        self.refreshInterval = storedInterval > 0 ? storedInterval : 2

        if defaults.object(forKey: Key.groupByProject) == nil {
            self.groupByProject = true
        } else {
            self.groupByProject = defaults.bool(forKey: Key.groupByProject)
        }

        self.showSystemListeners = defaults.bool(forKey: Key.showSystemListeners)
        self.openTargetPath = defaults.string(forKey: Key.openTargetPath) ?? ""
        self.extraScanRoots = defaults.stringArray(forKey: Key.extraScanRoots) ?? []
        self.appearance = AppearanceMode(
            rawValue: defaults.string(forKey: Key.appearance) ?? ""
        ) ?? .system
    }

    /// Everything discovery should search: the standard locations, each with the
    /// depth budget it was defined with, plus anything the user added, with
    /// duplicates removed and missing folders dropped.
    ///
    /// Roots keep their depth here rather than being flattened to strings: the
    /// home folder is deliberately shallower than the named folders, and
    /// rebuilding them from paths alone would silently give every root the same
    /// budget.
    var scanRoots: [ProjectScanner.Root] {
        var seen: Set<String> = []
        var roots: [ProjectScanner.Root] = []

        let candidates = ProjectScanner.defaultRoots()
            + extraScanRoots.map { ProjectScanner.Root(path: $0, depth: 4) }

        for root in candidates {
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: root.path, isDirectory: &isDirectory),
                  isDirectory.boolValue else { continue }
            guard seen.insert(PathTools.canonical(root.path).lowercased()).inserted else { continue }
            roots.append(root)
        }

        return roots
    }
}
