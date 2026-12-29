import Foundation
import IOKit

enum Metric: String, CaseIterable, Codable {
    case cpu, memory, pressure, disk, network, cpuTemp, gpuTemp, battery, health, cycles, batteryTemp, fans
    var title: String {
        switch self {
        case .cpu: return "CPU"
        case .memory: return tr("内存", "Memory")
        case .pressure: return tr("内存压力", "Memory pressure")
        case .disk: return tr("硬盘", "Storage")
        case .network: return tr("网速", "Network")
        case .cpuTemp: return tr("CPU 温度", "CPU temp")
        case .gpuTemp: return tr("GPU 温度", "GPU temp")
        case .battery: return tr("电量", "Charge")
        case .health: return tr("健康度", "Health")
        case .cycles: return tr("循环次数", "Cycles")
        case .batteryTemp: return tr("电池温度", "Battery temp")
        case .fans: return tr("风扇", "Fans")
        }
    }
    var icon: String {
        switch self {
        case .cpu: return "cpu"
        case .memory: return "memorychip"
        case .pressure: return "gauge.with.dots.needle.50percent"
        case .disk: return "internaldrive"
        case .network: return "arrow.up.arrow.down"
        case .cpuTemp: return "thermometer.medium"
        case .gpuTemp: return "display"
        case .battery: return "battery.75percent"
        case .health: return "heart"
        case .cycles: return "arrow.triangle.2.circlepath"
        case .batteryTemp: return "thermometer.low"
        case .fans: return "fanblades.fill"
        }
    }
}

struct Capacity {
    let used: Double
    let total: Double
    var fraction: Double { min(1, max(0, used / total)) }
    var text: String { String(format: "%.1f / %.0f GB", used, total) }
}

struct Battery {
    let level: Int?
    let health: Int?
    let estimated: Bool
    let cycles: Int?
    let pluggedIn: Bool
    let charging: Bool

    init(_ properties: [String: Any]) {
        let data = properties["BatteryData"] as? [String: Any] ?? [:]
        func value(_ name: String) -> Int? { (properties[name] ?? data[name]) as? Int }
        let current = value("CurrentCapacity")
        let max = value("MaxCapacity")
        if let current, let max, max > 0, current >= 0, current <= max {
            level = Int((100 * Double(current) / Double(max)).rounded())
        } else { level = nil }
        if let percent = value("MaximumCapacityPercent"), (1...100).contains(percent) {
            health = percent
            estimated = false
        } else if let nominal = value("NominalChargeCapacity"), let design = value("DesignCapacity"),
                  design > 0, nominal > 0, Double(nominal) <= Double(design) * 1.2 {
            health = min(100, Int(100 * Double(nominal) / Double(design)))
            estimated = true
        } else { health = nil; estimated = false }
        cycles = value("CycleCount").flatMap { $0 >= 0 ? $0 : nil }
        pluggedIn = properties["ExternalConnected"] as? Bool ?? false
        charging = properties["IsCharging"] as? Bool ?? false
    }

    static func read() -> Battery? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        var info: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &info, nil, 0) == KERN_SUCCESS,
              let properties = info?.takeRetainedValue() as? [String: Any] else { return nil }
        return Battery(properties)
    }
}

struct Transfer {
    let down: Double
    let up: Double

    static func rate(_ bytes: Double) -> String {
        if bytes >= 1e9 { return String(format: "%.1f GB/s", bytes / 1e9) }
        if bytes >= 1e6 { return String(format: "%.1f MB/s", bytes / 1e6) }
        return String(format: "%.0f KB/s", bytes / 1e3)
    }

    static func delta(_ previous: [LinkBytes], _ current: [LinkBytes], elapsed: Double) -> Transfer? {
        guard elapsed > 0 else { return nil }
        var down = 0.0, up = 0.0
        var matched = false
        for link in current {
            guard let old = previous.first(where: { $0.index == link.index }),
                  old.received <= link.received, old.sent <= link.sent else { continue }
            matched = true
            down += Double(link.received - old.received)
            up += Double(link.sent - old.sent)
        }
        return matched ? Transfer(down: down / elapsed, up: up / elapsed) : nil
    }
}

struct Snapshot {
    var trend = [Double]()
    var swap: Double?
    var network: Transfer?
    var cpu: Double?
    var memory, disk: Capacity?
    var cpuTemp, gpuTemp, batteryTemp: Double?
    var battery: Battery?
    var fans: Reading?
    var fanError: String?

    func value(_ metric: Metric, pressure: MemoryPressure? = nil) -> String {
        func percent(_ ratio: Double?) -> String { ratio.map { "\(Int(($0 * 100).rounded()))%" } ?? "—" }
        func temperature(_ c: Double?) -> String { c.map { "\(Int($0.rounded()))°C" } ?? "—" }
        switch metric {
        case .cpu: return percent(cpu)
        case .memory: return percent(memory?.fraction)
        case .pressure: return pressure?.title ?? "—"
        case .disk: return percent(disk?.fraction)
        case .network:
            guard let network else { return "—" }
            return "↓" + Transfer.rate(network.down) + "  ↑" + Transfer.rate(network.up)
        case .cpuTemp: return temperature(cpuTemp)
        case .gpuTemp: return temperature(gpuTemp)
        case .batteryTemp: return temperature(batteryTemp)
        case .battery: return battery?.level.map { "\($0)%" } ?? "—"
        case .health: return battery?.health.map { (battery?.estimated == true ? "≈" : "") + "\($0)%" } ?? "—"
        case .cycles: return battery?.cycles.map(String.init) ?? "—"
        case .fans: return fans?.fans.map(\.current).max().map { "\(Int($0.rounded())) RPM" } ?? "—"
        }
    }
}

