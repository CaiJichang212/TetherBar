import SharedIPC
import SwiftUI

struct MenuBarDetailsCardView: View {
    let snapshot: ConnectionSnapshot
    let protocolBadgeText: String?
    let pfProtectionLabel: String

    var body: some View {
        VStack(spacing: 7) {
            detailRow(label: "设备", value: snapshot.deviceName ?? "未连接") {
                if let protocolBadgeText {
                    Text(protocolBadgeText)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.blue)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.blue.opacity(0.14), in: .capsule)
                }
            }

            Divider()

            detailRow(label: "USB 网卡", value: snapshot.interfaceName ?? "—")
            detailRow(label: "IPv4 地址", value: snapshot.ipv4Address ?? "—", monospaced: true)
            detailRow(
                label: "DNS",
                value: snapshot.dnsServers.isEmpty ? "DHCP" : snapshot.dnsServers.joined(separator: ", "),
                monospaced: !snapshot.dnsServers.isEmpty
            )

            Divider()

            detailRow(label: "系统主出口", value: snapshot.primaryInterface ?? "—", monospaced: true)

            HStack {
                Text("VPN / 代理 TUN")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                if let primaryTUN = snapshot.primaryTUNInterface {
                    HStack(spacing: 4) {
                        Circle()
                            .fill(.green)
                            .frame(width: 6, height: 6)
                            .accessibilityHidden(true)
                        Text(tunSummaryText(primary: primaryTUN, totalCount: snapshot.activeTUNInterfaces.count))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .help(tunTooltipText(for: snapshot.activeTUNInterfaces))
                } else {
                    Text("无（直连）")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                }
            }

            HStack {
                Text("IPv6 防护 (pf)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Text(pfProtectionLabel)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(snapshot.pfAnchorStatus == .error ? .orange : .primary)
            }
        }
        .padding(12)
        .background(.quaternary.opacity(0.45), in: .rect(cornerRadius: 10))
    }

    private func tunSummaryText(primary: TUNInterfaceInfo, totalCount: Int) -> String {
        let base: String
        if let owner = primary.ownerName?.trimmingCharacters(in: .whitespacesAndNewlines), !owner.isEmpty {
            base = "\(owner) (\(primary.interfaceName))"
        } else {
            base = "活跃 (\(primary.interfaceName))"
        }
        return totalCount > 1 ? "\(base) +\(totalCount - 1)" : base
    }

    private func tunTooltipText(for interfaces: [TUNInterfaceInfo]) -> String {
        interfaces.map { info in
            if let ip = info.ipv4Address?.trimmingCharacters(in: .whitespacesAndNewlines), !ip.isEmpty {
                return "\(info.displayLabel) — \(ip)"
            }
            return info.displayLabel
        }
        .joined(separator: "\n")
    }

    private func detailRow(label: String, value: String, monospaced: Bool = false) -> some View {
        detailRow(label: label, value: value, monospaced: monospaced) {
            EmptyView()
        }
    }

    private func detailRow<Badge: View>(
        label: String,
        value: String,
        monospaced: Bool = false,
        @ViewBuilder badge: () -> Badge
    ) -> some View {
        HStack(spacing: 6) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            badge()
            Text(value)
                .font(monospaced ? .system(.caption, design: .monospaced) : .caption.weight(.medium))
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }
}
