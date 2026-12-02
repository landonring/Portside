import Foundation
import Darwin
import CProcShim

/// A process row as reported by libproc, before project attribution.
struct ScannedProcess {
    let pid: pid_t
    let uid: uid_t
    let startDate: Date
    let name: String
    let executablePath: String
    let workingDirectory: String
}

/// A TCP socket in LISTEN state, before it is joined to a process.
struct ScannedListener {
    let pid: pid_t
    let port: UInt16
    let family: Int
    let address: String
}

/// Thin, allocation-aware wrapper around the libproc C shim.
enum ProcessScanner {
    private static let processCapacity = 4_096
    private static let listenerCapacity = 4_096

    static func processes() -> [ScannedProcess] {
        var buffer = [ps_proc_t](repeating: ps_proc_t(), count: processCapacity)
        let count = buffer.withUnsafeMutableBufferPointer { pointer -> Int32 in
            guard let base = pointer.baseAddress else { return 0 }
            return ps_list_processes(base, Int32(pointer.count))
        }
        guard count > 0 else { return [] }

        return buffer.prefix(Int(count)).map { row in
            ScannedProcess(
                pid: row.pid,
                uid: row.uid,
                startDate: row.start_time > 0
                    ? Date(timeIntervalSince1970: TimeInterval(row.start_time))
                    : Date(),
                name: string(from: row.name),
                executablePath: string(from: row.exe),
                workingDirectory: string(from: row.cwd)
            )
        }
    }

    static func listeners() -> [ScannedListener] {
        var buffer = [ps_listener_t](repeating: ps_listener_t(), count: listenerCapacity)
        let count = buffer.withUnsafeMutableBufferPointer { pointer -> Int32 in
            guard let base = pointer.baseAddress else { return 0 }
            return ps_list_listeners(base, Int32(pointer.count))
        }
        guard count > 0 else { return [] }

        return buffer.prefix(Int(count)).map { row in
            ScannedListener(
                pid: row.pid,
                port: row.port,
                family: Int(row.family),
                address: string(from: row.address)
            )
        }
    }

    static func footprint(pid: pid_t) -> UInt64 {
        var bytes: UInt64 = 0
        guard ps_proc_footprint(pid, &bytes) == 0 else { return 0 }
        return bytes
    }

    static func isAlive(pid: pid_t) -> Bool {
        ps_proc_exists(pid) == 1
    }

    /// Reads a fixed-size C char array out of an imported struct.
    private static func string<T>(from tuple: T) -> String {
        var value = tuple
        return withUnsafeBytes(of: &value) { raw -> String in
            guard let base = raw.baseAddress else { return "" }
            return String(cString: base.assumingMemoryBound(to: CChar.self))
        }
    }
}
