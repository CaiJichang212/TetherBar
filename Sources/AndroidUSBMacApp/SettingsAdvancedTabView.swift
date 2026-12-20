import SharedIPC
import SwiftUI

struct SettingsAdvancedTabView: View {
    @Bindable var viewModel: AppViewModel
    @Binding var isADBConfigExpanded: Bool
    @State private var showingResetConfirmation = false

    var body: some View {
        SettingsFittingFormLayout {
            Form {
            Section {
                Toggle(isOn: $viewModel.config.enableADBAutoTrigger) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("插线时自动开启 USB 网络共享")
                        Text("需先在手机开启并授权「USB 调试」；若被手机系统限制，将自动打开设置页以便手动开启。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .onChange(of: viewModel.config.enableADBAutoTrigger) { _, newValue in
                    viewModel.pushConfig()
                    if newValue {
                        expandADBConfigIfNeeded()
                    }
                }

                SettingsADBConfigRowView(
                    viewModel: viewModel,
                    isExpanded: isADBConfigExpanded,
                    onToggle: toggleADBConfig
                )
            } header: {
                Text("ADB 自动开启（可选）")
            } footer: {
                Text("手动关闭「USB 网络共享」后，15 秒内不会重复触发自动开启。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("维护与故障恢复") {
                HStack {
                    Button("导出诊断日志", systemImage: "square.and.arrow.up", action: viewModel.exportDiagnosticLog)
                        .keyboardShortcut("e", modifiers: [.command, .shift])
                        .help("导出诊断日志 (⌘⇧E)")

                    Spacer()

                    Button("一键重置网络状态", systemImage: "arrow.counterclockwise", role: .destructive) {
                        showingResetConfirmation = true
                    }
                    .disabled(viewModel.isResettingNetwork)
                    .confirmationDialog(
                        "确定重置本应用的网络状态？",
                        isPresented: $showingResetConfirmation,
                        titleVisibility: .visible
                    ) {
                        Button("重置网络状态", role: .destructive, action: viewModel.resetNetworkState)
                        Button("取消", role: .cancel) {}
                    } message: {
                        Text("将清理本应用创建的 USB 虚拟网络配置与防绕行规则，不会影响 Mac 原有的 Wi-Fi 或有线网络设置。")
                    }
                }

                if let statusMessage = viewModel.statusMessage(for: .advanced) {
                    Text(statusMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .scrollBounceBehavior(.basedOnSize)
        }
    }

    private func toggleADBConfig() {
        setADBConfigExpanded(!isADBConfigExpanded)
    }

    private func expandADBConfigIfNeeded() {
        setADBConfigExpanded(true)
    }

    private func setADBConfigExpanded(_ expanded: Bool) {
        guard isADBConfigExpanded != expanded else { return }
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            isADBConfigExpanded = expanded
        }
    }
}
