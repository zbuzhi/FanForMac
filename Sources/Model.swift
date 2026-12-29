import Foundation
import Combine
import ServiceManagement
import UserNotifications

@MainActor
final class Model: ObservableObject {
    @Published var preferences: Preferences {
        didSet {
            UserDefaults.standard.set(try? JSONEncoder().encode(preferences), forKey: Preferences.key)
            if preferences.alerts != oldValue.alerts {
                let enabled = preferences.alerts
                let old = oldValue.alerts
                if !enabled.heat || enabled.degrees != old.degrees || enabled.seconds != old.seconds {
                    monitor.heat.interrupt()
                }
                if !enabled.storage || enabled.freePercent != old.freePercent { monitor.disk.interrupt() }
                warnings = monitor.warnings
                if warnings.isEmpty { pendingEvents.removeAll() }
                if (enabled.heat && !old.heat) || (enabled.storage && !old.storage) {
                    requestNotifications()
                }
            }
            restart()
        }
    }
    @Published private(set) var snapshot = Snapshot()
    @Published var seconds = 30
    @Published private(set) var busy = false
    @Published private(set) var stopping = false
    @Published private(set) var remaining: Int?
    @Published private(set) var note: String?
    @Published var alert: String?
    @Published var settings = false {
        didSet { if settings != oldValue { detail = nil; restart() } }
    }
    @Published var detail: Metric? {
        didSet { if (detail == nil) != (oldValue == nil) { restart() } }
    }
    @Published private(set) var pressure: MemoryPressure?
    @Published private(set) var warnings: [String] = []
    @Published private(set) var notificationsDenied = false
    private var monitor = AlertMonitor()
    private var pendingApproval = false
    private var pendingEvents = [String]()
    @Published private(set) var login = SMAppService.mainApp.status

    init(snapshot: Snapshot = Snapshot(), preferences: Preferences = .load(),
         pressure: MemoryPressure? = MemoryPressure(rawValue: pressure_level())) {
        self.pressure = pressure
        self.snapshot = snapshot
        self.preferences = preferences
    }