func cpuUsage(from a: CPUTicks, to b: CPUTicks) -> Double? {
    let active = Double(b.user &- a.user) + Double(b.system &- a.system) + Double(b.nice &- a.nice)
    let total = active + Double(b.idle &- a.idle)
    return total > 0 ? active / total : nil
}

// All Mach and IOKit work runs off the UI thread. No shell polling.
actor Sampler {
    private var previous: CPUTicks?
    private var lastCPU = -Double.infinity
    private var links: [LinkBytes] = []
    private var lastNetwork = 0.0
    private var smc: SMC?
    private var latest = Snapshot()
    private var lastDisk = -Double.infinity
    private var lastBattery = -Double.infinity

    func suspend() { smc = nil }

    func sample(_ wanted: Set<Metric>, first: Bool) -> Snapshot {
        if wanted.contains(.cpu) {
            var ticks = CPUTicks()
            if cpu_ticks(&ticks) != 0 {
                let now = uptime()
                if first && now - lastCPU > 8 {
                    previous = nil
                    latest.trend.removeAll(keepingCapacity: true)
                }
                latest.cpu = previous.flatMap { cpuUsage(from: $0, to: ticks) }
                lastCPU = now
                if let value = latest.cpu {
                    if latest.trend.count >= 30 { latest.trend.removeFirst() }
                    latest.trend.append(value)
                }
                previous = ticks
            } else { latest.cpu = nil; previous = nil }
        }
        if wanted.contains(.network) {
            var counters = [LinkBytes](repeating: LinkBytes(), count: 16)
            let n = network_counters(&counters, Int32(counters.count))
            let current = Array(counters.prefix(max(0, Int(n))))
            let now = uptime()
            latest.network = first && now - lastNetwork > 8 ? nil : Transfer.delta(links, current, elapsed: now - lastNetwork)
            links = current
            lastNetwork = now
        }
        if wanted.contains(.memory) {
            let swap = swap_used()
            latest.swap = swap >= 0 ? Double(swap) / 1073741824 : nil
            let used = memory_used()
            let total = ProcessInfo.processInfo.physicalMemory
            latest.memory = used > 0 && total > 0 ?
                Capacity(used: Double(min(total, used)) / 1073741824, total: Double(total) / 1073741824) : nil
        }
        if wanted.contains(.disk), uptime() - lastDisk >= 30 {
            lastDisk = uptime()
            latest.disk = Self.disk()
        }
        if !wanted.isDisjoint(with: [.battery, .health, .cycles]), uptime() - lastBattery >= 15 {
            lastBattery = uptime()
            latest.battery = Battery.read()
        }
        if first && wanted.isDisjoint(with: [.fans, .cpuTemp, .gpuTemp, .batteryTemp]) { smc = nil }
        if !wanted.isDisjoint(with: [.fans, .cpuTemp, .gpuTemp, .batteryTemp]) {
            if smc == nil { smc = try? SMC() }
            if wanted.contains(.cpuTemp) {
                latest.cpuTemp = temperature(["TCMb"]) ?? temperature(["Tp05","Tp0D","Tp0L","Tp0b","Tp0h","Tp0n","Te05","Te0H","Te0Q","Te0S"])
            }
            if wanted.contains(.gpuTemp) { latest.gpuTemp = temperature(["Tg05","Tg0D","Tg0L","Tg01","Tg09"]) }
            if wanted.contains(.batteryTemp) { latest.batteryTemp = temperature(["TB0T", "TB1T"]) }
            if wanted.contains(.fans) {
                do {
                    latest.fans = try smc?.reading()
                    latest.fanError = smc == nil ? tr("无法连接 AppleSMC", "AppleSMC unavailable") : nil
                } catch {
                    latest.fans = nil
                    latest.fanError = error.localizedDescription
                    smc = nil
                }
            }
        }
        return latest
    }

    private func temperature(_ keys: [String]) -> Double? {
        let values = keys.compactMap { try? smc?.number($0) }.filter { (10...125).contains($0) }
        return values.isEmpty ? nil : Double(values.reduce(0, +)) / Double(values.count)
    }

    private static func disk() -> Capacity? {
        let url = URL(fileURLWithPath: "/System/Volumes/Data")
        guard let values = try? url.resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityKey]),
              let total = values.volumeTotalCapacity, let free = values.volumeAvailableCapacity,
              total > 0, free >= 0, free <= total else { return nil }
        return Capacity(used: Double(total - free) / 1e9, total: Double(total) / 1e9)
    }
}
