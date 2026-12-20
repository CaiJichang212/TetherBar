import SharedIPC
import SwiftUI

struct MenuBarDiagnosticsBannerView: View {
    let report: DiagnosticsReport
    let onOpenDetails: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                if report.directProbe.reachable && report.stackProbe.reachable {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.green)
                        .accessibilityHidden(true)

                    HStack(spacing: 0) {
                        Text("网络连接正常")
                            .font(.caption)
                            .foregroundStyle(.primary)

                        if let ms = report.directProbe.latencyMs {
                            Text(" · \(Int(ms.rounded())) ms")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                    }
                } else if report.directProbe.reachable && !report.stackProbe.reachable {
                    Image(systemName: "exclamationmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .accessibilityHidden(true)

                    Text("手机网络正常，部分应用访问异常")
                        .font(.caption)
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                } else if !report.directProbe.reachable && report.stackProbe.reachable {
                    Image(systemName: "exclamationmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .accessibilityHidden(true)

                    Text("当前未通过手机 USB 上网")
                        .font(.caption)
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Image(systemName: "xmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.red)
                        .accessibilityHidden(true)

                    Text("无法访问互联网，请检查手机网络")
                        .font(.caption)
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 6)

                Button(action: onOpenDetails) {
                    HStack(spacing: 2) {
                        Text("详情")
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.semibold))
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .controlSize(.small)
                .fixedSize()
            }

            if (!report.directProbe.reachable || !report.stackProbe.reachable),
               let suggestion = report.warnings.first?.suggestion,
               !suggestion.isEmpty {
                Text(suggestion)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(.quaternary.opacity(0.35), in: .rect(cornerRadius: 8))
    }
}
