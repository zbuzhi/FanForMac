import Foundation

enum MemoryPressure: Int32 {
    case normal = 1, warning = 2, critical = 4

    var title: String {
        switch self {
        case .normal: return tr("正常", "Normal")
        case .warning: return tr("偏高", "Elevated")
        case .critical: return tr("紧张", "Critical")
        }
    }
}

struct RankedProcess: Identifiable {
    let id: Int32
    let name: String
    let value: Double

    func text(cpu: Bool) -> String {
        if cpu { return String(format: "%.1f%%", value * 100) }
        if value >= 1073741824 { return String(format: "%.2f GB", value / 1073741824) }
        return String(format: "%.0f MB", value / 1048576)
    }
}

// Owned by the detail view's task. Dropping that task also drops the CPU baseline.
struct ProcessSample {
    let time: UInt64
    let rows: [ProcessUsage]

    static func read() -> ProcessSample {
        let capacity = min(65536, max(128, Int(process_usage(nil, 0)) + 64))
        var rows = [ProcessUsage](repeating: ProcessUsage(), count: capacity)
        let count = max(0, Int(process_usage(&rows, Int32(capacity))))
        rows.removeLast(capacity - count)
        return ProcessSample(time: mach_absolute_time(), rows: rows)
    }

    // Both clocks are Mach absolute ticks. 1.0 represents one fully used core.
    // A PID plus its original start time prevents reuse from producing a spike.
    func top(previous: ProcessSample?, label: (Int32) -> String = name) -> [RankedProcess] {
        var baseline = [Int32: ProcessUsage]()
        if let previous {
            guard previous.time < time else { return [] }
            baseline.reserveCapacity(previous.rows.count)
            for row in previous.rows { baseline[row.pid] = row }
        }
        var best: [(pid: Int32, value: Double)] = []
        for row in rows {
            let value: Double
            if let previous {
                guard let old = baseline[row.pid], row.start == old.start, row.ticks >= old.ticks else { continue }
                value = Double(row.ticks - old.ticks) / Double(time - previous.time)
            } else {
                value = Double(row.footprint)
            }
            if best.count == 5 && value <= best[4].value { continue }
            let index = best.firstIndex { $0.value < value } ?? best.count
            best.insert((row.pid, value), at: index)
            if best.count > 5 { best.removeLast() }
        }
        return best.map { RankedProcess(id: $0.pid, name: label($0.pid), value: $0.value) }
    }

    private static func name(_ pid: Int32) -> String {
        var buffer = [CChar](repeating: 0, count: 256)
        let n = Int(process_label(pid, &buffer, UInt32(buffer.count)))
        guard n > 0 else { return "PID \(pid)" }
        return String(decoding: buffer.prefix(n).map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }
}

actor ProcessSampler {
    private var previous: ProcessSample?

    func sample(cpu: Bool) -> [RankedProcess]? {
        let current = ProcessSample.read()
        if cpu {
            defer { previous = current }
            guard let previous else { return nil }
            return current.top(previous: previous)
        }
        return current.top(previous: nil)
    }
}
