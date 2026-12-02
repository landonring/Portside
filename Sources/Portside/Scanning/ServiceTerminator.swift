import Foundation
import Darwin

/// Stops a service the way a careful operator would: ask politely, then insist.
enum ServiceTerminator {
    enum Outcome {
        case terminated
        case forceKilled
        case refused(String)
        case failed(String)
        case stillRunning
    }

    /// Refuses anything that would be a mistake: init itself, or Portside.
    static func guardReason(pid: pid_t) -> String? {
        if pid <= 1 {
            return "That process is part of the system and cannot be stopped."
        }
        if pid == getpid() {
            return "Portside cannot stop itself."
        }
        return nil
    }

    static func terminate(pid: pid_t, gracePeriod: TimeInterval = 2.0) -> Outcome {
        if let reason = guardReason(pid: pid) { return .refused(reason) }

        guard kill(pid, SIGTERM) == 0 else {
            return .failed(errorText())
        }

        let deadline = Date().addingTimeInterval(gracePeriod)
        while Date() < deadline {
            if !ProcessScanner.isAlive(pid: pid) { return .terminated }
            usleep(120_000)
        }

        guard kill(pid, SIGKILL) == 0 else {
            if !ProcessScanner.isAlive(pid: pid) { return .terminated }
            return .failed(errorText())
        }

        usleep(250_000)
        return ProcessScanner.isAlive(pid: pid) ? .stillRunning : .forceKilled
    }

    private static func errorText() -> String {
        String(cString: strerror(errno))
    }
}
