import Foundation

protocol FanHardware {
    func reading() throws -> Reading
    func byte(_ key: String) throws -> UInt8
    func flag(_ key: String, _ enabled: Bool) throws
    func maximum(_ index: Int) throws
}

extension SMC: FanHardware {
    func flag(_ key: String, _ enabled: Bool) throws {
        let result = smc_flag(connection, key, enabled ? 1 : 0)
        if result != 0 { throw SMCError(key: key, code: result) }
    }

    func maximum(_ index: Int) throws {
        let result = smc_maximum(connection, UInt8(index))
        if result != 0 { throw SMCError(key: "F\(index)Tg", code: result) }
    }
}

struct FanControl {
    let device: FanHardware
    let profile: FanProfile
    var cancelled: () -> Bool
    var now: () -> Double = uptime
    var pause: (Double) -> Void = { Thread.sleep(forTimeInterval: $0) }
    private struct Stopped: Error {}
    private var modes: [String] { profile.modes }

    func boost(seconds: Int) throws {
        guard (10...300).contains(seconds) else { throw FanError(tr("运行时长须在 10 至 300 秒之间", "Duration must be 10–300 seconds.")) }
        let before = try device.reading()
        guard before.profile == profile && before.controllable else {
            throw FanError(tr("风扇接口检查未通过，仅支持监测。", "Incompatible fan layout. Monitoring only."))
        }
        guard before.automatic else {
            throw FanError(tr("风扇已处于手动模式，请先退出其他控速工具。", "Manual control detected. Close other fan tools first."))
        }
        if cancelled() { return }

        // Include the first write in the recovery path, even if its reply is lost.
        var failure: Error?
        do {
            if profile.usesTestFlag { try device.flag("Ftst", true) }
            try engage()
            try monitor(seconds: seconds)
        } catch is Stopped {
            // A stop request is a normal completion.
        } catch {
            failure = error
        }
        try restore(afterBoost: true)
        if let failure { throw failure }
    }

    private func checkStop() throws {
        if cancelled() { throw Stopped() }
    }

    private func engage() throws {
        let deadline = now() + 18
        for (index, key) in modes.enumerated() {
            while true {
                try checkStop()
                guard now() < deadline else { throw FanError(tr("系统未交出风扇控制权，已取消加速。", "The system did not release fan control.")) }
                do {
                    try device.flag(key, true)
                    break
                } catch let error as SMCError where profile.usesTestFlag && error.code == 0x82 {
                    // M3 firmware can take several seconds to accept manual mode.
                    pause(0.2)
                }
            }
            try device.maximum(index)
        }
        // The SMC can accept writes but report the old values for a few ticks.
        for _ in 0..<10 {
            try checkStop()
            pause(0.15)
            if try device.reading().maxRequested { return }
        }
        throw FanError(tr("未能确认风扇的目标转速，已取消加速。", "Could not confirm fan targets."))
    }

    private func monitor(seconds: Int) throws {
        let start = now()
        var reachedSpeed = false
        while now() - start < Double(seconds) {
            try checkStop()
            let state = try device.reading()
            guard state.maxRequested else { throw FanError(tr("风扇控制模式或目标转速发生变化，已停止加速。", "Fan mode or target changed. Boost stopped.")) }
            reachedSpeed = reachedSpeed || state.atSpeed
            if !state.atSpeed && now() - start >= 20 {
                throw FanError(tr("实测转速低于上限的 95%，已停止加速。", "Actual speed below 95% of maximum. Boost stopped."))
            }
            pause(0.25)
        }
        if !reachedSpeed { throw FanError(tr("本次运行未检测到风扇达到上限的 95%。", "The fans did not reach 95% of their limits.")) }
    }

    func restore(afterBoost: Bool = false) throws {
        // Restore each fan independently. A failed RPM sensor or one failed
        // mode write must never prevent releasing the other fan and Ftst.
        for attempt in 0..<5 {
            let release = afterBoost && attempt == 0
            for key in modes {
                if let mode = try? device.byte(key), (!release && mode == 0) || mode == 3 { continue }
                try? device.flag(key, false)
            }
            if profile.usesTestFlag && (release || (try? device.byte("Ftst")) != 0) { try? device.flag("Ftst", false) }
            pause(0.2)
            let automatic = modes.allSatisfy { key in
                guard let mode = try? device.byte(key) else { return false }
                return mode == 0 || mode == 3
            }
            if automatic && (!profile.usesTestFlag || (try? device.byte("Ftst")) == 0) { return }
            pause(0.2)
        }
        throw FanError(tr("无法确认已恢复自动控速。请重试恢复，若仍失败请重新启动 Mac。", "Could not confirm automatic control. Retry Restore. Restart your Mac if it still fails."))
    }
}
