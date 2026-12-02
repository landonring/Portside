<p align="center">
  <img src="Sources/Portside/Resources/icon-1024.png" alt="Portside app icon" width="128">
</p>

<h1 align="center">Portside</h1>

<p align="center">
  <a href="https://github.com/landonring/Portside/releases/latest"><img src="https://img.shields.io/badge/download-latest-2ea44f?style=for-the-badge" alt="Download the latest release"></a>
  <img src="https://img.shields.io/badge/macOS-13%2B-1f6feb?style=for-the-badge" alt="Requires macOS 13 or later">
  <img src="https://img.shields.io/badge/binary-universal-8b949e?style=for-the-badge" alt="Universal binary">
  <img src="https://img.shields.io/badge/dependencies-none-brightgreen?style=for-the-badge" alt="No external dependencies">
</p>

<p align="center">
  <strong>Every local service on your Mac, grouped by the project it belongs to.</strong><br>
  One window instead of the <code>lsof</code> → PID → guess-the-folder loop.
</p>

<p align="center">
  <sub><a href="#install">Install</a> · <a href="#features">Features</a> · <a href="#interface-tour">Interface Tour</a> · <a href="#troubleshooting">Troubleshooting</a> · <a href="#building-from-source">Build</a></sub>
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/running-service-dark.png">
    <img src="docs/screenshots/running-service.png" alt="Portside's main window with a running Vite service selected: the project and port in the sidebar, live CPU, GPU, memory and uptime tiles, a Wi-Fi share card, and the service's address, process and folder" width="100%">
  </picture>
</p>

<p align="center"><sub>A running service: live CPU, memory and uptime, a Wi-Fi share link, and one Open button.</sub></p>

---

## Why Portside

You start a dev server, forget which terminal it is in, and later need to know what is holding port 3000. `lsof` gives you a PID, `ps` gives you a path, and then you guess which folder it came from.

Portside answers that in one window — and starts the services you have not launched yet. It enumerates every listening TCP socket, walks each process's working directory up to the nearest manifest (`package.json`, `Cargo.toml`, `go.mod`, `pyproject.toml`, `Gemfile`, `Package.swift`, and others), and shows the result as **project → port → health**.

The mapping comes from the kernel through `libproc`, not from parsing `lsof`, so a refresh costs milliseconds rather than a subprocess.

- No external dependencies — no Homebrew, Sparkle, or helper binaries.
- About 2.4 MB, universal for Apple silicon and Intel.
- Everything runs locally — no backend service, no telemetry, analytics, or accounts.
- No special permissions: no Accessibility, Screen Recording, or Full Disk Access.

## Install

```bash
curl -fsSL https://github.com/landonring/Portside/releases/latest/download/install.sh \
  | bash
```

That is the entire installation. It installs to `/Applications` when that is writable and falls back to `~/Applications`; use `--prefix DIR` to choose another location.

<details>
<summary><strong>What the installer does</strong></summary>

1. Downloads the release zip from GitHub Releases.
2. Validates it against `SHA256SUMS` and aborts on a mismatch.
3. Unpacks with `ditto` and checks the bundle's code signature.
4. Quits any running copy, stages the new bundle beside the destination, then renames it into place.
5. Clears the quarantine flag and launches the app.

No permissions need to be granted: Portside reads the process table and connects to loopback addresses, neither of which triggers a TCC prompt.
</details>

### Update or Uninstall

Re-run the same command to update. It downloads the current release, verifies it, replaces the app, and relaunches. `Portside > Check for Updates…` opens the releases page; there is no silent background updater.

```bash
# uninstall
curl -fsSL https://github.com/landonring/Portside/releases/latest/download/install.sh \
  | bash -s -- --uninstall

# uninstall and remove preferences
curl -fsSL https://github.com/landonring/Portside/releases/latest/download/install.sh \
  | bash -s -- --purge
```

Dragging the app to the Trash works too, but leaves its preferences file behind.

<details>
<summary><strong>Why there is no .dmg</strong></summary>

