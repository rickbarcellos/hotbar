import Darwin

nonisolated enum MachTime {
    private static let timebase: mach_timebase_info_data_t = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return info
    }()

    /// The clock of `CACurrentMediaTime`, `CADisplayLink` and `NSEvent.timestamp`. Stops during sleep.
    static func absoluteNs() -> Double {
        ns(mach_absolute_time())
    }

    /// Keeps counting during sleep.
    static func continuousNs() -> UInt64 {
        UInt64(ns(mach_continuous_time()))
    }

    private static func ns(_ ticks: UInt64) -> Double {
        Double(ticks) * Double(timebase.numer) / Double(timebase.denom)
    }
}
