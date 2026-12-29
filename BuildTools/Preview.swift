import SwiftUI

// Render the shipping SwiftUI view with synthetic data. Never capture the
// desktop or include the developer's real battery, storage or network data.
@main @MainActor
enum Preview {
    static func main() throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let language = chinese ? "zh" : "en"
        var data = Snapshot()
        data.trend = [9,15,13,16,4,12,23,42,22,34,12,18,52,43,18,36,19,30,61,26,32,54,15,14,29,66,24,44,20,27].map { $0 * 0.01 }
        data.cpu = 0.27
        data.memory = Capacity(used: 18.3, total: 32)
        data.disk = Capacity(used: 282.6, total: 494)
        data.swap = 1.2
        data.network = Transfer(down: 3400000, up: 145000)
        data.battery = Battery(["CurrentCapacity": 86, "MaxCapacity": 100, "CycleCount": 120,
                                "MaximumCapacityPercent": 97, "ExternalConnected": true])
        data.cpuTemp = 57
        data.gpuTemp = 44
        data.batteryTemp = 29
        data.fans = Reading(profile: .managed, testMode: false, fans: [
            Fan(current: 2140, target: 2150, maximum: 5349, mode: 0),
            Fan(current: 2312, target: 2320, maximum: 5777, mode: 0)
        ])
        for settings in [false, true] {
            let model = Model(snapshot: data, preferences: Preferences(), pressure: .normal)
            model.settings = settings
            let window = NSWindow(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: false)
            window.appearance = NSAppearance(named: settings ? .aqua : .darkAqua)
            window.isOpaque = false
            window.backgroundColor = .clear
            let content = Dashboard(model: model)
                .background(Color(nsColor: .windowBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 18))
                .environment(\.colorScheme, settings ? .light : .dark)
            let view = NSHostingView(rootView: content)
            window.contentView = view
            window.setContentSize(view.fittingSize)
            view.layoutSubtreeIfNeeded()
            let bounds = view.bounds
            let bitmap = view.bitmapImageRepForCachingDisplay(in: bounds)!
            view.cacheDisplay(in: bounds, to: bitmap)
            let name = settings ? "settings" : "dashboard"
            try bitmap.representation(using: .png, properties: [:])!.write(
                to: URL(fileURLWithPath: "docs/\(name)-\(language).png"))
        }
    }
}
