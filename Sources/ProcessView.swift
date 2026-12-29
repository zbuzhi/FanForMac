import SwiftUI

struct ProcessView: View {
    @ObservedObject var model: Model
    @State private var rows: [RankedProcess]?
    private var cpu: Bool { model.detail == .cpu }

    var body: some View {
        VStack(spacing: 14) {
            HStack {
                Button { model.detail = nil } label: {
                    Label(tr("返回", "Back"), systemImage: "chevron.left")
                }.buttonStyle(.plain)
                Spacer()
                Text(tr("占用前五名", "Top five processes")).font(.headline)
            }
            Picker(tr("排序", "Sort by"), selection: Binding(
                get: { model.detail ?? .cpu }, set: { model.detail = $0 })) {
                Text("CPU").tag(Metric.cpu)
                Text(Metric.memory.title).tag(Metric.memory)
            }.pickerStyle(.segmented).labelsHidden()
            if let rows {
                if rows.isEmpty {
                    Text(tr("暂无可读的进程数据", "No process data available")).foregroundStyle(.secondary)
                }
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                    HStack(spacing: 10) {
                        Text("\(index + 1)").font(.caption.bold())
                            .frame(width: 22, height: 22).background(.quaternary, in: Circle())
                        VStack(alignment: .leading, spacing: 2) {
                            Text(row.name).lineLimit(1).truncationMode(.middle).fontWeight(.medium)
                            Text("PID " + String(row.id)).foregroundStyle(.secondary).font(.caption)
                        }
                        Spacer()
                        Text(row.text(cpu: cpu)).fontWeight(.semibold).monospacedDigit()
                            .foregroundStyle(cpu ? Color.blue : .purple)
                    }
                }
            } else {
                ProgressView().controlSize(.small).frame(height: 210)
            }
            Divider()
            Text(cpu ? tr("单核满载为 100%，多核进程可超过 100%。", "100% equals one busy core. Multi-core usage can exceed it.")
                     : tr("按进程的实际内存占用排序。", "Sorted by physical memory footprint."))
            Text(tr("仅显示系统允许读取的进程，每 3 秒刷新。", "Accessible processes only. Refreshes every 3 seconds."))
        }
        .multilineTextAlignment(.center)
        .font(.system(size: 12))
        .task(id: cpu) {
            let byCPU = cpu
            let sampler = ProcessSampler()
            rows = nil
            while !Task.isCancelled {
                let next = await sampler.sample(cpu: byCPU)
                guard !Task.isCancelled else { return }
                rows = next
                try? await Task.sleep(for: .milliseconds(next == nil ? 650 : 3000), tolerance: .milliseconds(150))
            }
        }
    }
}
