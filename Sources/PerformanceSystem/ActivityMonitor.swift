import PerformanceCore

/// Watches the Mac. Reading happens off the main thread.
public actor ActivityMonitor {
    private var processes = ProcessSampler()
    private var system = SystemSampler()
    private var tracker = ActivityTracker()
    private var lastPS: UInt64?
    /// Kept apart from `system`, so that looking often doesn't shorten the periods that rates in `sample` cover.
    private var liveSystem = SystemSampler()
    private var sensors = SensorSampler()

    public init() {}

    /// Gets exact memory for system processes. Takes about a third of a second of CPU time.
    public func refreshSystemMemory() async {
        let rows = await Task.detached(priority: .utility) { ProcessSampler.readMemoryFromTop() }.value
        if !rows.isEmpty { processes.setExactMemory(rows) }
    }

    /// Just the totals and sensors, without the processes. Cheap enough to call every second.
    public func live(isWatched: Bool = true) -> SystemReading {
        var reading = liveSystem.sample()
        reading.sensors = sensors.sample(isWatched: isWatched)
        if sensors.maximumCapacityIsDue() { Task { await refreshMaximumCapacity() } }
        return reading
    }

    /// Runs a tool, so readings don't wait for it. The battery's health is unknown until it finishes.
    private func refreshMaximumCapacity() async {
        let capacity = await Task.detached(priority: .utility) { BatterySampler.readMaximumCapacity() }.value
        sensors.setMaximumCapacity(capacity)
    }

    /// Rates cover the time since the previous call, so the first call reports none.
    ///
    /// - Parameter psInterval: seconds between runs of `ps`, which covers the processes
    ///   this user can't read directly and is the most expensive part.
    public func sample(psInterval: Double = 10) -> Activity {
        let start = uptimeNanoseconds()
        let psIsDue = lastPS.map { Double(start - $0) / 1e9 >= psInterval } ?? true
        if psIsDue { lastPS = start }
        let processes = processes.sample(includingOthers: psIsDue)
        return tracker.update(system: system.sample(), processes: processes, uptime: uptimeNanoseconds())
    }
}