    func setLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
        } catch { alert = error.localizedDescription }
        login = SMAppService.mainApp.status
    }

    private let sampler = Sampler()
    private var task: Task<Void, Never>?
    private var scheduled: SamplingPlan?
    private var session: Session?
    private var deadline: Double?
    private var visible = false
    private var sleeping = false
    var onMenu: (MenuDisplay) -> Void = { _ in }
    private var previousMenu: MenuDisplay?
    var menu: MenuDisplay {
        let time = remaining.map { String(format: "%d:%02d", $0 / 60, $0 % 60) } ?? "…"
        return MenuDisplay(preferences, data: snapshot, pressure: pressure, warning: !warnings.isEmpty,
                           countdown: busy ? (stopping ? "…" : time) : nil)
    }

    func updatePressure(_ level: MemoryPressure?) {
        if pressure != level {
            pressure = level
            updateTitle()
        }
    }
    var onFailure: (String) -> Void = { _ in }

    var needsRestore: Bool { !busy && snapshot.fans?.controllable == true && snapshot.fans?.automatic == false }
    func shows(_ m: Metric) -> Bool { !preferences.hidden.contains(m) || (m == .fans && busy) }

    func panel(_ open: Bool) {
        visible = open
        if open {
            login = SMAppService.mainApp.status
            updatePressure(MemoryPressure(rawValue: pressure_level()))
        } else {
            detail = nil
            settings = false
        }
        restart()
    }

    func sleep(_ flag: Bool) {
        sleeping = flag
        if flag {
            stop()
            detail = nil
            monitor.heat.interrupt()
            monitor.disk.interrupt()
            warnings = []
        } else { updatePressure(MemoryPressure(rawValue: pressure_level())) }
        restart()
    }

    func restart() {
        updateTitle()
        var plan = SamplingPlan(preferences: preferences, dashboard: visible && !settings && detail == nil, busy: busy)
        // The stored plan has no elapsed deadlines. Reordering pins or
        // switching the label style should never reset the sampler.
        let desired = sleeping || plan.idle ? nil : plan
        guard desired != scheduled else { return }
        scheduled = desired
        task?.cancel()
        guard desired != nil else {
            task = nil
            Task { await sampler.suspend() }
            return
        }

        task = Task { [weak self, sampler] in
            var first = true
            while !Task.isCancelled {
                let (wanted, next) = plan.due(at: uptime(), first: first)
                if !wanted.isEmpty {
                    let reading = await sampler.sample(wanted, first: first)
                    guard !Task.isCancelled, let self else { return }
                    self.snapshot = reading
                    self.trackRun()
                    self.checkAlerts(wanted)
                    self.updateTitle()
                    first = false
                }
                try? await Task.sleep(for: .seconds(max(0.05, next - uptime())), tolerance: .milliseconds(plan.busy ? 25 : 150))
            }
        }
    }

    private func updateTitle() {
        let display = menu
        guard display != previousMenu else { return }
        previousMenu = display
        onMenu(display)
    }

    private func requestNotifications() {
        guard !pendingApproval else { return }
        pendingApproval = true
        Task {
            let allowed = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert])
            pendingApproval = false
            notificationsDenied = allowed != true
            let events = pendingEvents
            pendingEvents.removeAll()
            if !notificationsDenied && !warnings.isEmpty { notify(events) }
        }
    }

    func refreshNotificationStatus() {
        guard preferences.alerts.heat || preferences.alerts.storage else { return }
        Task {
            let settings = await UNUserNotificationCenter.current().notificationSettings()
            notificationsDenied = settings.authorizationStatus == .denied
        }
    }

    private func checkAlerts(_ metrics: Set<Metric>) {
        guard preferences.alerts.heat || preferences.alerts.storage else { return }
        let events = monitor.evaluate(snapshot, metrics: metrics, options: preferences.alerts, now: uptime())
        if warnings != monitor.warnings { warnings = monitor.warnings }
        guard !events.isEmpty else { return }
        if pendingApproval { pendingEvents += events }
        else { notify(events) }
    }

    private func notify(_ events: [String]) {
        guard !events.isEmpty else { return }
        let content = UNMutableNotificationContent()
        content.title = "FanForMac"
        content.body = events.joined(separator: "\n")
        let request = UNNotificationRequest(identifier: "FanForMac.alert", content: content, trigger: nil)
        Task {
            do { try await UNUserNotificationCenter.current().add(request) }
            catch { notificationsDenied = true }
        }
    }

    private func trackRun() {
        guard busy, !stopping else { return }
        guard let sample = snapshot.fans else { stop(); return }
        if sample.maxRequested {
            let end = deadline ?? uptime() + Double(seconds)
            deadline = end
            remaining = max(0, Int(ceil(end - uptime())))
        }
    }

    var status: String {
        guard let state = snapshot.fans, state.controllable else { return tr("只读", "Read only") }
        if stopping { return tr("恢复中", "Restoring") }
        if busy {
            if state.maxRequested { return state.atSpeed ? tr("全速运行", "Full speed") : tr("正在提速", "Ramping up") }
            return state.automatic && remaining == nil ? tr("等待授权", "Authorizing") : tr("切换中", "Switching")
        }
        return state.automatic ? tr("系统自动", "Automatic") : tr("手动控制", "Manual")
    }

    var hint: String {
        if stopping { return tr("正在确认系统已接管风扇…", "Checking fan control…") }
        if busy {
            if remaining != nil { return tr("收起面板后继续运行，到时自动恢复", "The timer continues with the panel closed.") }
            return tr("授权后，系统可能需要约 18 秒交出控制权", "Allow up to 18 seconds after authorization.")
        }
        if needsRestore { return tr("检测到手动控制，请先退出其他风扇工具", "Close other fan tools before restoring.") }
        return note ?? tr("需管理员授权，结束后恢复系统自动控速", "Admin approval required. Restores automatic control.")
    }

    func start(restore: Bool = false) {
        guard !busy, Mac.profile != nil, let state = snapshot.fans, state.controllable,
              restore == needsRestore else { return }
        var args = ["auto"]
        if !restore {
            do {
                let token = try Session.create()
                session = token
                args = ["boost", String(seconds), String(token.pid), token.id.uuidString]
            } catch {
                alert = error.localizedDescription
                return
            }
        }
        busy = true
        stopping = restore
        note = nil
        restart()
        Task {
            var failure: String?
            do {
                note = try await Task.detached(priority: .userInitiated) { [args] in
                    try Authorization.run(args)
                }.value
            } catch {
                failure = error.localizedDescription
            }
            session?.cancel()
            session = nil
            deadline = nil
            remaining = nil
            busy = false
            stopping = false
            restart()
            if let failure { onFailure(failure) }
        }
    }

    func stop() {
        guard let session else { return }
        stopping = true
        session.cancel()
        updateTitle()
    }
}
