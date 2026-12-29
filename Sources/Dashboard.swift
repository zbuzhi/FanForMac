import SwiftUI


struct Dashboard: View {
    @ObservedObject var model: Model
    @State private var confirmExperimental = false
    @State private var confirmRestore = false
    private var data: Snapshot { model.snapshot }
    private let blue = Color(red: 0.05, green: 0.43, blue: 0.95)

    var body: some View {
        VStack(spacing: 13) {
            header
            Divider()
            if model.settings { SettingsView(model: model) }
            else if model.detail != nil { ProcessView(model: model) }
            else {
                if !model.warnings.isEmpty {
                    Label(model.warnings.joined(separator: " · "), systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange).font(.caption.bold())
                }
                overview
                if model.shows(.fans) { fans }
                if !Metric.allCases.contains(where: model.shows) {
                    Button(tr("选择显示项目", "Choose metrics")) { model.settings = true }
                }
            }
        }
        .padding(17).frame(width: 368).fixedSize(horizontal: false, vertical: true)
        .alert(tr("恢复自动控速？", "Restore automatic control?"), isPresented: $confirmRestore) {
            Button(tr("取消", "Cancel"), role: .cancel) {}
            Button(tr("恢复自动", "Restore")) { model.start(restore: true) }
        } message: {
            Text(tr("请先关闭其他风扇工具。这会结束当前手动控制。", "Close other fan tools first. This will end manual control."))
        }
        .alert(tr("此机型的控速功能仍在实验阶段", "Experimental fan control"), isPresented: $confirmExperimental) {
            Button(tr("取消", "Cancel"), role: .cancel) {}
            Button(tr("继续", "Continue")) { model.start() }
        } message: {
            Text(Mac.model + tr(" 尚未经过本项目实机验证。请退出其他风扇工具，首次建议选择 30 秒。",
                                " has not been tested by this project. Close other fan tools and start with 30 seconds."))
        }
        .alert("FanForMac", isPresented: Binding(get: { model.alert != nil },
                                               set: { if !$0 { model.alert = nil } })) {
            Button(tr("好", "OK")) { model.alert = nil }
        } message: { Text(model.alert ?? "") }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "fanblades.fill").font(.system(size: 20)).foregroundStyle(.white)
                .frame(width: 34, height: 34).background(blue.gradient, in: RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 2) {
                Text("FanForMac").font(.system(size: 16, weight: .bold))
                Text(Mac.chip + "  ·  macOS " + osVersion).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button { model.settings.toggle() } label: {
                Image(systemName: model.settings ? "checkmark.circle.fill" : "gearshape")
                    .font(.system(size: 16)).frame(width: 24, height: 24)
            }
            .help(model.settings ? tr("完成", "Done") : tr("显示设置", "Display settings"))
            Button { NSApp.terminate(nil) } label: {
                Image(systemName: "power").font(.system(size: 15)).frame(width: 24, height: 24)
            }.help(tr("退出并恢复自动控速", "Quit and restore automatic control"))
        }.buttonStyle(.plain)
    }

    private var osVersion: String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
    }

    @ViewBuilder private var overview: some View {
        let resources = [Metric.cpu, .memory, .disk].filter(model.shows)
        let temperatures = [Metric.cpuTemp, .gpuTemp, .batteryTemp].filter(model.shows)
        let battery = [Metric.battery, .health, .cycles].filter(model.shows)
        if !resources.isEmpty {
            VStack(spacing: 11) {
                ForEach(resources, id: \.self) { metric in
                    if metric == .disk { resource(metric) }
                    else {
                        Button { model.detail = metric } label: { resource(metric).contentShape(Rectangle()) }
                            .buttonStyle(.plain)
                            .help(tr("查看占用前五的进程", "View the top five processes"))
                            .accessibilityLabel(metric.title + tr("进程排行", " top processes"))
                    }
                }
            }
        }
        if model.shows(.pressure) {
            HStack(spacing: 6) {
                Image(systemName: Metric.pressure.icon).frame(width: 16).foregroundStyle(.secondary)
                Text(Metric.pressure.title).fontWeight(.medium)
                Spacer()
                Circle().fill(pressureColor).frame(width: 7, height: 7)
                Text(model.pressure?.title ?? "—").font(.system(size: 12, weight: .medium))
            }.help(tr("macOS 报告的内存压力等级", "System memory pressure level"))
        }
        if model.shows(.network) {
            HStack(spacing: 6) {
                Image(systemName: Metric.network.icon).frame(width: 16).foregroundStyle(.indigo)
                Text(Metric.network.title).fontWeight(.medium)
                Spacer()
                Text(data.value(.network)).monospacedDigit().font(.system(size: 12, weight: .medium))
            }.help(tr("以太网和 Wi-Fi 接口的接收与发送速率", "Receive and send rates across en interfaces"))
        }
        if !temperatures.isEmpty { group(temperatures, tint: .orange) }
        if !battery.isEmpty { group(battery, tint: .green) }
    }

    private var pressureColor: Color {
        switch model.pressure {
        case .normal: return .green
        case .warning: return .orange
        case .critical: return .red
        case nil: return .secondary
        }
    }

    private func resource(_ metric: Metric) -> some View {
        let capacity = metric == .memory ? data.memory : metric == .disk ? data.disk : nil
        let ratio = capacity?.fraction ?? (metric == .cpu ? data.cpu : nil)
        let lowSpace = metric == .disk && (ratio ?? 0) > 0.9
        let tint = metric == .cpu ? blue : metric == .memory ? Color.purple : lowSpace ? .orange : .teal
        return VStack(spacing: 5) {
            HStack(spacing: 6) {
                Image(systemName: metric.icon).foregroundStyle(tint).frame(width: 16)
                Text(metric.title).fontWeight(.medium)
                if metric != .disk { Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.secondary) }
                Spacer()
                if metric == .cpu, data.trend.count > 1 {
                    trend.frame(width: 120, height: 15)
                        .help(tr("最近 30 个 CPU 采样点", "Up to 30 recent CPU samples"))
                }
                if metric == .memory, let swap = data.swap {
                    Text(tr("交换 ", "Swap ") + String(format: "%.1f GB", swap))
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer(minLength: 1)
                }
                if let capacity {
                    let free = String(format: "%.1f GB", capacity.total - capacity.used)
                    if metric == .disk {
                        Text(tr("可用 ", "Free ") + free).font(.caption)
                            .foregroundStyle(lowSpace ? Color.orange : .secondary)
                        Spacer(minLength: 1)
                    }
                    Text(capacity.text).font(.caption).foregroundStyle(.secondary)
                }
                Text(data.value(metric)).fontWeight(.semibold).frame(minWidth: 38, alignment: .trailing)
            }
            GeometryReader { proxy in
                Capsule().fill(.secondary.opacity(0.14)).overlay(alignment: .leading) {
                    Capsule().fill(tint).frame(width: proxy.size.width * (ratio ?? 0))
                }
            }.frame(height: 5)
        }.monospacedDigit()
    }

    private var trend: some View {
        GeometryReader { proxy in
            Path { path in
                let size = proxy.size
                let step = size.width / 29
                for (index, value) in data.trend.enumerated() {
                    let x = size.width - CGFloat(data.trend.count - 1 - index) * step
                    let point = CGPoint(x: x, y: size.height * (1 - value))
                    if index == 0 { path.move(to: point) }
                    else { path.addLine(to: point) }
                }
            }.stroke(blue, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
        }.accessibilityHidden(true)
    }

    private func group(_ metrics: [Metric], tint: Color) -> some View {
        HStack(spacing: 0) {
            ForEach(metrics, id: \.self) { metric in
                if metric != metrics.first { Divider().frame(height: 28) }
                VStack(spacing: 4) {
                    HStack(spacing: 4) {
                        Image(systemName: icon(for: metric)).foregroundStyle(tint)
                        Text(metric.title).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.85)
                    }.font(.system(size: 11, weight: .medium))
                    Text(data.value(metric)).font(.system(size: 16, weight: .semibold, design: .rounded)).monospacedDigit()
                }
                .frame(maxWidth: .infinity)
                .help(help(for: metric))
            }
        }
        .padding(.vertical, 10).background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 12))
    }

    private func icon(for metric: Metric) -> String {
        if metric == .battery, let battery = data.battery {
            if battery.charging { return "bolt.fill" }
            if battery.pluggedIn { return "powerplug.fill" }
        }
        return metric.icon
    }

    private func help(for metric: Metric) -> String {
        if metric == .health && data.battery?.estimated == true {
            return tr("估算值，按标称满充容量与设计容量之比计算", "Estimated from nominal full-charge and design capacities")
        }
        if metric == .battery, let battery = data.battery {
            if battery.charging { return tr("正在充电", "Charging") }
            return battery.pluggedIn ? tr("已接电源，未充电", "Plugged in, not charging") : tr("使用电池", "On battery")
        }
        return metric.title
    }

    private var fans: some View {
        VStack(spacing: 11) {
            HStack {
                Text(Metric.fans.title).font(.system(size: 14, weight: .semibold))
                if Mac.experimental && data.fans?.controllable == true {
                    Text(tr("实验支持", "Experimental")).font(.caption).foregroundStyle(.orange)
                }
                Spacer()
                Circle().fill(model.busy ? blue : model.needsRestore ? .orange : data.fans?.automatic == true ? .green : .gray)
                    .frame(width: 7, height: 7)
                Text(model.status).font(.caption).foregroundStyle(.secondary)
            }
            if let reading = data.fans, !reading.fans.isEmpty {
                HStack(spacing: 8) {
                    ForEach(reading.fans.indices, id: \.self) { i in
                        let fan = reading.fans[i]
                        HStack(spacing: 8) {
                            ZStack {
                                Circle().stroke(.secondary.opacity(0.14), lineWidth: 3)
                                Circle().trim(from: 0, to: min(1, CGFloat(fan.current / fan.maximum)))
                                    .stroke(blue, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                                    .rotationEffect(.degrees(-90))
                                Image(systemName: "fanblades.fill").foregroundStyle(blue).font(.system(size: 17))
                            }.frame(width: 36, height: 36)
                            VStack(alignment: .leading, spacing: 3) {
                                Text("\(Int(fan.current.rounded()), format: .number.grouping(.never)) RPM")
                                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                                Text(tr("风扇 \(i+1) · 上限 \(Int(fan.maximum))", "Fan \(i+1) · max \(Int(fan.maximum))"))
                                    .font(.system(size: 10)).foregroundStyle(.secondary)
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                }.padding(.horizontal, 4)
            } else {
                Text(data.fanError ?? tr("未检测到风扇", "No fans detected")).font(.caption).foregroundStyle(.secondary)
            }
            if data.fans?.controllable == true || model.busy { runControls }
        }
    }

    @ViewBuilder private var runControls: some View {
        if model.busy {
            if let n = model.remaining, !model.stopping {
                HStack {
                    ProgressView(value: Double(n), total: Double(model.seconds))
                    Text(String(format: "%02d:%02d", n / 60, n % 60)).monospacedDigit()
                }
            }
        } else if !model.needsRestore {
            Picker(tr("运行时长", "Duration"), selection: $model.seconds) {
                ForEach([30, 60, 180, 300], id: \.self) { n in
                    Text(n < 60 ? tr("\(n) 秒", "\(n) sec") : tr("\(n / 60) 分钟", "\(n / 60) min")).tag(n)
                }
            }.labelsHidden().pickerStyle(.segmented)
        }
        Button {
            if model.busy { model.stop() }
            else if model.needsRestore { confirmRestore = true }
            else if Mac.experimental { confirmExperimental = true }
            else { model.start() }
        } label: {
            Label(actionName, systemImage: model.busy ? "stop.fill" : model.needsRestore ? "arrow.counterclockwise" : "wind")
                .font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                .frame(maxWidth: .infinity, minHeight: 37)
                .background((model.busy ? Color.orange : blue).gradient, in: RoundedRectangle(cornerRadius: 11))
        }.buttonStyle(.plain).disabled(model.stopping)
        Text(model.hint).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
    }

    private var actionName: String {
        if model.stopping { return tr("正在恢复…", "Restoring…") }
        if model.busy { return tr("停止并恢复自动", "Stop and restore") }
        return model.needsRestore ? tr("恢复系统自动控速", "Restore automatic control") : tr("全速运行", "Run at full speed")
    }

}
