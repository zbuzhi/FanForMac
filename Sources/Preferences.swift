import Foundation

struct AlertOptions: Codable, Equatable {
    var heat = false
    var storage = false
    var degrees = 85
    var seconds = 60
    var freePercent = 10
    var cooldownMinutes = 30
}

struct Preferences: Codable {
    var hidden = Set<Metric>()
    var pinned = [Metric]()
    var interval = 2
    var compact = false
    var alerts = AlertOptions()
    static let key = "dashboard.v1"

    init() {}

    // The old Set was also encoded as an array. Preserve existing selections.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        hidden = try values.decode(Set<Metric>.self, forKey: .hidden)
        let list = try values.decode([Metric].self, forKey: .pinned)
        for metric in list where !pinned.contains(metric) && pinned.count < 3 { pinned.append(metric) }
        let refresh = try values.decode(Int.self, forKey: .interval)
        if [1, 2, 5].contains(refresh) { interval = refresh }
        compact = try values.decodeIfPresent(Bool.self, forKey: .compact) ?? false
        if let saved = try values.decodeIfPresent(AlertOptions.self, forKey: .alerts),
           (70...100).contains(saved.degrees), [30, 60, 120, 300].contains(saved.seconds),
           (2...25).contains(saved.freePercent), [15, 30, 60].contains(saved.cooldownMinutes) {
            alerts = saved
        }
    }

    static func load() -> Preferences {
        guard let data = UserDefaults.standard.data(forKey: key),
              let saved = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        return saved
    }

    mutating func pin(_ metric: Metric, _ on: Bool) {
        if on {
            if pinned.count < 3 && !pinned.contains(metric) { pinned.append(metric) }
        } else { pinned.removeAll { $0 == metric } }
    }

    mutating func move(_ metric: Metric, by delta: Int) {
        guard let index = pinned.firstIndex(of: metric), pinned.indices.contains(index + delta) else { return }
        pinned.swapAt(index, index + delta)
    }
}

// A separate episode begins only after recovery, preventing alert chatter.
// Gaps (including sleep and missing sensor readings) break a pending hold.
struct AlertRule {
    private var since: Double?
    private var lastSample: Double?
    private var lastSent = -Double.infinity
    private(set) var active = false

    mutating func interrupt() {
        since = nil
        lastSample = nil
        active = false
    }

    mutating func update(now: Double, crossed: Bool, recovered: Bool, hold: Int, cooldown: Int) -> Bool {
        if let lastSample, hold > 0 && now - lastSample > 35 { since = nil }
        lastSample = now
        if active {
            if recovered { interrupt() }
            return false
        }
        guard crossed else { since = nil; return false }
        if since == nil { since = now }
        guard let since, now - since >= Double(hold) else { return false }
        active = true
        guard now - lastSent >= Double(cooldown) * 60 else { return false }
        lastSent = now
        return true
    }
}

struct AlertMonitor {
    var heat = AlertRule()
    var disk = AlertRule()

    var warnings: [String] {
        var result = [String]()
        if heat.active { result.append(tr("CPU 持续高温", "Sustained high CPU temperature")) }
        if disk.active { result.append(tr("磁盘空间不足", "Low disk space")) }
        return result
    }

    mutating func evaluate(_ sample: Snapshot, metrics: Set<Metric>, options: AlertOptions, now: Double) -> [String] {
        var events = [String]()
        if options.heat && metrics.contains(.cpuTemp) {
            if let c = sample.cpuTemp {
                if heat.update(now: now, crossed: c >= Double(options.degrees), recovered: c <= Double(options.degrees - 3),
                               hold: options.seconds, cooldown: options.cooldownMinutes) {
                    events.append(tr("CPU 温度连续 \(options.seconds) 秒达到或超过 \(options.degrees)°C。",
                                     "CPU at or above \(options.degrees)°C for \(options.seconds) seconds."))
                }
            } else { heat.interrupt() }
        }
        if options.storage && metrics.contains(.disk) {
            if let capacity = sample.disk {
                let free = (capacity.total - capacity.used) / capacity.total * 100
                if disk.update(now: now, crossed: free < Double(options.freePercent), recovered: free >= Double(options.freePercent + 2),
                               hold: 0, cooldown: options.cooldownMinutes) {
                    let text = String(format: "%.1f GB", capacity.total - capacity.used)
                    events.append(tr("磁盘可用空间低于 \(options.freePercent)%，剩余 \(text)。",
                                     "Less than \(options.freePercent)% free. \(text) available."))
                }
            } else { disk.interrupt() }
        }
        return events
    }
}

// One polling loop for the dashboard, pinned values, a boost and optional
// alerts. The loop sleeps until the next due group instead of polling each.
struct SamplingPlan: Equatable {
    let metrics: Set<Metric>
    let interval: Double
    let busy: Bool
    let alerts: AlertOptions
    private var nextBase = -Double.infinity
    private var nextHeat = -Double.infinity
    private var nextDisk = -Double.infinity
    private var nextFan = -Double.infinity

    init(preferences: Preferences, dashboard: Bool, busy: Bool) {
        var base = Set(preferences.pinned)
        if dashboard { base.formUnion(Metric.allCases.filter { !preferences.hidden.contains($0) }) }
        else if busy { base.removeAll() }
        base.remove(.pressure) // Delivered by DispatchSource, never polled.
        metrics = base
        if dashboard { interval = Double(preferences.interval) }
        else if base.isSubset(of: [.disk]) { interval = 30 }
        else if base.isSubset(of: [.battery, .health, .cycles, .disk]) { interval = 15 }
        else { interval = 5 }
        self.busy = busy
        alerts = preferences.alerts
    }

    var idle: Bool { metrics.isEmpty && !busy && !alerts.heat && !alerts.storage }

    mutating func due(at time: Double, first: Bool) -> (Set<Metric>, Double) {
        var requested = Set<Metric>()
        var next = Double.infinity
        if !metrics.isEmpty {
            if nextBase <= time {
                requested.formUnion(metrics)
                let warmUp = first && !metrics.isDisjoint(with: [.cpu, .network])
                nextBase = time + (warmUp ? 0.5 : interval)
            }
            next = min(next, nextBase)
        }
        if busy {
            if nextFan <= time { requested.insert(.fans); nextFan = time + 0.5 }
            next = min(next, nextFan)
        }
        if alerts.heat && !metrics.contains(.cpuTemp) {
            if nextHeat <= time { requested.insert(.cpuTemp); nextHeat = time + 15 }
            next = min(next, nextHeat)
        }
        if alerts.storage && !metrics.contains(.disk) {
            if nextDisk <= time { requested.insert(.disk); nextDisk = time + 60 }
            next = min(next, nextDisk)
        }
        return (requested, next)
    }
}
