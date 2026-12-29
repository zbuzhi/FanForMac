import SwiftUI
import ServiceManagement

struct SettingsView: View {
    @ObservedObject var model: Model
    @State private var section = 0

    var body: some View {
        VStack(spacing: 12) {
            Picker(tr("设置", "Settings"), selection: $section) {
                Text(tr("显示", "Display")).tag(0)
                Text(tr("菜单栏", "Menu bar")).tag(1)
                Text(tr("提醒", "Alerts")).tag(2)
            }.pickerStyle(.segmented).labelsHidden()
            switch section {
            case 1: layout
            case 2: alerts
            default: metrics
            }
            Divider()
            HStack {
                if model.login == .requiresApproval {
                    Button(tr("在登录项中批准", "Approve in Login Items")) {
                        SMAppService.openSystemSettingsLoginItems()
                    }
                } else {
                    Toggle(tr("登录时启动", "Launch at login"), isOn: Binding(
                        get: { model.login == .enabled }, set: model.setLogin))
                }
                Spacer()
                Button(tr("恢复默认", "Reset")) { model.preferences = Preferences() }
                Button(tr("完成", "Done")) { model.settings = false }.buttonStyle(.borderedProminent)
            }
        }
    }

    private var metrics: some View {
        VStack(spacing: 9) {
            HStack {
                Text(tr("显示项目", "Metrics")).font(.headline)
                Spacer()
                Text(tr("面板", "Panel")).frame(width: 60)
                Text(tr("菜单栏", "Menu bar")).frame(width: 66)
            }
            ForEach(Metric.allCases, id: \.self) { m in
                HStack {
                    Image(systemName: m.icon).frame(width: 18).foregroundStyle(.secondary)
                    Text(m.title)
                    Spacer()
                    Toggle(tr("面板显示", "Panel ") + m.title, isOn: Binding(get: { model.shows(m) }, set: { on in
                        if on { model.preferences.hidden.remove(m) } else { model.preferences.hidden.insert(m) }
                    })).frame(width: 60).disabled(m == .fans && model.busy)
                    Toggle(tr("菜单栏显示", "Menu bar ") + m.title, isOn: Binding(
                        get: { model.preferences.pinned.contains(m) },
                        set: { model.preferences.pin(m, $0) }
                    )).frame(width: 66).disabled(model.preferences.pinned.count >= 3 && !model.preferences.pinned.contains(m))
                }.toggleStyle(.checkbox).labelsHidden()
            }
            Text(tr("菜单栏最多 3 项，全部取消则只显示图标", "Pin up to 3 metrics. Clear all for icon only."))
                .font(.caption).foregroundStyle(.secondary)
            Divider()
            Picker(tr("面板刷新", "Refresh"), selection: $model.preferences.interval) {
                ForEach([1, 2, 5], id: \.self) { n in Text(tr("\(n) 秒", "\(n) sec")).tag(n) }
            }.pickerStyle(.segmented)
        }
    }

    private var layout: some View {
        VStack(spacing: 14) {
            Picker(tr("布局", "Layout"), selection: $model.preferences.compact) {
                Text(tr("单行", "One row")).tag(false)
                Text(tr("双行紧凑", "Two rows")).tag(true)
            }.pickerStyle(.segmented)
            let display = model.menu
            HStack(spacing: 4) {
                if let image = display.image() { Image(nsImage: image) }
                if !display.compact { Text(display.text).font(.system(size: 12)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7) }
            }
            .frame(maxWidth: .infinity, minHeight: 42)
            .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 9))
            if model.preferences.pinned.isEmpty {
                Text(tr("当前只显示风扇图标", "Only the fan icon is shown")).foregroundStyle(.secondary)
                Button(tr("选择常显项目", "Choose pinned items")) { section = 0 }
            } else {
                ForEach(model.preferences.pinned, id: \.self) { m in
                    HStack {
                        Image(systemName: m.icon).frame(width: 18).foregroundStyle(.secondary)
                        Text(m.title)
                        Spacer()
                        Button { model.preferences.move(m, by: -1) } label: { Image(systemName: "arrow.up") }
                            .disabled(model.preferences.pinned.first == m)
                            .accessibilityLabel(tr("前移", "Move earlier ") + m.title)
                        Button { model.preferences.move(m, by: 1) } label: { Image(systemName: "arrow.down") }
                            .disabled(model.preferences.pinned.last == m)
                            .accessibilityLabel(tr("后移", "Move later ") + m.title)
                    }
                }
                Text(tr("从上到下对应菜单栏从左到右的顺序。", "Items appear left to right in this order."))
                    .foregroundStyle(.secondary).font(.caption)
            }
        }
    }

    private var alerts: some View {
        VStack(alignment: .leading, spacing: 13) {
            Toggle(tr("CPU 持续高温", "Sustained CPU temperature"), isOn: $model.preferences.alerts.heat)
                .toggleStyle(.switch)
            if model.preferences.alerts.heat {
                Stepper(tr("温度达到 ", "At least ") + "\(model.preferences.alerts.degrees)°C",
                        value: $model.preferences.alerts.degrees, in: 70...100, step: 5)
                Picker(tr("持续时间", "Duration"), selection: $model.preferences.alerts.seconds) {
                    ForEach([30, 60, 120, 300], id: \.self) { n in
                        Text(n < 60 ? tr("30 秒", "30 sec") : tr("\(n / 60) 分", "\(n / 60) min")).tag(n)
                    }
                }.pickerStyle(.segmented)
            }
            Divider()
            Toggle(tr("磁盘空间不足", "Low disk space"), isOn: $model.preferences.alerts.storage)
                .toggleStyle(.switch)
            if model.preferences.alerts.storage {
                Stepper(tr("可用空间低于 ", "Less than ") + "\(model.preferences.alerts.freePercent)%" + tr("", " free"),
                        value: $model.preferences.alerts.freePercent, in: 2...25)
            }
            if model.preferences.alerts.storage || model.preferences.alerts.heat {
                Divider()
                Picker(tr("提醒间隔", "Cooldown"), selection: $model.preferences.alerts.cooldownMinutes) {
                    ForEach([15, 30, 60], id: \.self) { n in Text(tr("\(n) 分", "\(n) min")).tag(n) }
                }.pickerStyle(.segmented)
                if model.notificationsDenied {
                    Text(tr("通知不可用，仍会在菜单栏和面板中提示。", "Notifications unavailable. Alerts still appear in the menu bar and panel."))
                        .foregroundStyle(.orange)
                }
            }
            Text(tr("每次异常只提醒一次，恢复后再次触发需满足提醒间隔。提醒不会启动风扇。",
                    "One alert per episode. A new alert requires recovery and the cooldown to pass. Alerts never change fan speed."))
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }.onAppear { model.refreshNotificationStatus() }
    }
}
