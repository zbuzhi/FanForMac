import Foundation

@main
struct MetricsTests {
    static func main() throws {
        try featureTests()
        let first = CPUTicks(user: 10, system: 1, idle: 3, nice: 0)
        let second = CPUTicks(user: 30, system: 6, idle: 78, nice: 0)
        precondition(cpuUsage(from: first, to: first) == nil)
        precondition(cpuUsage(from: first, to: second) == 0.25)
        var beforeWrap = first
        beforeWrap.user = UInt32.max - 9
        var afterWrap = first
        afterWrap.user = 0
        afterWrap.idle += 10
        precondition(cpuUsage(from: beforeWrap, to: afterWrap) == 0.5)
        print("✓ CPU tick deltas, zero interval and wraparound")

        let old = [LinkBytes(index: 1, received: 500, sent: 100)]
        let new = [LinkBytes(index: 1, received: 2500, sent: 600), LinkBytes(index: 2, received: 999, sent: 99)]
        let rate = Transfer.delta(old, new, elapsed: 2)
        precondition(rate?.down == 1000 && rate?.up == 250)
        precondition(Transfer.delta(new, old, elapsed: 2) == nil)
        precondition(Transfer.delta(old, new, elapsed: 0) == nil)
        print("✓ Network rate, interface changes and counter resets")

        let pack = Battery(["CurrentCapacity": 42, "MaxCapacity": 100, "CycleCount": 120,
                            "BatteryData": ["DesignCapacity": 8000, "NominalChargeCapacity": 7879]])
        precondition(pack.level == 42 && pack.health == 98 && pack.estimated && pack.cycles == 120)
        let explicit = Battery(["MaximumCapacityPercent": 89, "DesignCapacity": 1, "NominalChargeCapacity": 1])
        precondition(explicit.health == 89 && !explicit.estimated)
        let unknown = Battery(["CurrentCapacity": 90, "MaxCapacity": 100, "DesignCapacity": 0])
        precondition(unknown.health == nil && unknown.cycles == nil)
        precondition(Battery(["CurrentCapacity": 1, "MaxCapacity": 0]).level == nil)
        print("✓ Battery level, health, cycles, missing fields and nested macOS 27 data")

        let monitor = Reading(profile: nil, testMode: nil, fans: [Fan(current: 0, target: nil, maximum: 4000, mode: nil)])
        precondition(!monitor.controllable && !monitor.automatic && !monitor.maxRequested)
        let empty = Reading(profile: nil, testMode: nil, fans: [])
        precondition(!empty.atSpeed && !empty.automatic)
        print("✓ Read-only and fanless layouts")

        let script = NSAppleScript(source: Authorization.script)
        var error: NSDictionary?
        guard script?.compileAndReturnError(&error) == true else { fatalError(String(describing: error)) }
        print("✓ Authorization syntax (no elevation)")

        // Run the exact staging logic as a normal user with an invalid
        // command. The helper exits before opening the hardware.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("FanForMac's test \(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let copy = folder.appendingPathComponent("fanctl").path
        try FileManager.default.copyItem(atPath: ".build/fanctl", toPath: copy)
        func output(_ digest: String) throws -> String {
            let process = Process()
            let pipe = Pipe()
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            process.arguments = ["-c", Authorization.command(helper: copy, arguments: ["invalid"], digest: digest)]
            process.standardError = pipe
            try process.run()
            let result = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            precondition(process.terminationStatus != 0)
            return String(decoding: result, as: UTF8.self)
        }
        let usage = try output(helperDigest)
        let failure = try output("wrong")
        precondition(usage.contains("fanctl status") && failure.contains("verification failed"))
        print("✓ Quoted helper path, invalid command, digest mismatch")
    }
}
