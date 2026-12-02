import SwiftUI
import AppKit

/// The single window: the system surface, sidebar and detail, plus the one place
/// where stopping a service is confirmed.
struct MainWindow: View {
    @EnvironmentObject private var store: ServiceStore
    @EnvironmentObject private var runner: ServerRunner
    @EnvironmentObject private var preferences: Preferences
    @EnvironmentObject private var monitor: ResourceMonitor
    @EnvironmentObject private var share: ShareManager
    @EnvironmentObject private var node: NodeManager
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        ZStack {
            AppBackground()

            HSplitView {
                ServiceList(
                    onStop: requestStop,
                    onStart: startProject,
                    onRescan: rescan,
                    onOpenSettings: openSettings
                )
                .frame(minWidth: 280, idealWidth: 320, maxWidth: 380)

                DetailPane(
                    onStopService: requestStop,
                    onStartProject: startProject,
                    onStopProject: stopProject,
                    onRescan: rescan
                )
                .frame(minWidth: 460, maxWidth: .infinity)
            }
            .background(Color.clear)
        }
        .frame(minWidth: 880, minHeight: 580)
        .tint(Palette.accent)
        // Pass-through: it only needs the window, not the mouse.
        .background(WindowConfigurator().allowsHitTesting(false))
        .onChange(of: preferences.refreshInterval) { _ in
            store.startPolling()
        }
        .onChange(of: preferences.showSystemListeners) { _ in
            Task { await store.refresh() }
        }
        .onChange(of: preferences.extraScanRoots) { _ in
            // Adding a folder in Settings should show its projects without
            // making the user discover ⇧⌘R first.
            rescan()
        }
        .onChange(of: store.services) { services in
            monitor.track(services.map(\.pid))
            share.prune(activeIDs: Set(services.map(\.id)))
        }
        .onAppear {
            monitor.track(store.services.map(\.pid))
        }
        .sheet(item: $node.prompt) { prompt in
            NodeInstallSheet(prompt: prompt) { binDirectory in
                node.prompt = nil
                launch(prompt.project, nodeBin: binDirectory)
            }
            .environmentObject(node)
        }
    }

    // MARK: - Projects

    private func startProject(_ project: RunnableProject) {
        Task { await prepareStart(project) }
    }

    /// Checks the project's Node requirement before the command runs.
    ///
    /// A failed check never blocks the start: if the release list cannot be
    /// reached, the project runs on whatever Node the Mac already has and the
    /// footer says why.
    private func prepareStart(_ project: RunnableProject) async {
        switch await node.prepareStart(for: project) {
        case .use(let binDirectory):
            launch(project, nodeBin: binDirectory)
        case .ask(let prompt):
            node.present(prompt)
        case .unavailable(let message):
            launch(project, nodeBin: nil, announcement: message)
        }
    }

    private func launch(
        _ project: RunnableProject,
        nodeBin: String?,
        announcement: String? = nil
    ) {
        runner.start(project, nodeBin: nodeBin)
        store.select(project)

        if let announcement {
            store.reportStatus(announcement)
        } else if let nodeBin, let runtime = node.runtime(forBinDirectory: nodeBin) {
            store.reportStatus("Starting \(project.name) with Node \(runtime.displayVersion)…")
        } else {
            store.reportStatus("Starting \(project.name)…")
        }

        Task {
            // Two looks, because a project can die on the way up or just after
            // the "running" label appears. The failure box keeps the manual
            // Install Node button for anything slower than this.
            for delay in [2_400_000_000, 3_600_000_000] as [UInt64] {
                try? await Task.sleep(nanoseconds: delay)
                await store.refresh()

                guard nodeBin == nil, case .failed = runner.state(for: project) else { continue }
                await node.offerRepair(for: project, log: ServerRunner.logTail(for: project, lines: 40))
                return
            }
        }
    }

    private func stopProject(_ project: RunnableProject) {
        runner.stop(project)
        store.reportStatus("Stopped \(project.name).")

        Task {
            try? await Task.sleep(nanoseconds: 900_000_000)
            await store.refresh()
        }
    }

    private func rescan() {
        Task { await store.rescanProjects() }
    }

    private func openSettings() {
        // A real window with an id, not the `Settings` scene: the scene's only
        // opener before macOS 14 is a responder-chain selector, and in this app
        // it silently did nothing when the gear was clicked.
        openWindow(id: SettingsWindow.identifier)
    }

    // MARK: - Stopping services

    private func requestStop(_ service: Service) {
        if let reason = ServiceTerminator.guardReason(pid: service.pid) {
            store.reportStatus(reason)
            return
        }

        guard confirmStop(service) else { return }
        performStop(service)
    }

    /// Two explicit confirmations, both native modals.
    ///
    /// Deliberately not SwiftUI alerts: two of those on one view can drop the
    /// second presentation, and attaching a sheet to a window that is still
    /// dismissing can silently do nothing. Either failure would leave the app's
    /// only destructive action doing nothing at all. `runModal()` has neither
    /// problem, and it removes every piece of presentation state.
    private func confirmStop(_ service: Service) -> Bool {
        let first = NSAlert()
        first.alertStyle = .warning
        first.messageText = "Stop \(service.displayName)?"

        var detail = "Port \(service.port) will receive SIGTERM, then SIGKILL after two seconds."
        if service.project == nil {
            detail += " This process is running outside a detected project folder."
        }
        first.informativeText = detail
        first.addButton(withTitle: service.project == nil ? "Continue…" : "Stop")
        first.addButton(withTitle: "Cancel")

        guard first.runModal() == .alertFirstButtonReturn else { return false }

        // Anything outside a project gets a second, blunter confirmation: the
        // port may belong to an application rather than a dev server.
        guard service.project == nil else { return true }

        let second = NSAlert()
        second.alertStyle = .critical
        second.messageText = "Not a dev project"
        second.informativeText = "\(service.processName) on port \(service.port) is not running from a project folder. Stopping it may interrupt an application you are using."
        second.addButton(withTitle: "Stop Anyway")
        second.addButton(withTitle: "Cancel")

        return second.runModal() == .alertFirstButtonReturn
    }

    private func performStop(_ service: Service) {
        let pid = service.pid
        let name = service.displayName

        // The listener is killed directly, so its parent shell exits non-zero.
        // Tell the runner first, or every normal stop would look like a crash —
        // and would feed the Node-repair path a failure that never happened.
        if let path = service.project?.path {
            runner.relinquish(path: path)
        }

        Task {
            let outcome = await Task.detached(priority: .userInitiated) {
                ServiceTerminator.terminate(pid: pid)
            }.value

            switch outcome {
            case .terminated:
                store.reportStatus("\(name) stopped.")
            case .forceKilled:
                store.reportStatus("\(name) ignored SIGTERM and was force killed.")
            case .refused(let reason):
                store.reportStatus(reason)
            case .failed(let message):
                store.reportStatus("Could not stop \(name): \(message)")
            case .stillRunning:
                store.reportStatus("\(name) is still running after SIGKILL.")
            }

            await store.refresh()
        }
    }
}
