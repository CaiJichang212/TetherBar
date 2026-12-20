import SwiftUI

struct SettingsTrafficSectionView: View {
    let viewModel: AppViewModel

    var body: some View {
        if viewModel.isConnected || viewModel.metrics.totalRxBytes > 0 || viewModel.metrics.totalTxBytes > 0 {
            Section("流量统计") {
                LabeledContent("实时速率") {
                    Text("↓ \(SpeedFormatter.formatBytesPerSecond(viewModel.metrics.rxBytesPerSecond))  ↑ \(SpeedFormatter.formatBytesPerSecond(viewModel.metrics.txBytesPerSecond))")
                        .font(.system(.body, design: .monospaced))
                        .monospacedDigit()
                        .textSelection(.enabled)
                }

                LabeledContent("累计流量") {
                    Text("下载 \(SpeedFormatter.formatTotalBytes(viewModel.metrics.totalRxBytes)) · 上传 \(SpeedFormatter.formatTotalBytes(viewModel.metrics.totalTxBytes))")
                        .monospacedDigit()
                        .textSelection(.enabled)
                }

                LabeledContent("数据包") {
                    Group {
                        if viewModel.metrics.drops > 0 {
                            Text("接收 \(viewModel.metrics.rxPackets) · 发送 \(viewModel.metrics.txPackets) · 丢包 \(viewModel.metrics.drops)")
                        } else {
                            Text("接收 \(viewModel.metrics.rxPackets) · 发送 \(viewModel.metrics.txPackets)")
                        }
                    }
                    .monospacedDigit()
                    .textSelection(.enabled)
                }
            }
        }
    }
}
