import Foundation

private final class FakeSMC: FanHardware {
    var profile = FanProfile.managed
    var missingTarget = false
    var flags: [String: UInt8] = ["Ftst": 0, "F0Md": 3, "F1Md": 3]
    var targets: [Float] = [1400, 1500]
    let limits: [Float] = [5349, 5777]
    var writes = [String]()
    var time = 0.0
    var delay = 0.0
    var ignoreTarget = false
    var rejectSecond = false
    var stalled = false
    var failedRestore = false
    var sensorFailure = false
    var systemTakesOver = false
    var stopAt = Double.infinity
    var control: FanControl {
        FanControl(device: self, profile: profile, cancelled: { self.time >= self.stopAt },
                   now: { self.time }, pause: { self.time += $0 })
    }

    func reading() throws -> Reading {
        if sensorFailure && time > 1 { throw FanError("传感器异常") }
        if systemTakesOver && time > 2 { flags["F0Md"] = 3 }
        return Reading(profile: profile, testMode: profile.usesTestFlag ? flags["Ftst"] == 1 : nil, fans: (0..<profile.count).map { i in
            Fan(current: stalled ? 0 : targets[i], target: missingTarget ? nil : targets[i], maximum: limits[i], mode: flags["F\(i)Md"]!)
        })
    }

    func byte(_ key: String) throws -> UInt8 { flags[key]! }

    func flag(_ key: String, _ enabled: Bool) throws {
        writes.append("\(key)=\(enabled)")
        if key == "F0Md" && enabled && time < delay { throw SMCError(key: key, code: 0x82) }
        if failedRestore && key == "F0Md" && !enabled { throw FanError("写入失败") }
        flags[key] = enabled ? 1 : 0
    }

    func maximum(_ index: Int) throws {
        if index == 1 && rejectSecond { throw FanError("第二只风扇写入失败") }
        if !ignoreTarget { targets[index] = limits[index] }
    }

    var automatic: Bool { flags["Ftst"] == 0 && flags["F0Md"] != 1 && flags["F1Md"] != 1 }
}

@main
struct Tests {
    static func main() throws {
        func run(_ name: String, failure: String? = nil, automatic: Bool = true, seconds: Int = 30,
                 _ configure: (FakeSMC) -> Void = { _ in }) -> FakeSMC {
            let fake = FakeSMC()
            configure(fake)
            do {
                try fake.control.boost(seconds: seconds)
                precondition(failure == nil, name + " should fail")
            } catch {
                precondition(failure.map { error.localizedDescription.contains($0) } == true,
                             name + " unexpected error: " + error.localizedDescription)
            }
            precondition(fake.automatic == automatic, name + " unexpected final state")
            print("✓", name)
            return fake
        }

        let normal = run("独立上限与定时恢复") { $0.delay = 5 }
        precondition(normal.targets == normal.limits && (35...36).contains(normal.time))
        precondition(normal.writes.last == "Ftst=false")
        let manual = run("跳过已有手动模式", failure: "手动模式", automatic: false) { $0.flags["F0Md"] = 1 }
        precondition(manual.writes.isEmpty)
        let cancelled = run("授权前取消") { $0.stopAt = 0 }
        precondition(cancelled.writes.isEmpty)
        let short = run("提前停止") { $0.stopAt = 2 }
        precondition(short.time < 3)
        let waiting = run("等待系统交出控制权时退出") { $0.delay = 10; $0.stopAt = 2 }
        precondition(waiting.time < 3)
        _ = run("系统拒绝控制", failure: "未交出") { $0.delay = 30 }
        _ = run("写入部分失败回滚", failure: "第二只") { $0.rejectSecond = true }
        _ = run("固件忽略目标", failure: "目标转速") { $0.ignoreTarget = true }
        _ = run("转速未提升", failure: "95%") { $0.stalled = true }
        _ = run("传感器中断", failure: "传感器") { $0.sensorFailure = true }
        _ = run("系统收回控制", failure: "发生变化") { $0.systemTakesOver = true }
        let bad = run("恢复失败明确告警", failure: "无法确认", automatic: false) { $0.failedRestore = true }
        precondition(bad.flags["F1Md"] == 0 && bad.flags["Ftst"] == 0)
        bad.failedRestore = false
        try bad.control.restore()
        precondition(bad.automatic)
        let invalid = run("拒绝越界时长", failure: "时长", seconds: 301)
        precondition(invalid.writes.isEmpty)
        for (id, layout) in [("MacBookPro17,1", FanProfile.single), ("Mac14,7", .single),
                             ("MacBookPro18,2", .dual), ("Mac14,9", .dual), ("Mac15,6", .managed),
                             ("Mac16,8", .managed)] {
            precondition(FanProfile.forModel(id) == layout)
            let result = run(id + " 控制与恢复") { $0.profile = layout }
            precondition(result.writes.contains("Ftst=true") == layout.usesTestFlag)
            precondition(result.writes.contains("F1Md=true") == (layout.count == 2))
            precondition(result.targets[0] == result.limits[0])
        }
        precondition(FanProfile.forModel("Mac14,2") == nil && FanProfile.forModel("unknown") == nil)
        let missing = run("预检失败保持只读", failure: "接口检查") { $0.missingTarget = true }
        precondition(missing.writes.isEmpty)
        let one = Fan(current: 3000, target: 3000, maximum: 5000, mode: 0)
        precondition(!Reading(profile: .managed, testMode: nil, fans: [one, one]).controllable)
        precondition(!Reading(profile: .dual, testMode: nil, fans: [one]).controllable)
        precondition(!Reading(profile: .single, testMode: true, fans: [one]).controllable)
        _ = run("双风扇直控部分写入回滚", failure: "第二只") { $0.profile = .dual; $0.rejectSecond = true }
        let session = try Session.create()
        precondition(session.active)
        session.cancel()
        precondition(!session.active)
        print("✓ 应用停止信号")
    }
}