A downloaded `.dmg` or `.pkg` gets a `com.apple.quarantine` attribute, which makes Gatekeeper block any app not notarized with a paid Apple Developer ID. The curl installer never sets that attribute, so a build signed with a free Apple Development certificate — or even ad-hoc — launches without a warning.

If you end up with a quarantined copy:

```bash
xattr -dr com.apple.quarantine /Applications/Portside.app
```
</details>

## Features

### Find

- **Project attribution** — a socket resolves to the repository it was launched from, not just to `node`. A Git repository found while scanning is one project: internal packages are not listed separately.
- **Framework detection** — Next.js, Nuxt, Vite, Astro, Svelte, React, Expo, Node, Deno, Rust, Python, Go, Ruby, Swift, Java, PHP.
- **Live health** — a TCP connect plus an HTTP `HEAD` on every refresh: responding, not accepting, or unreachable.
- **Filtering** — search by project, port, process, or path. System daemons are hidden by default.

### Run

- **One-click start** — runs each project's own `dev` or `start` script and logs the output. A repository can name its own entry point with an executable `run.sh`, `start.sh`, `dev.sh`, or `serve.sh`.
- **Your shell's PATH** — servers run through your login shell, so bun, pnpm, and nvm's node are found. A lock file only selects a package manager that is installed.
- **Node on demand** — when a project needs a version this Mac lacks, Portside asks before downloading the official build, verifies its SHA-256, and runs that project with it. The system Node is never changed.
- **One-click stop** — SIGTERM, then SIGKILL after two seconds. Confirmed first, and guarded against init and Portside itself.

### Monitor

- **Live CPU and GPU** — per-project CPU sampled every second with a sparkline, plus a whole-Mac GPU meter. macOS does not publish GPU time per process.
- **Memory and uptime** — resident footprint (what Activity Monitor calls Memory) and how long the process has been up.
- **One row per project** — a project that opens a dozen sockets folds into one row with combined CPU and memory. Open it to see every port it holds.

### Share and Open

- **Share links** — a link on a random port and a QR code for any running service, proxied so servers bound to `127.0.0.1` still work on a phone.
- **Open and copy** — open in your browser of choice, copy the URL, or reveal the folder. Open marks the URL with the current server run so a tab from an earlier run loads fresh code.

### Appearance and Automation

- **Light and dark** — System, Light, or Dark, applied across the window and Settings.
- **Headless mode** — `Portside --scan` and `--projects` print tables or JSON; `--node-plan`, `--node-env`, and `--node-install` expose Node detection and installs.

## Getting Started

1. Launch Portside. It reads listening ports immediately, then searches your usual folders for projects it can start.
2. The sidebar has two sections: **Running** services and **Projects** it found. A Git repository found while scanning counts as one project; Portside starts its root when it has a supported command, instead of offering a package inside it.
3. Press ▶ beside a project to run it. Portside uses that project's own `dev` or `start` script, inside its folder.
4. When the server binds a port it moves to **Running** with a green dot.
5. Select anything to inspect it. A service shows its address, PID, uptime, memory, executable, and folder; a project shows combined CPU and memory, every port it holds, and one Open button.

If a project needs a Node version this Mac does not have — from `.nvmrc`, `.node-version`, `package.json` (`engines.node`, `volta.node`), or its own error output — Portside asks before downloading it, then starts the server with that version. Managed versions live in Application Support and can be removed in Settings.

Listeners outside any detected project appear under **Background**. The filter matches project name, path, process, port, framework, and start command. Add folders in Settings; a repository added as a project folder is searched even when it is not itself startable.

## Interface Tour

The window is borderless — content to the edge, traffic lights floating over the sidebar — and everything is set in a monospaced face on the system's own window surface. The chrome is graphite; colour is kept for state and for the language tile on each project.

