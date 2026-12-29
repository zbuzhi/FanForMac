import Foundation

enum Authorization {
    // Never interpolate paths or values into AppleScript source. Copy the
    // helper into a private directory before checking its build-time digest,
    // so a replacement in Downloads cannot race verification and execution.
    static func command(helper: String, arguments: [String], digest: String) -> String {
        func quote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
        let args = arguments.map(quote).joined(separator: " ")
        return """
        set -eu
        umask 077
        d=$(/usr/bin/mktemp -d /private/tmp/FanForMac.run.XXXXXXXX)
        trap '/bin/rm -f "$d/fanctl"; /bin/rmdir "$d"' EXIT
        /bin/cat \(quote(helper)) > "$d/fanctl"
        sum=$(/usr/bin/openssl dgst -sha256 -r "$d/fanctl")
        [ "${sum%% *}" = \(quote(digest)) ] || { echo 'FanForMac: helper verification failed' >&2; exit 1; }
        /bin/chmod 700 "$d/fanctl"
        /usr/bin/env -i FFM_LANG=\(chinese ? "zh" : "en") "$d/fanctl" \(args)
        """
    }

    static let script = """
        on run argv
            try
                with timeout of 420 seconds
                    do shell script (item 1 of argv) with prompt (item 2 of argv) with administrator privileges
                end timeout
                return "OK"
            on error msg number code
                if code is -128 then return "CANCEL"
                return "ERROR " & msg
            end try
        end run
        """

    static func run(_ arguments: [String]) throws -> String {
        guard let helper = Bundle.main.url(forAuxiliaryExecutable: "fanctl") else {
            throw FanError(tr("找不到风扇控制组件。", "Fan helper missing."))
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        let prompt = tr("FanForMac 需要管理员权限来临时调整风扇转速。", "FanForMac needs permission to adjust the fans temporarily.")
        process.arguments = ["-e", script, command(helper: helper.path, arguments: arguments, digest: helperDigest), prompt]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let output = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        if process.terminationStatus == 0 {
            switch output {
            case "OK": return tr("已恢复系统自动控速", "Automatic control restored")
            case "CANCEL": return tr("已取消授权", "Authorization cancelled")
            default: break
            }
        }
        if output.hasPrefix("ERROR ") { throw FanError(String(output.dropFirst(6))) }
        throw FanError(output.isEmpty ? tr("系统授权失败，请重试。", "Authorization failed.") : output)
    }
}
