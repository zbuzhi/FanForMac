import Foundation

// The standalone helper can run outside the localized app bundle.
let chinese = ProcessInfo.processInfo.environment["FFM_LANG"].map { $0 == "zh" }
    ?? (Locale.preferredLanguages.first?.hasPrefix("zh") == true)
func tr(_ zh: String, _ en: String) -> String { chinese ? zh : en }
func uptime() -> Double { Double(clock_gettime_nsec_np(CLOCK_MONOTONIC)) / 1e9 }

enum Mac {
    private static func string(_ name: String) -> String {
        var buffer = [CChar](repeating: 0, count: 128)
        var size = buffer.count
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return "—" }
        return String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }
    static let model = string("hw.model")
    static let chip = string("machdep.cpu.brand_string")
    static let profile = FanProfile.forModel(model)
    static var experimental: Bool { profile != nil && model != "Mac15,7" }
}

// Only explicit, known layouts can request writes. M1/M2 use the per-fan
// mode directly. On newer models the firmware must also expose Ftst.
enum FanProfile {
    case single, dual, managed
    var count: Int { self == .single ? 1 : 2 }
    var usesTestFlag: Bool { self == .managed }
    var modes: [String] { self == .single ? ["F0Md"] : ["F0Md", "F1Md"] }

    static func forModel(_ id: String) -> FanProfile? {
        switch id {
        case "MacBookPro17,1", "Mac14,7": return .single
        case "MacBookPro18,1", "MacBookPro18,2", "MacBookPro18,3", "MacBookPro18,4",
             "Mac14,5", "Mac14,6", "Mac14,9", "Mac14,10": return .dual
        case "Mac15,6", "Mac15,7", "Mac15,8", "Mac15,9", "Mac15,10", "Mac15,11",
             "Mac16,5", "Mac16,6", "Mac16,7", "Mac16,8": return .managed
        default: return nil
        }
    }
}

struct FanError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
    init(_ message: String) { self.message = message }
}

struct SMCError: LocalizedError {
    let key: String
    let code: Int32
    var errorDescription: String? {
        "\(key) " + tr("操作失败", "failed") + " (0x\(String(UInt32(bitPattern: code), radix: 16)))"
    }
}

struct Fan {
    let current: Float
    let target: Float?
    let maximum: Float
    let mode: UInt8?
    var automatic: Bool { mode == 0 || mode == 3 }
    var maxRequested: Bool { mode == 1 && abs((target ?? 0) - maximum) <= 2 }
    var atSpeed: Bool { current >= maximum * 0.95 }
}

struct Reading {
    let profile: FanProfile?
    let testMode: Bool?
    let fans: [Fan]
    var controllable: Bool {
        guard let profile, profile.count == fans.count else { return false }
        guard profile.usesTestFlag ? testMode != nil : testMode != true else { return false }
        return fans.allSatisfy {
            guard let target = $0.target else { return false }
            return ($0.automatic || $0.mode == 1) && (0...12000).contains(target)
                && (1000...10000).contains($0.maximum) && (0...12000).contains($0.current)
        }
    }
    var automatic: Bool { controllable && testMode != true && fans.allSatisfy(\.automatic) }
    var maxRequested: Bool {
        controllable && (profile?.usesTestFlag != true || testMode == true) && fans.allSatisfy(\.maxRequested)
    }
    var atSpeed: Bool { !fans.isEmpty && fans.allSatisfy(\.atSpeed) }
}

final class SMC {
    let connection: UInt32

    init() throws {
        var handle: UInt32 = 0
        let result = smc_open(&handle)
        guard result == 0 else { throw SMCError(key: "AppleSMC", code: result) }
        connection = handle
    }

    deinit { smc_close(connection) }

    private func read<T>(_ key: String, type: UInt32) throws -> T {
        var value = SMCValue()
        let result = smc_read(connection, key, &value)
        guard result == 0 else { throw SMCError(key: key, code: result) }
        guard value.type == type, value.size == MemoryLayout<T>.size else {
            throw FanError(tr("不支持的传感器格式", "Unsupported sensor format") + " (\(key))")
        }
        return withUnsafeBytes(of: value.data) { $0.loadUnaligned(as: T.self) }
    }

    func byte(_ key: String) throws -> UInt8 { try read(key, type: 0x75693820) }
    func number(_ key: String) throws -> Float { try read(key, type: 0x666c7420) }

    private func rpm(_ key: String) throws -> Float {
        let speed = try number(key)
        guard speed.isFinite, (0...12000).contains(speed) else {
            throw FanError(tr("转速读数异常", "Invalid rpm") + " (\(key))")
        }
        return speed
    }

    func controlFlags(_ profile: FanProfile) throws -> (test: Bool?, modes: [UInt8]) {
        guard Int(try byte("FNum")) == profile.count else {
            throw FanError(tr("风扇数量不匹配", "Unexpected fan count"))
        }
        var test: UInt8?
        do { test = try byte("Ftst") }
        catch let e as SMCError where e.code == 0x84 && !profile.usesTestFlag { test = nil }
        let modes = try profile.modes.map { try byte($0) }
        guard (test ?? 0) <= 1, profile.usesTestFlag || test != 1,
              modes.allSatisfy({ [0, 1, 3].contains($0) }) else {
            throw FanError(tr("风扇控制状态不兼容", "Unsupported fan state"))
        }
        return (test.map { $0 == 1 }, modes)
    }

    func reading() throws -> Reading {
        let count = Int(try byte("FNum"))
        guard count <= 2 else { throw FanError(tr("未知风扇布局", "Unknown fan layout")) }
        let flags = Mac.profile.flatMap { $0.count == count ? try? controlFlags($0) : nil }
        let fans = try (0..<count).map { i in
            let key = "F\(i)"
            let speed = try rpm(key + "Ac")
            let maximum = try rpm(key + "Mx")
            guard (1000...10000).contains(maximum) else {
                throw FanError(tr("风扇上限异常", "Invalid fan limit"))
            }
            return Fan(current: speed, target: flags == nil ? nil : try? rpm(key + "Tg"),
                       maximum: maximum, mode: flags?.modes[i])
        }
        return Reading(profile: Mac.profile, testMode: flags?.test, fans: fans)
    }
}

// The helper only checks the random marker and the client PID. It never
// opens or writes to a path supplied by the app during a session.
struct Session {
    let pid: pid_t
    let id: UUID
    private var path: String { "/private/tmp/FanForMac-\(id.uuidString)" }

    static func create() throws -> Session {
        let session = Session(pid: getpid(), id: UUID())
        guard mkdir(session.path, 0o700) == 0 else { throw FanError(tr("无法创建运行标记", "Could not create session marker")) }
        return session
    }

    var active: Bool {
        var info = stat()
        return pid > 1 && kill(pid, 0) == 0 && lstat(path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFDIR
    }

    func cancel() { _ = rmdir(path) }
}
