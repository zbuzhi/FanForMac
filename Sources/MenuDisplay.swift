import AppKit

struct MenuDisplay: Equatable {
    struct Column: Equatable {
        let label: String
        let value: String
    }

    let columns: [Column]
    let compact: Bool
    let warning: Bool
    let countdown: String?

    init(_ preferences: Preferences, data: Snapshot, pressure: MemoryPressure?, warning: Bool, countdown: String?) {
        self.warning = warning
        self.countdown = countdown
        self.compact = preferences.compact && !preferences.pinned.isEmpty && countdown == nil
        columns = preferences.pinned.map { metric in
            let value = data.value(metric, pressure: pressure)
            let short = preferences.compact
            switch metric {
            case .cpuTemp: return Column(label: short ? "CPU °" : metric.title, value: value)
            case .gpuTemp: return Column(label: short ? "GPU °" : metric.title, value: value)
            case .memory: return Column(label: short ? tr("内存", "RAM") : metric.title, value: value)
            case .pressure: return Column(label: short ? tr("压力", "Press.") : metric.title, value: value)
            case .fans: return Column(label: short ? "RPM" : "", value: short ? value.replacingOccurrences(of: " RPM", with: "") : value)
            case .network:
                let rates = value.replacingOccurrences(of: " KB/s", with: "K").replacingOccurrences(of: " MB/s", with: "M").replacingOccurrences(of: " GB/s", with: "G")
                let parts = rates.components(separatedBy: "  ")
                if short && parts.count == 2 { return Column(label: parts[0], value: parts[1]) }
                return Column(label: short ? metric.title : "", value: rates)
            default: return Column(label: metric.title, value: value)
            }
        }
    }

    var text: String {
        countdown ?? columns.map { $0.label.isEmpty ? $0.value : $0.label + " " + $0.value }.joined(separator: "  ")
    }

    // Draw at the menu bar's native scale, without a second status item or a
    // permanently hosted SwiftUI view. Called only when displayed values change.
    @MainActor func image() -> NSImage? {
        let icon = NSImage(systemSymbolName: warning ? "exclamationmark.triangle.fill" : "fanblades.fill",
                           accessibilityDescription: "FanForMac")
        guard compact else { return icon }
        let font = NSFont.monospacedDigitSystemFont(ofSize: 9.5, weight: .medium)
        let style: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.black]
        let strings = columns.map { [$0.label as NSString, $0.value as NSString] }
        let widths = strings.map { pair in ceil(pair.map { $0.size(withAttributes: style).width }.max() ?? 0) }
        let size = NSSize(width: 18 + widths.reduce(0, +) + CGFloat(widths.count * 5), height: 22)
        let image = NSImage(size: size, flipped: false) { _ in
            icon?.draw(in: NSRect(x: 0, y: 3, width: 16, height: 16))
            var x: CGFloat = 18
            for (index, pair) in strings.enumerated() {
                let width = widths[index]
                for (line, string) in pair.enumerated() {
                    let s = string.size(withAttributes: style)
                    let y = (line == 0 ? 16.25 : 5.75) - s.height / 2
                    string.draw(at: NSPoint(x: x + 2 + (width - s.width) / 2, y: y), withAttributes: style)
                }
                x += width + 5
            }
            return true
        }
        image.isTemplate = true
        return image
    }
}
