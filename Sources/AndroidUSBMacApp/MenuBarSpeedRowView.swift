import SharedIPC
import SwiftUI

struct MenuBarSpeedRowView: View {
    let metrics: TrafficMetrics

    var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: 5) {
                Image(systemName: "arrow.down")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.blue)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 1) {
                    Text(SpeedFormatter.formatBytesPerSecond(metrics.rxBytesPerSecond))
                        .font(.system(.callout, design: .monospaced).weight(.semibold))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    Text("已下载 \(SpeedFormatter.formatTotalBytes(metrics.totalRxBytes))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Divider()
                .frame(height: 26)

            HStack(spacing: 5) {
                Image(systemName: "arrow.up")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.green)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 1) {
                    Text(SpeedFormatter.formatBytesPerSecond(metrics.txBytesPerSecond))
                        .font(.system(.callout, design: .monospaced).weight(.semibold))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    Text("已上传 \(SpeedFormatter.formatTotalBytes(metrics.totalTxBytes))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(.quaternary.opacity(0.45), in: .rect(cornerRadius: 10))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("实时速率，下行 \(SpeedFormatter.formatBytesPerSecond(metrics.rxBytesPerSecond))，上行 \(SpeedFormatter.formatBytesPerSecond(metrics.txBytesPerSecond))")
    }
}