**Sidebar.** The Portside mark, live CPU and GPU meters for the whole Mac, a filter, then **Running** services grouped by project and a **Projects** section for folders that are startable but not running. A project with several listeners collapses to one row — its name, port count, and combined CPU and memory — and expands to the individual ports. Projects that are not running carry a Start button. Refresh and rescan sit in the footer beside the status line.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/project-ports-dark.png">
    <img src="docs/screenshots/project-ports.png" alt="Portside showing one Website project with two ports, 5173 and 8787, collapsed into a single sidebar row and listed together in the detail pane" width="100%">
  </picture>
</p>

<p align="center"><sub>A project that opens several ports folds into one row; its pane lists every port it holds.</sub></p>

**Detail pane.** A hero header and four live tiles: CPU for that project with a sparkline, GPU for the whole Mac, memory, and uptime. Below them a **Share on your Wi-Fi** card, then the address, process, executable, and folder, then the action bar. For a project: its start command, Start and Stop, the Node version it will use, and, when the last run failed, the exit status with the tail of its log. If that log asks for a newer Node, an **Install Node** button opens the same install sheet.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/ready-to-start-dark.png">
    <img src="docs/screenshots/ready-to-start.png" alt="Portside showing the Skyward project ready to start, its ./start.sh command, and the Start server button" width="100%">
  </picture>
</p>

<p align="center"><sub>Projects that are not running yet show the exact command Portside will run.</sub></p>

**Sharing.** Turn on a share link and Portside opens a listener on a random port, forwards it to the service, and shows the LAN and `.local` URLs with a QR code. It works for servers that only listen on `127.0.0.1`, stops when the server does, and never leaves your network: the Mac is the server, so there is no account, tunnel, or external service involved.

**Settings** (`⌘,`) cover appearance (System, Light, Dark), refresh interval, project grouping, whether system listeners are shown, which installed browser receives URLs, which extra folders are scanned, and the Node versions Portside has installed (with their size and a Remove button).

## Privacy

Portside keeps everything on your Mac. There is no cache and no database.

```
~/Library/Preferences/com.landonring.portside.plist      preferences
~/Library/Application Support/Portside/logs/*.log        output from servers you started
~/Library/Application Support/Portside/node/vX.Y.Z/      Node versions you chose to install
```

A log is created the first time you start a project and truncated on each new run, so a failed start can be read from the app or from disk. Delete the `logs` folder at any time; it is recreated on demand. To reveal the preferences file: `open ~/Library/Preferences`.

**What Portside touches**

- **Health checks (local)** — it connects to the address each service is bound to (loopback for wildcard binds, the bound address otherwise) to see whether it accepts connections and speaks HTTP.
- **GPU (local)** — utilisation comes from IOKit; macOS does not publish GPU time per process.
- **Share links (local network)** — turning one on adds a TCP listener on a random port, bound on this Mac and forwarding to the service. It exists only while sharing is on and the server is running, and is reachable only from your local network.
- **Node downloads (outbound)** — the only outbound requests go to `nodejs.org`, and only for a project that needs a Node version this Mac does not have. Portside reads the release index to choose a version (before the sheet appears), then — only if you accept — downloads the build and its published `SHASUMS256.txt` to verify it.
- **Nothing else (outbound)** — no update ping and no telemetry endpoint.

## Troubleshooting

| Symptom | Fix |
|---|---|
| A server is missing from the list | It may be listening on UDP only, or owned by another user. Toggle **Show system and background listeners** in Settings. |
| Everything shows "Not accepting" | Portside probes the address each socket is bound to, including `::1`. If a service reports not accepting, it holds the port but is not answering connections on that address. |
| A project shows as **Background** | No manifest was found in the process's working directory or any parent. Launch the server from inside the repo. |
| Docker containers do not appear | Container ports are published by a helper process; per-container attribution is not implemented. |
| The app was replaced and now has odd permissions | Reinstalling a bundle can reset TCC grants. Portside needs none, so this should not apply. |
| `Portside --scan` shows nothing | Run it as the same user that owns the processes; other users' working directories are unreadable by design. |
| A project will not start | Select it in the sidebar. The detail pane shows the exit status and the last lines of the project's log, which is usually the real error. |
| A project says it needs a newer Node | Start it once. Portside reads `.nvmrc`, `.node-version`, `engines.node`, or the version named in the failure, then offers to download that Node. Managed versions are listed in Settings. |
| `Command not found (exit 127)` | The tool is not installed, or its folder is outside the PATH Portside resolved. Install it, or export its folder from your shell profile, then start again. |
| A project is missing from **Projects** | It has no `dev` or `start` script and no executable launcher script, or the folder is not under a scanned root. Add the folder in Settings. |
| The page shows 504 (Outdated Optimize Dep) | Vite is rebuilding its dependency cache, usually after a Node or dependency change. Give it a moment and reload; Portside gives each server run a fresh Open URL so a tab from an earlier run is not silently reused. |
| A subfolder of a repository is missing from **Projects** | A Git repository found while scanning is one project by design: Portside starts its root and does not mine it for packages. If the root has no supported command (or its run script is not executable), add the subfolder as a project folder in Settings to list it on its own. |

