import Foundation

func featureTests() throws {
    let legacy = Data(#"{"pinned":["disk","cpu"],"hidden":["cycles"],"interval":5}"#.utf8)
    var prefs = try JSONDecoder().decode(Preferences.self, from: legacy)
    precondition(prefs.pinned == [.disk, .cpu] && prefs.hidden.contains(.cycles) && !prefs.compact)
    precondition(!prefs.alerts.heat && !prefs.alerts.storage && prefs.interval == 5)
    prefs.pin(.pressure, true)
    prefs.pin(.cpu, true)
    prefs.pin(.fans, true)
    prefs.move(.pressure, by: -1)
    prefs.compact = true
    let encoded = try JSONEncoder().encode(prefs)
    let saved = try JSONDecoder().decode(Preferences.self, from: encoded)
    precondition(saved.pinned == [.disk, .pressure, .cpu] && saved.compact)
    let compact = MenuDisplay(saved, data: Snapshot(), pressure: .warning, warning: true, countdown: nil)
    precondition(compact.columns.count == 3 && compact.columns[1].value == MemoryPressure.warning.title && compact.compact)
    var differentStyle = saved
    differentStyle.compact = false
    differentStyle.move(.cpu, by: -1)
    precondition(SamplingPlan(preferences: saved, dashboard: false, busy: false) ==
                 SamplingPlan(preferences: differentStyle, dashboard: false, busy: false))
    let running = MenuDisplay(saved, data: Snapshot(), pressure: nil, warning: false, countdown: "0:21")
    precondition(!running.compact && running.text == "0:21")
    print("✓ Preference migration, pin limit, order, compact labels and timer")

    let idle = Preferences()
    precondition(SamplingPlan(preferences: idle, dashboard: false, busy: false).idle)
    var pressureOnly = Preferences()
    pressureOnly.pin(.pressure, true)
    precondition(SamplingPlan(preferences: pressureOnly, dashboard: false, busy: false).idle)
    var alerts = Preferences()
    alerts.alerts.heat = true
    alerts.alerts.storage = true
    var plan = SamplingPlan(preferences: alerts, dashboard: false, busy: false)
    let start = plan.due(at: 0, first: true)
    precondition(start.0 == [.cpuTemp, .disk] && start.1 == 15)
    precondition(plan.due(at: 14, first: false).0.isEmpty)
    precondition(plan.due(at: 15, first: false).0 == [.cpuTemp])
    precondition(plan.due(at: 60, first: false).0 == [.disk, .cpuTemp])
    var active = SamplingPlan(preferences: saved, dashboard: true, busy: true)
    precondition(!active.due(at: 0, first: true).0.contains(.cycles))
    _ = active.due(at: 0.5, first: false)
    precondition(active.due(at: 1, first: false).0 == [.fans])
    print("✓ Zero polling at idle, event-driven pressure and per-sensor schedules")

    var monitor = AlertMonitor()
    var snapshot = Snapshot()
    snapshot.cpuTemp = 86
    snapshot.disk = Capacity(used: 91, total: 100)
    func check(_ time: Double, _ fields: Set<Metric> = [.cpuTemp, .disk]) -> Int {
        monitor.evaluate(snapshot, metrics: fields, options: alerts.alerts, now: time).count
    }
    precondition(check(0) == 1 && monitor.disk.active)
    precondition(check(15) == 0 && check(30) == 0)
    snapshot.cpuTemp = nil
    precondition(check(45) == 0)
    snapshot.cpuTemp = 85
    precondition(check(60) == 0 && check(90) == 0 && check(120) == 1)
    precondition(monitor.warnings.count == 2)
    snapshot.cpuTemp = 84
    precondition(check(135) == 0 && monitor.heat.active)
    snapshot.cpuTemp = 81
    snapshot.disk = Capacity(used: 87, total: 100)
    precondition(check(150) == 0 && monitor.warnings.isEmpty)
    snapshot.disk = Capacity(used: 95, total: 100)
    precondition(check(180) == 0 && monitor.disk.active)
    snapshot.disk = Capacity(used: 80, total: 100)
    precondition(check(195) == 0)
    snapshot.disk = Capacity(used: 95, total: 100)
    precondition(check(1900) == 1)
    snapshot.cpuTemp = 90
    precondition(check(1915) == 0 && check(2100) == 0 && !monitor.heat.active)
    print("✓ Heat hold, missing readings, disk alert, recovery, cooldown and sleep gap")

    let before = (1...8).map { n in ProcessUsage(pid: Int32(n), start: 7, ticks: 10, footprint: 50) }
    var after = before
    for i in after.indices {
        after[i].ticks += UInt64(i * 20)
        after[i].footprint = UInt64(8 - i)
    }
    after[7].start = 99
    after[2].ticks = 0
    let prior = ProcessSample(time: 200, rows: before)
    let current = ProcessSample(time: 300, rows: after)
    let cpu = current.top(previous: prior) { String($0) }
    precondition(cpu.map(\.id) == [7, 6, 5, 4, 2] && cpu[0].value == 1.2)
    precondition(current.top(previous: current).isEmpty)
    let memory = current.top(previous: nil) { String($0) }
    precondition(memory.map(\.id) == [1, 2, 3, 4, 5])
    print("✓ Top five CPU and footprint, PID reuse, multicore usage and counter reset")
}
