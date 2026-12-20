import SharedIPC
import SwiftUI

struct MenuBarStatusSummaryView: View {
    let snapshot: ConnectionSnapshot
    let isUSBPrimaryRoute: Bool
    let primaryRouteText: String
    let proxySummary: String
    let onOpenDetails: () -> Void

    var body: some View {
        VStack(spacing: 7) {
            HStack(spacing: 6) {
                Text("上网方式")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Spacer()

                Circle()
                    .fill(isUSBPrimaryRoute ? .green : .orange)
                    .frame(width: 6, height: 6)
                    .accessibilityHidden(true)

                Text(primaryRouteText)
                    .font(.caption.weight(.medium))
            }

            HStack(spacing: 6) {
                Text("代理 / VPN")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Spacer()

                if snapshot.hasActiveTUN {
                    Circle()
                        .fill(.green)
                        .frame(width: 6, height: 6)
                        .accessibilityHidden(true)

                    Text(proxySummary)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                } else {
                    Text(proxySummary)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                }
            }

            if snapshot.pfAnchorStatus == .error {
                HStack(spacing: 6) {
                    Text("IPv6 防护")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Spacer()

                    Text("异常，请查看详情")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.orange)
                }
            }

            Divider()

            Button(action: onOpenDetails) {
                HStack {
                    Text("查看连接详情")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.primary)

                    Spacer()

                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 1)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .keyboardShortcut("i", modifiers: .command)
            .help("查看连接详情 (⌘I)")
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .background(.quaternary.opacity(0.45), in: .rect(cornerRadius: 10))
    }
}
