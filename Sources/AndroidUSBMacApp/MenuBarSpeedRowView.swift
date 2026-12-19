import SharedIPC
import SwiftUI

struct MenuBarSpeedRowView: View {
    let metrics: TrafficMetrics

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "arrow.down")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.blue)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 1) {
                    Text(SpeedFormatter.formatBytesPerSecond(metrics.rxBytesPerSecond))
                        .font(.system(.callout, design: .monospaced).weight(.semibold))
                        .monospacedDigit()
                    Text("总计 \(SpeedFormatter.formatTotalBytes(metrics.totalRxBytes))")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Divider()
                .frame(height: 26)

            HStack(spacing: 6) {
                Image(systemName: "arrow.up")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.green)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 1) {
                    Text(SpeedFormatter.formatBytesPerSecond(metrics.txBytesPerSecond))
                        .font(.system(.callout, design: .monospaced).weight(.semibold))
                        .monospacedDigit()
                    Text("总计 \(SpeedFormatter.formatTotalBytes(metrics.totalTxBytes))")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.quaternary.opacity(0.45), in: .rect(cornerRadius: 10))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("实时速率，下行 \(SpeedFormatter.formatBytesPerSecond(metrics.rxBytesPerSecond))，上行 \(SpeedFormatter.formatBytesPerSecond(metrics.txBytesPerSecond))")
    }
}
