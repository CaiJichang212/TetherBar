import SharedIPC
import SwiftUI

struct MenuBarGuideCardView: View {
    let isEnabled: Bool
    let isHelperConnected: Bool
    let isPreviewMode: Bool
    let phase: ConnectionPhase
    let deviceName: String?
    let transitioningHint: String
    let isTransitioning: Bool

    var body: some View {
        Group {
            if !isEnabled {
                Label("已暂停 USB 网络共享，打开右上角开关即可恢复。", systemImage: "pause.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else if !isHelperConnected && !isPreviewMode {
                Label("请确认已完成安装，或重新打开应用。", systemImage: "exclamationmark.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else if phase == .error {
                Label("连接发生异常，请尝试重新插拔数据线或查看下方提示。", systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else if isTransitioning {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text(transitioningHint)
                        .font(.caption)
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Text("快速连接")
                        .font(.subheadline.weight(.semibold))

                    HStack(alignment: .top, spacing: 8) {
                        if let deviceName, !deviceName.isEmpty {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.caption)
                                .foregroundStyle(.green)
                                .frame(width: 16, height: 16)
                                .accessibilityHidden(true)

                            Text("已连接手机：\(deviceName)")
                                .font(.caption)
                                .foregroundStyle(.primary)
                                .fixedSize(horizontal: false, vertical: true)
                        } else {
                            Text("1")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.blue)
                                .frame(width: 16, height: 16)
                                .background(.blue.opacity(0.14), in: Circle())
                                .accessibilityHidden(true)

                            Text("用数据线将 Android 手机连到 Mac")
                                .font(.caption)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    HStack(alignment: .top, spacing: 8) {
                        Text("2")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.blue)
                            .frame(width: 16, height: 16)
                            .background(.blue.opacity(0.14), in: Circle())
                            .accessibilityHidden(true)

                        Text("在手机通知栏或设置中开启「USB 网络共享」")
                            .font(.caption)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Text("连接后将自动上网，不影响 Mac 原有 Wi-Fi。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 2)
                }
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.45), in: .rect(cornerRadius: 10))
    }
}