Issues and requests: [github.com/landonring/Portside/issues](https://github.com/landonring/Portside/issues).

## Building From Source

Requirements: macOS 13 or later and Xcode command line tools with a Swift 5.9+ toolchain. No package dependencies to resolve.

```bash
git clone https://github.com/landonring/Portside.git
cd Portside
./build.sh
```

Outputs in `dist/`:

```
dist/Portside.app
dist/Portside-X.Y.Z.zip
dist/install.sh
dist/SHA256SUMS
```

`build.sh` compiles `arm64` and `x86_64` separately with distinct scratch paths and merges them with `lipo`. If the `arm64` cross-compile fails, it warns and ships `x86_64` alone rather than failing the build.

### Code Signing

| Keychain state | Result |
|---|---|
| Developer ID Application | Signed with hardened runtime and a timestamp; notarizable. |
| Apple Development | Signed with the development certificate. Runs on machines that trust it. |
| No identity | Ad-hoc signature. Runs locally; the installer warns rather than aborts. |

Every build ends with `codesign --verify --deep --strict` and prints the result.

### Installing Local Builds

```bash
./dist/install.sh --no-launch
```

Pointing it at the local zip also works: `./dist/install.sh ./dist/Portside-X.Y.Z.zip`.

### Publishing a Release

Create a tag `vX.Y.Z` and attach exactly three assets:

1. `install.sh`
2. `Portside-X.Y.Z.zip`
3. `SHA256SUMS`

The download badge points at `/releases/latest`, so it keeps working across versions.

<details>
<summary><strong>Project structure</strong></summary>

```
Package.swift
Sources/
  CProcShim/                  libproc bridge (processes, sockets, memory)
  NodeSupport/                version ranges, Node release catalog, verified installer
  Portside/
    PortsideApp.swift         scenes and menu commands
    AppDelegate.swift
    CLI.swift                 --scan and --projects modes
    Models/                   Service, Project, ServiceGroup, RunnableProject,
                              PathTools, AppearanceMode, ShareSession
    Scanning/                 ProcessScanner, ProjectResolver, HealthProbe,
                              ScannerEngine, ServiceTerminator, ProjectScanner
    Store/                    ServiceStore, ServerRunner, Preferences,
                              ResourceMonitor, ShareManager, NodeManager
    Support/                  URLOpener, LocalLink, PortProxy, ShellEnvironment,
                              WindowConfigurator
    Views/                    MainWindow, ServiceList, ServiceRow, ProjectRow,
                              ServiceDetail, ProjectDetail, GroupDetail,
                              NodeInstallSheet, EmptyState, ServiceActions,
                              Settings, DesignSystem
    Resources/icon-1024.png
Tests/NodeSupportTests/       version ranges, requirement detection, catalog choice
docs/screenshots/             app renders used in this README
Scripts/make-icon.swift       regenerates the source icon
build.sh
install.sh
```
</details>

## License

Free for personal and commercial use. Redistribution, rehosting, or selling the source code or prebuilt binaries is strictly prohibited. See [LICENSE](LICENSE).

---

<p align="center">
  <strong>Every local service, grouped by the project it belongs to.</strong>
</p>
