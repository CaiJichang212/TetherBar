import SharedIPC
import SwiftUI

struct SettingsView: View {
    @Bindable var viewModel: AppViewModel
    @State private var showingResetConfirmation = false

    var body: some View {
        Form {
            Section("通用") {
                Toggle("开机自动启动", isOn: $viewModel.launchAtLogin)
                    .onChange(of: viewModel.launchAtLogin) { _, newValue in
                        viewModel.setLaunchAtLogin(newValue)
                    }

                Toggle("保持 USB 为最高网络优先级", isOn: $viewModel.config.keepHighestPriority)
                    .onChange(of: viewModel.config.keepHighestPriority) {
                        viewModel.pushConfig()
                    }

                Toggle("在菜单栏显示实时速率", isOn: $viewModel.config.showSpeedInMenuBar)
                    .onChange(of: viewModel.config.showSpeedInMenuBar) {
                        viewModel.pushConfig()
                    }
            }

            Section("网络与防泄漏") {
                Picker("DNS 配置策略", selection: $viewModel.dnsChoice) {
                    ForEach(DNSPolicyChoice.allCases) { choice in
                        Text(choice.title).tag(choice)
                    }
                }
                .onChange(of: viewModel.dnsChoice) {
                    viewModel.pushConfig()
                }

                if viewModel.dnsChoice == .custom {
                    TextField("自定义 IPv4 DNS（逗号分隔）", text: $viewModel.customDNSInput, prompt: Text("例如 223.5.5.5, 119.29.29.29"))
                        .font(.system(.body, design: .monospaced))
                        .onSubmit(viewModel.pushConfig)
                        .onChange(of: viewModel.customDNSInput) {
                            viewModel.pushConfig()
                        }
                }

                Toggle("启用 pf 公网 IPv6 防泄漏锚点", isOn: $viewModel.config.enablePFIPv6Protection)
                    .onChange(of: viewModel.config.enablePFIPv6Protection) {
                        viewModel.pushConfig()
                    }

                Text("仅通过 com.apple/com.androidusbmac 子锚点快拒公网 IPv6，对内置 Wi-Fi（en0）零修改。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("可选 ADB 自动触发") {
                Toggle("尝试通过 ADB 自动开启 USB 网络共享", isOn: $viewModel.config.enableADBAutoTrigger)
                    .onChange(of: viewModel.config.enableADBAutoTrigger) {
                        viewModel.pushConfig()
                    }

                LabeledContent("检测状态") {
                    Text(viewModel.adbStatus.displayText)
                        .font(.caption)
                        .foregroundStyle(viewModel.adbStatus.isAvailable ? .green : .secondary)
                        .textSelection(.enabled)
                }

                TextField("自定义 adb 路径（可选）", text: $viewModel.customADBPathInput, prompt: Text("/opt/homebrew/bin/adb"))
                    .font(.system(.body, design: .monospaced))
                    .onSubmit(viewModel.pushConfig)
                    .onChange(of: viewModel.customADBPathInput) {
                        viewModel.pushConfig()
                    }

                Text("仅在手机开启 USB 调试且超出 15 秒手动关闭冷却期时触发；若被 ColorOS 拦截将自动回退系统设置页。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("维护工具") {
                HStack {
                    Button("导出诊断日志", systemImage: "square.and.arrow.up", action: viewModel.exportDiagnosticLog)

                    Spacer()

                    Button("一键重置网络状态", systemImage: "arrow.counterclockwise", role: .destructive) {
                        showingResetConfirmation = true
                    }
                    .disabled(viewModel.isResettingNetwork)
                }

                if let statusMessage = viewModel.statusMessage, !statusMessage.isEmpty {
                    Text(statusMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 480, height: 470)
        .confirmationDialog(
            "确定重置 Android-USB-Mac 网络状态？",
            isPresented: $showingResetConfirmation,
            titleVisibility: .visible
        ) {
            Button("重置网络状态", role: .destructive, action: viewModel.resetNetworkState)
            Button("取消", role: .cancel) {}
        } message: {
            Text("将清理本工具创建的虚拟网卡、SCPreferences 服务与 pf 子锚点 Token，内置 Wi-Fi（en0）不受影响。")
        }
        .task {
            await viewModel.refreshADBStatus()
        }
    }
}
