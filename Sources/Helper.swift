import Foundation

@main
struct Helper {
    private static let usage = FanError("fanctl status | boost <10-300 seconds> | auto")

    static func main() {
        do {
            try run(Array(CommandLine.arguments.dropFirst()))
        } catch {
            FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
            exit(1)
        }
    }

    static func run(_ args: [String]) throws {
        if args == ["status"] {
            let state = try SMC().reading()
            let model = Mac.model + (Mac.experimental && state.controllable ? " experimental" : "")
            print(model, state.controllable ? (state.automatic ? "auto" : "manual") : "read-only")
            for (i, fan) in state.fans.enumerated() {
                let target = fan.target.map { String(Int($0.rounded())) } ?? "—"
                print("Fan \(i+1)  actual=\(Int(fan.current.rounded()))  target=\(target)  max=\(Int(fan.maximum)) RPM")
            }
            return
        }

        var session: Session?
        var duration: Int?
        if args.first == "boost", args.count == 2 || args.count == 4,
           let seconds = Int(args[1]), (10...300).contains(seconds) {
            duration = seconds
            if args.count == 4 {
                guard let pid = pid_t(args[2]), pid > 1, let id = UUID(uuidString: args[3]) else { throw usage }
                session = Session(pid: pid, id: id)
            }
        } else if args != ["auto"] {
            throw usage
        }

        guard geteuid() == 0 else { throw FanError(tr("调整风扇需要管理员权限。", "Admin permission required.")) }
        guard let profile = Mac.profile else { throw FanError(tr("此机型仅支持监测", "Monitoring only on this Mac")) }
        observe_signals()
        let lock = open("/private/var/run/FanForMac.lock", O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard lock >= 0 else { throw FanError(tr("无法锁定控制会话", "Could not lock fan session")) }
        defer { close(lock) }
        guard flock(lock, LOCK_EX | LOCK_NB) == 0 else {
            throw FanError(tr("已有风扇控制程序正在运行", "Another FanForMac session is active"))
        }
        let device = try SMC()
        _ = try device.controlFlags(profile)
        let control = FanControl(device: device, profile: profile, cancelled: {
            stop_requested() != 0 || session?.active == false
        })
        if let seconds = duration {
            try control.boost(seconds: seconds)
        } else {
            try control.restore()
        }
        print(tr("已恢复系统自动控速", "Automatic control restored"))
    }
}
