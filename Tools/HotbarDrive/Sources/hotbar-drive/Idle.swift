import Darwin
import Foundation

/// What a process costs while it sits still: CPU time and wake-ups from `proc_pid_rusage` at both ends of the window.
/// A display link left running shows up as at least 60 interrupt wake-ups a second.
enum Idle {
    static let maxCPUPercent = 0.05
    static let maxWakeupsPerSecond = 1.0

    static func measure(pid: Int32, seconds: Double) throws -> [String: Any] {
        guard let start = usage(pid) else { throw DriveError.setup("proc_pid_rusage failed for pid \(pid)") }
        let t0 = nowNs()
        idle(seconds)
        guard let end = usage(pid) else { throw DriveError.setup("pid \(pid) exited during the window") }
        let elapsed = Double(nowNs() - t0) / 1e9
        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        let ticks = (end.ri_user_time + end.ri_system_time) - (start.ri_user_time + start.ri_system_time)
        let cpuMs = Double(ticks) * Double(timebase.numer) / Double(timebase.denom) / 1e6
        let cpuPercent = cpuMs / 10 / elapsed
        let interrupt = Double(end.ri_interrupt_wkups - start.ri_interrupt_wkups) / elapsed
        let packageIdle = Double(end.ri_pkg_idle_wkups - start.ri_pkg_idle_wkups) / elapsed
        return [
            "pid": pid, "seconds": (elapsed * 10).rounded() / 10, "cpu_ms": (cpuMs * 100).rounded() / 100,
            "cpu_percent": (cpuPercent * 10000).rounded() / 10000,
            "interrupt_wakeups_per_s": (interrupt * 1000).rounded() / 1000, "package_idle_wakeups_per_s": (packageIdle * 1000).rounded() / 1000,
            "footprint_mb": (Double(end.ri_phys_footprint) / 1_048_576 * 10).rounded() / 10,
            "limits": ["cpu_percent": maxCPUPercent, "wakeups_per_s": maxWakeupsPerSecond],
            "ok": cpuPercent <= maxCPUPercent && interrupt <= maxWakeupsPerSecond,
        ]
    }

    /// Memory the process holds now, in MB.
    static func footprint(_ pid: Int32) -> Double { usage(pid).map { (Double($0.ri_phys_footprint) / 1_048_576 * 10).rounded() / 10 } ?? 0 }

    private static func usage(_ pid: Int32) -> rusage_info_v4? {
        var info = rusage_info_v4()
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
        }
        return status == 0 ? info : nil
    }
}
