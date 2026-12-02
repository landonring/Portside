import Foundation
import Darwin
import IOKit
import CProcShim

/// Machine-wide load. macOS does not publish GPU time per process, so the GPU
/// figure is for the whole Mac; the per-project figure is CPU.
struct MachineLoad: Equatable {
    var cpu: Double = 0
    var gpu: Double = 0
}

/// Samples CPU for the processes Portside is showing, plus total Mac CPU and
/// GPU, once a second.
///
/// CPU comes from `proc_pid_rusage`, which reports cumulative nanoseconds. The
/// percentage is the difference between two samples divided by the wall clock,
/// so 100% means one full core — a dev server with a busy child can exceed 100.
@MainActor
final class ResourceMonitor: ObservableObject {
    @Published private(set) var cpu: [pid_t: Double] = [:]
    @Published private(set) var history: [pid_t: [Double]] = [:]
    @Published private(set) var machine = MachineLoad()

    private var previous: [pid_t: UInt64] = [:]
    private var previousAt: Date?
    private var tracked: [pid_t] = []
    private var sampler: Task<Void, Never>?

    private var previousCPUTicks: (used: Double, total: Double)?
    private let historyLength = 36

    func start() {
        guard sampler == nil else { return }
        sampler = Task { [weak self] in
            while !Task.isCancelled {
                await self?.sample()
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
    }

    func stop() {
        sampler?.cancel()
        sampler = nil
    }

    func track(_ pids: [pid_t]) {
        guard pids != tracked else { return }
        tracked = pids

        let live = Set(pids)
        cpu = cpu.filter { live.contains($0.key) }
        history = history.filter { live.contains($0.key) }
        previous = previous.filter { live.contains($0.key) }
    }

    func sparkline(for pid: pid_t) -> [Double] {
        history[pid] ?? []
    }

    private func sample() async {
        let pids = tracked
        let now = Date()
        let elapsed = max(0.05, previousAt.map { now.timeIntervalSince($0) } ?? 1)
        let cpuTicks = readCPUTicks()

        var gpu: Double = 0
        if !pids.isEmpty {
            let readings: [(pid: pid_t, total: UInt64)] = await Task.detached(priority: .utility) {
                pids.compactMap { pid in
                    var user: UInt64 = 0
                    var system: UInt64 = 0
                    var footprint: UInt64 = 0
                    guard ps_proc_usage(pid, &user, &system, &footprint) == 0 else { return nil }
                    return (pid, user &+ system)
                }
            }.value

            var next: [pid_t: Double] = [:]
            for reading in readings {
                let last = previous[reading.pid]
                previous[reading.pid] = reading.total

                guard let last, reading.total >= last else {
                    next[reading.pid] = 0
                    continue
                }
                let nanoseconds = Double(reading.total - last)
                next[reading.pid] = nanoseconds / (elapsed * 1_000_000_000) * 100
            }
            cpu = next

            var updated = history
            for reading in readings {
                var series = updated[reading.pid] ?? []
                series.append(next[reading.pid] ?? 0)
                if series.count > historyLength {
                    series.removeFirst(series.count - historyLength)
                }
                updated[reading.pid] = series
            }
            history = updated
        } else {
            cpu = [:]
            history = [:]
            previous = [:]
        }

        gpu = await Task.detached(priority: .utility) {
            MachineProbe.gpuUtilization()
        }.value

        var load = MachineLoad(cpu: 0, gpu: gpu)
        if let cpuTicks {
            if let previousCPUTicks {
                let used = cpuTicks.used - previousCPUTicks.used
                let total = cpuTicks.total - previousCPUTicks.total
                load.cpu = total > 0 ? max(0, min(100, used / total * 100)) : 0
            }
            self.previousCPUTicks = cpuTicks
        }

        previousAt = now
        machine = load
    }

    private func readCPUTicks() -> (used: Double, total: Double)? {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(
            MemoryLayout<host_cpu_load_info_data_t>.stride / MemoryLayout<integer_t>.stride
        )

        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { rebound in
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, rebound, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }

        let user = Double(info.cpu_ticks.0)
        let system = Double(info.cpu_ticks.1)
        let idle = Double(info.cpu_ticks.2)
        let nice = Double(info.cpu_ticks.3)

        return (user + system + nice, user + system + nice + idle)
    }
}

/// System-level probes that do not need the main actor.
enum MachineProbe {
    /// Highest "Device Utilization %" across the Mac's accelerators.
    static func gpuUtilization() -> Double {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(
            kIOMainPortDefault,
            IOServiceMatching("IOAccelerator"),
            &iterator
        ) == KERN_SUCCESS else {
            return 0
        }
        defer { IOObjectRelease(iterator) }

        var best = 0.0
        while case let entry = IOIteratorNext(iterator), entry != 0 {
            defer { IOObjectRelease(entry) }

            var properties: Unmanaged<CFMutableDictionary>?
            guard IORegistryEntryCreateCFProperties(
                entry,
                &properties,
                kCFAllocatorDefault,
                0
            ) == KERN_SUCCESS,
                let dictionary = properties?.takeRetainedValue() as? [String: Any],
                let stats = dictionary["PerformanceStatistics"] as? [String: Any]
            else { continue }

            if let value = stats["Device Utilization %"] as? Int {
                best = max(best, Double(value))
            }
        }
        return min(100, best)
    }
}
